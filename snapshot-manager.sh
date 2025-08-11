#!/bin/bash

# Proxmox Tools - Snapshot Management
# Uses native Proxmox commands: lxc, pct, pvesh
#
# Author: Faheem Alvi
# License: Open Source (MIT License)
# Description: Create and restore snapshots for LXC containers and VMs

# Colors
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly NC='\033[0m'

# Logging
log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# Help
show_help() {
    cat << EOF
Usage: $0 [OPTIONS]

Options:
    --vm ID              VM/CT ID (required)
    --name NAME          Snapshot name (required)
    --restore            Restore from snapshot instead of creating
    --storage NAME       Storage location
    --quiesce            Quiesce filesystem (VMs only)
    --memory             Include memory state (VMs only)
    --force              Force operation
    --dry-run            Show what would be done
    --help               Show this help

Examples:
    $0 --vm 100 --name "daily-backup"
    $0 --restore --vm 100 --name "daily-backup"
    $0 --vm 100 --name "full-backup" --quiesce --memory
EOF
}

# Get VM type (lxc or qemu)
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

# Create snapshot
create_snapshot() {
    local vm_id="$1"
    local name="$2"
    local storage="${3:-}"
    local quiesce="$4"
    local memory="$5"
    local dry_run="$6"
    
    local vm_type=$(get_vm_type "$vm_id")
    
    if [[ "$vm_type" == "unknown" ]]; then
        log_error "VM/CT $vm_id not found"
        return 1
    fi
    
    log_info "Creating snapshot '$name' for $vm_type $vm_id"
    
    if [[ "$dry_run" == "true" ]]; then
        log_info "[DRY-RUN] Would create snapshot '$name' for $vm_type $vm_id"
        return 0
    fi
    
    local cmd=""
    if [[ "$vm_type" == "lxc" ]]; then
        cmd="pct snapshot $vm_id $name"
        if [[ -n "$storage" ]]; then
            cmd="$cmd --storage $storage"
        fi
    else
        cmd="qm snapshot $vm_id $name"
        if [[ "$quiesce" == "true" ]]; then
            cmd="$cmd --quiesce"
        fi
        if [[ "$memory" == "true" ]]; then
            cmd="$cmd --vmstate"
        fi
        if [[ -n "$storage" ]]; then
            cmd="$cmd --storage $storage"
        fi
    fi
    
    log_info "Running: $cmd"
    if eval "$cmd"; then
        log_success "Snapshot created successfully"
    else
        log_error "Failed to create snapshot"
        return 1
    fi
}

# Restore snapshot
restore_snapshot() {
    local vm_id="$1"
    local name="$2"
    local force="$3"
    local dry_run="$4"
    
    local vm_type=$(get_vm_type "$vm_id")
    
    if [[ "$vm_type" == "unknown" ]]; then
        log_error "VM/CT $vm_id not found"
        return 1
    fi
    
    log_info "Restoring $vm_type $vm_id from snapshot '$name'"
    
    if [[ "$dry_run" == "true" ]]; then
        log_info "[DRY-RUN] Would restore $vm_type $vm_id from snapshot '$name'"
        return 0
    fi
    
    # Check if running
    local is_running=false
    if [[ "$vm_type" == "lxc" ]]; then
        is_running=$(pct list | grep "^$vm_id " | awk '{print $2}' | grep -q "running" && echo "true" || echo "false")
    else
        is_running=$(qm list | grep "^$vm_id " | awk '{print $3}' | grep -q "running" && echo "true" || echo "false")
    fi
    
    if [[ "$is_running" == "true" && "$force" != "true" ]]; then
        log_error "Cannot restore running $vm_type. Stop it first or use --force"
        return 1
    fi
    
    # Confirm restoration
    if [[ "$force" != "true" ]]; then
        echo "WARNING: This will overwrite the current state of $vm_type $vm_id!"
        read -p "Continue? (yes/no): " confirm
        if [[ "$confirm" != "yes" ]]; then
            log_info "Restoration cancelled"
            return 0
        fi
    fi
    
    # Stop if running
    if [[ "$is_running" == "true" ]]; then
        log_info "Stopping $vm_type $vm_id..."
        if [[ "$vm_type" == "lxc" ]]; then
            pct stop "$vm_id"
        else
            qm stop "$vm_id"
        fi
    fi
    
    # Restore
    local cmd=""
    if [[ "$vm_type" == "lxc" ]]; then
        cmd="pct rollback $vm_id $name"
    else
        cmd="qm rollback $vm_id $name"
    fi
    
    log_info "Running: $cmd"
    if eval "$cmd"; then
        log_success "Restoration completed successfully"
    else
        log_error "Failed to restore snapshot"
        return 1
    fi
}

# Main
main() {
    local vm_id=""
    local name=""
    local restore=false
    local storage=""
    local quiesce=false
    local memory=false
    local force=false
    local dry_run=false
    
    # Parse args
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --vm) vm_id="$2"; shift 2 ;;
            --name) name="$2"; shift 2 ;;
            --restore) restore=true; shift ;;
            --storage) storage="$2"; shift 2 ;;
            --quiesce) quiesce=true; shift ;;
            --memory) memory=true; shift ;;
            --force) force=true; shift ;;
            --dry-run) dry_run=true; shift ;;
            --help) show_help; exit 0 ;;
            *) log_error "Unknown option: $1"; show_help; exit 1 ;;
        esac
    done
    
    # Validate
    if [[ -z "$vm_id" || -z "$name" ]]; then
        log_error "VM ID and snapshot name are required"
        show_help
        exit 1
    fi
    
    # Execute
    if [[ "$restore" == "true" ]]; then
        restore_snapshot "$vm_id" "$name" "$force" "$dry_run"
    else
        create_snapshot "$vm_id" "$name" "$storage" "$quiesce" "$memory" "$dry_run"
    fi
}

main "$@"
