#!/bin/bash

# Proxmox Tools - Snapshot Listing
# Uses native Proxmox commands: lxc, pct, pvesh
#
# Author: Faheem Alvi
# License: Open Source (MIT License)
# Description: List snapshots with various output formats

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
    --vm ID              VM/CT ID to list snapshots for
    --all                List snapshots for all VMs/CTs
    --format FORMAT      Output format: simple, detailed, json (default: detailed)
    --sort FIELD         Sort by: name, date (default: date)
    --help               Show this help

Examples:
    $0 --vm 100
    $0 --vm 100 --format simple
    $0 --all --format json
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

# Get VM name
get_vm_name() {
    local vm_id="$1"
    local vm_type="$2"
    
    if [[ "$vm_type" == "lxc" ]]; then
        pct list | grep "^$vm_id " | awk '{print $3}'
    else
        qm list | grep "^$vm_id " | awk '{print $2}'
    fi
}

# List snapshots for a single VM
list_vm_snapshots() {
    local vm_id="$1"
    local format="$2"
    local sort_field="$3"
    
    local vm_type=$(get_vm_type "$vm_id")
    
    if [[ "$vm_type" == "unknown" ]]; then
        log_error "VM/CT $vm_id not found"
        return 1
    fi
    
    local vm_name=$(get_vm_name "$vm_id" "$vm_type")
    
    # Get snapshots with debug output
    local snapshots=""
    if [[ "$vm_type" == "lxc" ]]; then
        log_info "Getting snapshots for LXC $vm_id using: pct listsnapshot $vm_id"
        snapshots=$(pct listsnapshot "$vm_id" 2>&1)
        log_info "Raw output: $snapshots"
    else
        log_info "Getting snapshots for QEMU $vm_id using: qm listsnapshot $vm_id"
        snapshots=$(qm listsnapshot "$vm_id" 2>&1)
        log_info "Raw output: $snapshots"
    fi
    
    # Check if there are snapshots (skip header lines)
    local snapshot_lines=$(echo "$snapshots" | grep -v "^VMID\|^CTID\|^Name\|^----" | grep -v "^$")
    
    if [[ -z "$snapshot_lines" ]]; then
        log_info "No snapshots found for $vm_type $vm_id ($vm_name)"
        return 0
    fi
    
    log_info "Found snapshots: $snapshot_lines"
    
    # Display based on format
    case "$format" in
        "simple")
            echo "$vm_type $vm_id ($vm_name):"
            echo "$snapshot_lines" | awk '{print "  " $1}'
            ;;
        "detailed")
            echo "$vm_type $vm_id ($vm_name):"
            echo "  Name                    Created              Size"
            echo "  ----                    -------              ----"
            echo "$snapshot_lines" | awk '{printf "  %-20s %-20s %s\n", $1, $2, $3}'
            ;;
        "json")
            echo "$snapshot_lines" | awk -v vm_id="$vm_id" -v vm_type="$vm_type" -v vm_name="$vm_name" '
            BEGIN { 
                print "{"
                print "  \"vm_id\": \"" vm_id "\","
                print "  \"vm_type\": \"" vm_type "\","
                print "  \"vm_name\": \"" vm_name "\","
                print "  \"snapshots\": ["
                first = 1
            }
            {
                if (!first) print ","
                first = 0
                print "    {"
                print "      \"name\": \"" $1 "\","
                print "      \"created\": \"" $2 "\","
                print "      \"size\": \"" $3 "\""
                print "    }"
            }
            END {
                print "  ]"
                print "}"
            }'
            ;;
    esac
}

# List snapshots for all VMs
list_all_snapshots() {
    local format="$1"
    local sort_field="$2"
    
    log_info "Listing snapshots for all VMs and CTs"
    
    # Get all VMs
    local all_vms=""
    
    # LXC containers
    local lxc_vms=$(pct list 2>/dev/null | tail -n +2 | awk '{print $1 " lxc"}')
    if [[ -n "$lxc_vms" ]]; then
        all_vms="${all_vms}${lxc_vms}"$'\n'
    fi
    
    # QEMU VMs
    local qemu_vms=$(qm list 2>/dev/null | tail -n +2 | awk '{print $1 " qemu"}')
    if [[ -n "$qemu_vms" ]]; then
        all_vms="${all_vms}${qemu_vms}"$'\n'
    fi
    
    if [[ -z "$all_vms" ]]; then
        log_info "No VMs or CTs found"
        return 0
    fi
    
    local total_snapshots=0
    
    # Process each VM/CT
    while IFS= read -r vm_info; do
        if [[ -n "$vm_info" ]]; then
            local vm_id=$(echo "$vm_info" | cut -d' ' -f1)
            local vm_type=$(echo "$vm_info" | cut -d' ' -f2)
            
            echo
            echo "=== $vm_type $vm_id ==="
            
            if list_vm_snapshots "$vm_id" "$format" "$sort_field" >/dev/null; then
                # Count snapshots properly
                local snapshot_count=0
                if [[ "$vm_type" == "lxc" ]]; then
                    snapshot_count=$(pct listsnapshot "$vm_id" 2>/dev/null | grep -v "^CTID\|^Name\|^----" | grep -v "^$" | wc -l)
                else
                    snapshot_count=$(qm listsnapshot "$vm_id" 2>/dev/null | grep -v "^VMID\|^Name\|^----" | grep -v "^$" | wc -l)
                fi
                ((total_snapshots += snapshot_count))
                log_info "Counted $snapshot_count snapshots for $vm_type $vm_id"
            fi
        fi
    done <<< "$all_vms"
    
    echo
    echo "Total snapshots across all VMs/CTs: $total_snapshots"
}

# Main
main() {
    local vm_id=""
    local list_all=false
    local format="detailed"
    local sort_field="date"
    
    # Parse args
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --vm) vm_id="$2"; shift 2 ;;
            --all) list_all=true; shift ;;
            --format) format="$2"; shift 2 ;;
            --sort) sort_field="$2"; shift 2 ;;
            --help) show_help; exit 0 ;;
            *) log_error "Unknown option: $1"; show_help; exit 1 ;;
        esac
    done
    
    # Validate format
    case "$format" in
        "simple"|"detailed"|"json")
            ;;
        *)
            log_error "Invalid format: $format. Use: simple, detailed, or json"
            exit 1
            ;;
    esac
    
    # Execute
    if [[ "$list_all" == "true" ]]; then
        list_all_snapshots "$format" "$sort_field"
    elif [[ -n "$vm_id" ]]; then
        list_vm_snapshots "$vm_id" "$format" "$sort_field"
    else
        log_error "Either --vm ID or --all must be specified"
        show_help
        exit 1
    fi
}

main "$@"
