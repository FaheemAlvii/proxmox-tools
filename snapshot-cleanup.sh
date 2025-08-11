#!/bin/bash

# Proxmox Tools - Snapshot Cleanup
# Uses native Proxmox commands: lxc, pct, pvesh
#
# Author: Faheem Alvi
# License: Open Source (MIT License)
# Description: Clean up old snapshots based on retention policies

# Colors
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly NC='\033[0m'

# Logging
log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# Help
show_help() {
    cat << EOF
Usage: $0 [OPTIONS]

Options:
    --vm ID              VM/CT ID to cleanup (required)
    --keep N             Keep N most recent snapshots (default: 5)
    --days N             Keep snapshots newer than N days
    --force              Force cleanup without confirmation
    --dry-run            Show what would be done
    --help               Show this help

Examples:
    $0 --vm 100 --keep 3
    $0 --vm 100 --days 7
    $0 --vm 100 --keep 5 --force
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

# Get snapshots for VM
get_snapshots() {
    local vm_id="$1"
    local vm_type="$2"
    
    if [[ "$vm_type" == "lxc" ]]; then
        pct listsnapshot "$vm_id" 2>/dev/null | tail -n +2 | awk '{print $1, $2}' | sort -k2 -r
    else
        qm listsnapshot "$vm_id" 2>/dev/null | tail -n +2 | awk '{print $1, $2}' | sort -k2 -r
    fi
}

# Cleanup snapshots
cleanup_snapshots() {
    local vm_id="$1"
    local keep_count="$2"
    local retention_days="$3"
    local force="$4"
    local dry_run="$5"
    
    local vm_type=$(get_vm_type "$vm_id")
    
    if [[ "$vm_type" == "unknown" ]]; then
        log_error "VM/CT $vm_id not found"
        return 1
    fi
    
    log_info "Cleaning up snapshots for $vm_type $vm_id (keep: $keep_count, days: $retention_days)"
    
    # Get snapshots
    local snapshots=$(get_snapshots "$vm_id" "$vm_type")
    
    if [[ -z "$snapshots" ]]; then
        log_info "No snapshots found for $vm_type $vm_id"
        return 0
    fi
    
    # Calculate cutoff time
    local current_time=$(date +%s)
    local cutoff_time=$((current_time - (retention_days * 24 * 3600)))
    
    # Determine which to delete
    local to_delete=()
    local to_keep=()
    local keep_index=0
    
    for snapshot_line in "${snapshot_array[@]}"; do
        local snapshot_name=$(echo "$snapshot_line" | cut -d' ' -f1)
        local snapshot_time=$(echo "$snapshot_line" | cut -d' ' -f2)
        
        # Convert time to timestamp if needed
        if [[ "$snapshot_time" =~ ^[0-9]+$ ]]; then
            local timestamp="$snapshot_time"
        else
            local timestamp=$(date -d "$snapshot_time" +%s 2>/dev/null || echo "0")
        fi
        
        local should_keep=false
        
        # Keep if within retention period
        if [[ $timestamp -gt $cutoff_time ]]; then
            should_keep=true
        fi
        
        # Keep if within keep count limit
        if [[ $keep_index -lt $keep_count ]]; then
            should_keep=true
        fi
        
        if [[ "$should_keep" == "true" ]]; then
            to_keep+=("$snapshot_name")
            ((keep_index++))
        else
            to_delete+=("$snapshot_name")
        fi
    done
    
    if [[ ${#to_delete[@]} -eq 0 ]]; then
        log_info "No snapshots need to be deleted"
        return 0
    fi
    
    # Show summary
    echo
    echo "Cleanup Summary:"
    echo "  Snapshots to keep: ${#to_keep[@]}"
    echo "  Snapshots to delete: ${#to_delete[@]}"
    echo "  To be deleted: ${to_delete[*]}"
    echo
    
    # Confirm deletion
    if [[ "$force" != "true" && "$dry_run" != "true" ]]; then
        read -p "Continue with deletion? (yes/no): " confirm
        if [[ "$confirm" != "yes" ]]; then
            log_info "Cleanup cancelled"
            return 0
        fi
    fi
    
    # Perform deletion
    if [[ "$dry_run" == "true" ]]; then
        log_info "[DRY-RUN] Would delete ${#to_delete[@]} snapshots"
        return 0
    fi
    
    local deleted=0
    local failed=0
    
    for snapshot in "${to_delete[@]}"; do
        log_info "Deleting snapshot: $snapshot"
        
        local cmd=""
        if [[ "$vm_type" == "lxc" ]]; then
            cmd="pct delsnapshot $vm_id $snapshot"
        else
            cmd="qm delsnapshot $vm_id $snapshot"
        fi
        
        if eval "$cmd"; then
            ((deleted++))
            log_info "Deleted: $snapshot"
        else
            ((failed++))
            log_error "Failed to delete: $snapshot"
        fi
        
        sleep 1
    done
    
    log_info "Cleanup completed: $deleted deleted, $failed failed"
}

# Main
main() {
    local vm_id=""
    local keep_count=5
    local days=7
    local force=false
    local dry_run=false
    
    # Parse args
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --vm) vm_id="$2"; shift 2 ;;
            --keep) keep_count="$2"; shift 2 ;;
            --days) days="$2"; shift 2 ;;
            --force) force=true; shift ;;
            --dry-run) dry_run=true; shift ;;
            --help) show_help; exit 0 ;;
            *) log_error "Unknown option: $1"; show_help; exit 1 ;;
        esac
    done
    
    # Validate
    if [[ -z "$vm_id" ]]; then
        log_error "VM ID is required"
        show_help
        exit 1
    fi
    
    if [[ ! "$keep_count" =~ ^[0-9]+$ ]] || [[ $keep_count -lt 1 ]]; then
        log_error "Keep count must be a positive integer"
        exit 1
    fi
    
    if [[ ! "$days" =~ ^[0-9]+$ ]] || [[ $days -lt 1 ]]; then
        log_error "Days must be a positive integer"
        exit 1
    fi
    
    # Execute
    cleanup_snapshots "$vm_id" "$keep_count" "$days" "$force" "$dry_run"
}

main "$@"
