#!/bin/bash

# Proxmox Tools - Snapshot Batch Operations
# Uses native Proxmox commands: lxc, pct, pvesh
#
# Author: Faheem Alvi
# License: Open Source (MIT License)
# Description: Batch snapshot operations across multiple VMs/CTs

# Colors
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly NC='\033[0m'

# Logging
log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }

# Help
show_help() {
    cat << EOF
Usage: $0 [OPTIONS]

Options:
    --vms ID1,ID2,ID3     Comma-separated list of VM/CT IDs
    --vm-list FILE         File containing VM/CT IDs (one per line)
    --operation OP         Operation: snapshot, cleanup, list
    --name NAME            Snapshot name (for snapshot operation)
    --keep N               Keep N snapshots (for cleanup operation)
    --parallel             Run operations in parallel
    --dry-run              Show what would be done
    --help                 Show this help

Examples:
    $0 --vms 100,101,102 --operation snapshot --name "daily-backup"
    $0 --vm-list vm-list.txt --operation cleanup --keep 5
    $0 --vms 100,101,102 --operation list
EOF
}

# Get VM type
get_vm_type() {
    local vm_id="$1"
    
    if pct list | grep -q "^$vm_id "; then
        echo "lxc"
    elif qm list | grep -q "^$vm_id "; then
        echo "qemu"
    else
        echo "unknown"
    fi
}

# Execute operation on a single VM
execute_operation() {
    local vm_id="$1"
    local operation="$2"
    local name="$3"
    local keep="$4"
    local dry_run="$5"
    
    local vm_type=$(get_vm_type "$vm_id")
    
    if [[ "$vm_type" == "unknown" ]]; then
        log_error "VM/CT $vm_id not found"
        return 1
    fi
    
    log_info "Executing $operation on $vm_type $vm_id"
    
    case "$operation" in
        "snapshot")
            if [[ "$dry_run" == "true" ]]; then
                log_info "[DRY-RUN] Would create snapshot '$name' for $vm_type $vm_id"
                return 0
            else
                if [[ "$vm_type" == "lxc" ]]; then
                    if pct snapshot "$vm_id" "$name"; then
                        log_info "Snapshot created for $vm_type $vm_id"
                        return 0
                    else
                        log_error "Failed to create snapshot for $vm_type $vm_id"
                        return 1
                    fi
                else
                    if qm snapshot "$vm_id" "$name"; then
                        log_info "Snapshot created for $vm_type $vm_id"
                        return 0
                    else
                        log_error "Failed to create snapshot for $vm_type $vm_id"
                        return 1
                    fi
                fi
            fi
            ;;
        "cleanup")
            if [[ "$dry_run" == "true" ]]; then
                log_info "[DRY-RUN] Would cleanup snapshots for $vm_type $vm_id (keep: $keep)"
                return 0
            else
                # Count snapshots
                local snapshot_count=0
                if [[ "$vm_type" == "lxc" ]]; then
                    snapshot_count=$(pct listsnapshot "$vm_id" 2>/dev/null | tail -n +2 | wc -l)
                else
                    snapshot_count=$(qm listsnapshot "$vm_id" 2>/dev/null | tail -n +2 | wc -l)
                fi
                
                # Get snapshots and keep only the most recent ones
                local snapshots=""
                if [[ "$vm_type" == "lxc" ]]; then
                    snapshots=$(pct listsnapshot "$vm_id" 2>/dev/null | tail -n +2 | tail -n +$keep | awk '{print $1}')
                else
                    snapshots=$(qm listsnapshot "$vm_id" 2>/dev/null | tail -n +2 | tail -n +$keep | awk '{print $1}')
                fi
                
                # Delete older snapshots
                if [[ "$vm_type" == "lxc" ]]; then
                    if pct listsnapshot "$vm_id" 2>/dev/null | tail -n +2 | head -n -$keep | awk '{print $1}' | xargs -I {} pct delsnapshot "$vm_id" {}; then
                        log_info "Cleanup completed for $vm_type $vm_id"
                        return 0
                    else
                        log_error "Failed to cleanup snapshots for $vm_type $vm_id"
                        return 1
                    fi
                else
                    if qm listsnapshot "$vm_id" 2>/dev/null | tail -n +2 | head -n -$keep | awk '{print $1}' | xargs -I {} qm delsnapshot "$vm_id" {}; then
                        log_info "Cleanup completed for $vm_type $vm_id"
                        return 0
                    else
                        log_error "Failed to cleanup snapshots for $vm_type $vm_id"
                        return 1
                    fi
                fi
            fi
            ;;
        "list")
            log_info "Snapshots for $vm_type $vm_id:"
            if [[ "$vm_type" == "lxc" ]]; then
                pct listsnapshot "$vm_id" 2>/dev/null | tail -n +2 || echo "  No snapshots found"
            else
                qm listsnapshot "$vm_id" 2>/dev/null | tail -n +2 || echo "  No snapshots found"
            fi
            return 0
            ;;
        *)
            log_error "Unknown operation: $operation"
            return 1
            ;;
    esac
}

# Main
main() {
    local vm_list=""
    local vm_list_file=""
    local operation=""
    local name=""
    local keep=5
    local parallel=false
    local dry_run=false
    
    # Parse args
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --vms) vm_list="$2"; shift 2 ;;
            --vm-list) vm_list_file="$2"; shift 2 ;;
            --operation) operation="$2"; shift 2 ;;
            --name) name="$2"; shift 2 ;;
            --keep) keep="$2"; shift 2 ;;
            --parallel) parallel=true; shift ;;
            --dry-run) dry_run=true; shift ;;
            --help) show_help; exit 0 ;;
            *) log_error "Unknown option: $1"; show_help; exit 1 ;;
        esac
    done
    
    # Validate
    if [[ -z "$operation" ]]; then
        log_error "Operation is required"
        show_help
        exit 1
    fi
    
    # Get VM IDs
    local vm_ids=()
    
    if [[ -n "$vm_list" ]]; then
        IFS=',' read -ra vm_ids <<< "$vm_list"
    elif [[ -n "$vm_list_file" ]]; then
        if [[ ! -f "$vm_list_file" ]]; then
            log_error "VM list file not found: $vm_list_file"
            exit 1
        fi
        while IFS= read -r line; do
            if [[ -n "$line" && ! "$line" =~ ^[[:space:]]*# ]]; then
                vm_ids+=("$(echo "$line" | xargs)")
            fi
        done < "$vm_list_file"
    else
        log_error "Either --vms or --vm-list must be specified"
        show_help
        exit 1
    fi
    
    if [[ ${#vm_ids[@]} -eq 0 ]]; then
        log_error "No valid VM/CT IDs found"
        exit 1
    fi
    
    # Validate operation-specific parameters
    case "$operation" in
        "snapshot")
            if [[ -z "$name" ]]; then
                log_error "Snapshot name is required for snapshot operation"
                exit 1
            fi
            ;;
        "cleanup")
            if [[ ! "$keep" =~ ^[0-9]+$ ]] || [[ $keep -lt 1 ]]; then
                log_error "Keep count must be a positive integer"
                exit 1
            fi
            ;;
    esac
    
    log_info "Executing $operation on ${#vm_ids[@]} VMs/CTs: ${vm_ids[*]}"
    
    # Execute operations
    local success=0
    local failed=0
    
    if [[ "$parallel" == "true" ]]; then
        # Parallel execution
        log_info "Running operations in parallel mode"
        for vm_id in "${vm_ids[@]}"; do
            (
                if execute_operation "$vm_id" "$operation" "$name" "$keep" "$dry_run"; then
                    echo "SUCCESS:$vm_id"
                else
                    echo "FAILURE:$vm_id"
                fi
            ) &
        done
        
        # Wait for all jobs
        wait
        
        log_info "Parallel execution completed"
    else
        # Sequential execution
        log_info "Running operations sequentially"
        for vm_id in "${vm_ids[@]}"; do
            log_info "Processing VM/CT $vm_id..."
            if execute_operation "$vm_id" "$operation" "$name" "$keep" "$dry_run"; then
                ((success++))
                log_info "✓ Successfully processed VM/CT $vm_id"
            else
                ((failed++))
                log_warning "✗ Failed to process VM/CT $vm_id"
            fi
            
            # Small delay between operations
            if [[ "$dry_run" != "true" ]]; then
                sleep 2
            fi
        done
        
        log_info "Sequential execution completed: $success success, $failed failed"
    fi
}

main "$@"
