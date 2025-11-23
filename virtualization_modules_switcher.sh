#!/bin/bash

# Exit on error, undefined variables, and pipe failures
# Note: Some functions need to handle errors manually, so we use set +e temporarily where needed
set -euo pipefail

# =============================================================================
# SCRIPT TO MANAGE VIRTUALIZATION MODULES
# =============================================================================

# Script name for help messages
# Can be overridden by setting SCRIPT_NAME environment variable
# When used with an alias, set: SCRIPT_NAME=vmm
SCRIPT_NAME="${SCRIPT_NAME:-$(basename "$0")}"

# =============================================================================
# CONSTANTS
# =============================================================================
readonly KVM="kvm"
readonly VIRTUALBOX="virtualbox"
readonly VMWARE="vmware"

# Global verbose flag
VERBOSE="${VERBOSE:-false}"

# =============================================================================
# SIGNAL HANDLING
# =============================================================================

# Function to handle script interruption (Ctrl+C)
# Exit code 130 is standard for SIGINT (Ctrl+C)
cleanup_on_exit() {
    echo "" >&2
    exit 130
}

# Set up signal handlers for clean interruption
trap 'cleanup_on_exit' INT TERM

# =============================================================================
# UTILITY FUNCTIONS
# =============================================================================

# Log verbose messages if verbose mode is enabled
# Usage: log_verbose "message"
log_verbose() {
    if [ "$VERBOSE" = true ]; then
        echo "[VERBOSE] $1" >&2
    fi
}

# Log error messages
# Usage: log_error "message"
log_error() {
    echo "ERROR: $1" >&2
}

# Execute command with optional error suppression based on verbose mode
# Usage: run_cmd_silent "command" [description]
run_cmd_silent() {
    local cmd="$1"
    local desc="${2:-}"
    
    if [ "$VERBOSE" = true ] && [ -n "$desc" ]; then
        log_verbose "Executing: $desc"
    fi
    
    # For commands that may fail intentionally (like modprobe -r), suppress errors
    eval "$cmd" 2>/dev/null || true
}

# Execute command with error handling
# Usage: run_cmd "command" [error_message]
run_cmd() {
    local cmd="$1"
    local error_msg="${2:-Command failed}"
    
    if [ "$VERBOSE" = true ]; then
        log_verbose "Executing: $cmd"
    fi
    
    if ! eval "$cmd"; then
        log_error "$error_msg"
        return 1
    fi
    return 0
}

# Check if a command exists
# Usage: command_exists "command_name"
command_exists() {
    command -v "$1" &>/dev/null
}

# Validate that required system commands are available
# Returns 0 if all commands exist, 1 otherwise
validate_prerequisites() {
    local missing_commands=()
    local required_commands=("modprobe" "lsmod" "modinfo")
    
    for cmd in "${required_commands[@]}"; do
        if ! command_exists "$cmd"; then
            missing_commands+=("$cmd")
        fi
    done
    
    if [ ${#missing_commands[@]} -gt 0 ]; then
        log_error "Missing required commands: ${missing_commands[*]}"
        echo "Please install the required tools to use this script." >&2
        return 1
    fi
    
    log_verbose "All prerequisites validated"
    return 0
}

# Check if user has sudo privileges
# Returns 0 if sudo is available and user has privileges, 1 otherwise
check_sudo_privileges() {
    if ! command_exists sudo; then
        log_error "sudo command not found. This script requires sudo privileges."
        return 1
    fi
    
    # Test sudo access (non-interactive)
    set +e
    if sudo -n true 2>/dev/null; then
        set -e
        log_verbose "Sudo privileges confirmed"
    else
        set -e
        # If non-interactive fails, check if we can prompt
        log_verbose "Sudo access will be requested when needed"
    fi
    
    return 0
}

# =============================================================================
# ARCHITECTURE DETECTION FUNCTIONS
# =============================================================================

# Function to detect CPU vendor
# Returns: "intel", "amd", or "unknown"
# Exit code: 0 if detected, 1 if unknown
detect_cpu_vendor() {
    if [ -f /proc/cpuinfo ]; then
        set +e
        if grep -q "GenuineIntel" /proc/cpuinfo 2>/dev/null; then
            set -e
            echo "intel"
            return 0
        elif grep -q "AuthenticAMD" /proc/cpuinfo 2>/dev/null; then
            set -e
            echo "amd"
            return 0
        fi
        set -e
    fi

    # Fallback: try to detect via lscpu
    if command_exists lscpu; then
        set +e
        local vendor
        vendor="$(lscpu 2>/dev/null | grep -i "vendor id" | awk '{print $3}')"
        set -e
        case "$vendor" in
        GenuineIntel)
            echo "intel"
            return 0
            ;;
        AuthenticAMD)
            echo "amd"
            return 0
            ;;
        esac
    fi

    echo "unknown"
    return 1
}

# =============================================================================
# VALIDATION FUNCTIONS
# =============================================================================

# Validate module combinations
# Args: module names as separate arguments
# Returns: 0 if the combination is valid, 1 otherwise
validate_module_combination() {
    local modules=("$@")

    # Validate module combinations
    # Check if KVM is in the array and if there are other modules
    local has_kvm=false
    local module_count=0
    for module in "${modules[@]}"; do
        module_count=$((module_count + 1))
        if [ "$module" = "$KVM" ]; then
            has_kvm=true
        fi
    done
    
    if [ "$has_kvm" = true ] && [ $module_count -gt 1 ]; then
        print_validation_error
        return 1
    fi

    return 0
}

# Print error message for invalid module combination
# No arguments, uses global SCRIPT_NAME
print_validation_error() {
    echo "ERROR: -kv (--kvm) cannot be combined with -vb (--virtualbox) or -vm (--vmware)" >&2
    echo "KVM must be enabled alone." >&2
    echo "Use: $SCRIPT_NAME -kv" >&2
    echo "Or:  $SCRIPT_NAME -vb -vm" >&2
}

# =============================================================================
# MODULE FUNCTIONS
# =============================================================================

# Function to enable kvm module
# Returns: 0 on success, 1 on failure
enable_kvm() {
    echo "Enabling kvm module..."

    # Stop vmware services (may fail if services don't exist)
    run_cmd_silent "sudo systemctl stop vmware" "Stopping VMware service"
    run_cmd_silent "sudo systemctl stop vmware-workstation-server" "Stopping VMware Workstation Server"
    run_cmd_silent "sudo /etc/init.d/vmware stop" "Stopping VMware (init.d)"

    # Remove vmware modules (may fail if modules not loaded)
    run_cmd_silent "sudo modprobe -r vmnet" "Removing vmnet module"
    run_cmd_silent "sudo modprobe -r vmmon" "Removing vmmon module"

    # Stop virtualbox modules (may fail if modules not loaded)
    run_cmd_silent "sudo modprobe -r vboxdrv" "Removing vboxdrv module"
    run_cmd_silent "sudo modprobe -r vboxnetflt" "Removing vboxnetflt module"
    run_cmd_silent "sudo modprobe -r vboxnetadp" "Removing vboxnetadp module"

    # Enable kvm module
    if ! run_cmd "sudo modprobe kvm" "Failed to enable kvm module. Please check if kvm is supported by your CPU."; then
        return 1
    fi

    # Detect CPU vendor and load appropriate module
    local vendor
    vendor="$(detect_cpu_vendor)"
    if [ "$vendor" = "intel" ]; then
        if ! run_cmd "sudo modprobe kvm_intel" "Failed to load kvm_intel module"; then
            return 1
        fi
    elif [ "$vendor" = "amd" ]; then
        if ! run_cmd "sudo modprobe kvm_amd" "Failed to load kvm_amd module"; then
            return 1
        fi
    else
        log_error "Could not detect CPU vendor. Please enable kvm manually."
        return 1
    fi

    # Print success message
    echo "KVM module enabled successfully."
    return 0
}

# Function to enable virtualbox module
# Returns: 0 on success, 1 on failure
enable_virtualbox() {
    echo "Enabling virtualbox module..."

    # Stop kvm modules (may fail if modules not loaded)
    run_cmd_silent "sudo modprobe -r kvm" "Removing kvm module"
    run_cmd_silent "sudo modprobe -r kvm_intel" "Removing kvm_intel module"
    run_cmd_silent "sudo modprobe -r kvm_amd" "Removing kvm_amd module"

    # Enable virtualbox module
    if ! run_cmd "sudo modprobe vboxdrv" "Failed to load vboxdrv module"; then
        return 1
    fi

    if ! run_cmd "sudo modprobe vboxnetflt" "Failed to load vboxnetflt module"; then
        return 1
    fi

    if ! run_cmd "sudo modprobe vboxnetadp" "Failed to load vboxnetadp module"; then
        return 1
    fi

    # Print success message
    echo "VirtualBox module enabled successfully."
    return 0
}

# Function to enable vmware module
# Returns: 0 on success, 1 on failure
enable_vmware() {
    echo "Enabling vmware module..."

    # Stop kvm modules (may fail if modules not loaded)
    run_cmd_silent "sudo modprobe -r kvm" "Removing kvm module"
    run_cmd_silent "sudo modprobe -r kvm_intel" "Removing kvm_intel module"
    run_cmd_silent "sudo modprobe -r kvm_amd" "Removing kvm_amd module"

    # Enable vmware module
    if ! run_cmd "sudo modprobe vmmon" "Failed to load vmmon module"; then
        return 1
    fi

    if ! run_cmd "sudo modprobe vmnet" "Failed to load vmnet module"; then
        return 1
    fi

    # Print success message
    echo "VMware module enabled successfully."
    return 0
}

# =============================================================================
# HELP FUNCTIONS
# =============================================================================

# Function to list all installed virtualization modules
# No arguments
# Returns: 0 always
list_modules() {
    echo "=== Installed Virtualization Modules ==="
    echo ""

    # Check KVM modules
    echo "KVM Modules:"
    local kvm_found=false
    set +e
    if modinfo kvm &>/dev/null; then
        echo "  ✓ kvm"
        kvm_found=true
    fi
    if modinfo kvm_intel &>/dev/null; then
        echo "  ✓ kvm_intel"
        kvm_found=true
    fi
    if modinfo kvm_amd &>/dev/null; then
        echo "  ✓ kvm_amd"
        kvm_found=true
    fi
    set -e
    if [ "$kvm_found" = false ]; then
        echo "  ✗ No KVM modules found"
    fi
    echo ""

    # Check VirtualBox modules
    echo "VirtualBox Modules:"
    local vbox_found=false
    set +e
    if modinfo vboxdrv &>/dev/null; then
        echo "  ✓ vboxdrv"
        vbox_found=true
    fi
    if modinfo vboxnetflt &>/dev/null; then
        echo "  ✓ vboxnetflt"
        vbox_found=true
    fi
    if modinfo vboxnetadp &>/dev/null; then
        echo "  ✓ vboxnetadp"
        vbox_found=true
    fi
    set -e
    if [ "$vbox_found" = false ]; then
        echo "  ✗ No VirtualBox modules found"
    fi
    echo ""

    # Check VMware modules
    echo "VMware Modules:"
    local vmware_found=false
    local kernel_version
    kernel_version="$(uname -r)"

    # Helper function to check if VMware module exists
    check_vmware_module() {
        local module_name="$1"
        set +e
        # Try modinfo first (works for some installations)
        if modinfo "$module_name" &>/dev/null; then
            set -e
            return 0
        fi
        set -e
        # Check for module file directly (works for other installations)
        if [ -f "/lib/modules/$kernel_version/misc/${module_name}.ko" ]; then
            return 0
        fi
        set +e
        if find /lib/modules -name "${module_name}.ko" 2>/dev/null | grep -q .; then
            set -e
            return 0
        fi
        set -e
        return 1
    }

    # Check for vmmon and vmnet modules
    if check_vmware_module vmmon; then
        echo "  ✓ vmmon"
        vmware_found=true
    fi

    if check_vmware_module vmnet; then
        echo "  ✓ vmnet"
        vmware_found=true
    fi

    # Last resort: check for VMware installation via services/binaries
    if [ "$vmware_found" = false ]; then
        set +e
        local has_service=false
        if systemctl list-unit-files 2>/dev/null | grep -q "vmware.service"; then
            has_service=true
        fi
        set -e
        if [ "$has_service" = true ] || \
           command_exists vmware || \
           command_exists vmware-workstation; then
            echo "  ✓ VMware installed (modules may need compilation)"
            vmware_found=true
        fi
    fi

    if [ "$vmware_found" = false ]; then
        echo "  ✗ No VMware modules found"
    fi
}

# Function to show status of all virtualization modules
# No arguments
# Returns: 0 always
show_status() {
    echo "=== Virtualization Modules Status ==="
    echo ""

    # Check KVM status
    echo "KVM:"
    local kvm_loaded=false
    local lsmod_output
    lsmod_output="$(lsmod)"
    if echo "$lsmod_output" | grep -q "^kvm"; then
        kvm_loaded=true
    fi
    
    if [ "$kvm_loaded" = true ]; then
        local kvm_type=""
        if echo "$lsmod_output" | grep -q "^kvm_intel"; then
            kvm_type="Intel"
        elif echo "$lsmod_output" | grep -q "^kvm_amd"; then
            kvm_type="AMD"
        fi
        if [ -n "$kvm_type" ]; then
            echo "  Status: ✓ Loaded ($kvm_type)"
        else
            echo "  Status: ✓ Loaded (generic)"
        fi
        echo "$lsmod_output" | grep "^kvm" | awk '{printf "    - %s (size: %s, used by: %s)\n", $1, $2, $3}'
    else
        echo "  Status: ✗ Not loaded"
    fi
    echo ""

    # Check VirtualBox status
    echo "VirtualBox:"
    local vbox_loaded=false
    if echo "$lsmod_output" | grep -q "^vboxdrv"; then
        vbox_loaded=true
    fi
    
    if [ "$vbox_loaded" = true ]; then
        echo "  Status: ✓ Loaded"
        echo "$lsmod_output" | grep "^vbox" | awk '{printf "    - %s (size: %s, used by: %s)\n", $1, $2, $3}'
    else
        echo "  Status: ✗ Not loaded"
    fi
    echo ""

    # Check VMware status
    echo "VMware:"
    local vmware_loaded=false
    if echo "$lsmod_output" | grep -q "^vmmon"; then
        vmware_loaded=true
    fi
    
    if [ "$vmware_loaded" = true ]; then
        echo "  Status: ✓ Loaded"
        echo "$lsmod_output" | grep "^vm" | awk '{printf "    - %s (size: %s, used by: %s)\n", $1, $2, $3}'
    else
        echo "  Status: ✗ Not loaded"
    fi
    echo ""

    # Summary
    echo "Summary:"
    local loaded_count=0
    local kvm_check=false
    local vbox_check=false
    local vmware_check=false
    
    if echo "$lsmod_output" | grep -q "^kvm"; then
        kvm_check=true
    fi
    if echo "$lsmod_output" | grep -q "^vboxdrv"; then
        vbox_check=true
    fi
    if echo "$lsmod_output" | grep -q "^vmmon"; then
        vmware_check=true
    fi
    
    if [ "$kvm_check" = true ]; then
        loaded_count=$((loaded_count + 1))
    fi
    if [ "$vbox_check" = true ]; then
        loaded_count=$((loaded_count + 1))
    fi
    if [ "$vmware_check" = true ]; then
        loaded_count=$((loaded_count + 1))
    fi

    if [ $loaded_count -eq 0 ]; then
        echo "  No virtualization modules are currently loaded"
    elif [ $loaded_count -eq 1 ]; then
        echo "  1 virtualization module is currently loaded"
    else
        echo "  $loaded_count virtualization modules are currently loaded"
    fi
}

# Function to show help message
# No arguments
# Uses global SCRIPT_NAME
show_help() {
    cat <<EOF
Usage: $SCRIPT_NAME [OPTIONS]

Manage virtualization modules (KVM, VirtualBox, VMware) on Linux systems.

OPTIONS:
    -h, --help              Display this help message and exit
    -v, --verbose           Enable verbose output
    -kv, --kvm              Enable KVM module and disable other virtualization modules
    -vb, --virtualbox       Enable VirtualBox modules and disable KVM
    -vm, --vmware           Enable VMware modules and disable KVM
    -s, --status            Show current status of all virtualization modules
    -l, --list              List all installed virtualization modules

MODULE COMBINATIONS:
    -kv                     KVM only (cannot be combined with other modules)
    -vb -vm                 VirtualBox and VMware together (KVM will be disabled)
    -vb                     VirtualBox only
    -vm                     VMware only

EXAMPLES:
    $SCRIPT_NAME -l                     List all installed virtualization modules
    $SCRIPT_NAME -s                     Show current status of loaded modules
    $SCRIPT_NAME -kv                    Enable KVM module
    $SCRIPT_NAME -vb                    Enable VirtualBox modules
    $SCRIPT_NAME -vm                    Enable VMware modules
    $SCRIPT_NAME -vb -vm                Enable both VirtualBox and VMware modules

NOTES:
    - KVM cannot be combined with VirtualBox or VMware
    - VirtualBox and VMware can be enabled simultaneously
    - Requires sudo privileges to load/unload kernel modules
    - The script automatically detects CPU architecture (Intel/AMD) for KVM

EOF
}

# =============================================================================
# MAIN FUNCTION
# =============================================================================

# Main function
# Args: command line arguments
# Returns: 0 on success, 1 on error
main() {
    local modules=()
    
    # Validate prerequisites before proceeding
    if ! validate_prerequisites; then
        exit 1
    fi
    
    # Check sudo privileges (warning only, will prompt when needed)
    check_sudo_privileges || true

    # Process command line arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
        -h | --help)
            show_help
            exit 0
            ;;
        -v | --verbose)
            VERBOSE=true
            shift
            ;;
        -l | --list)
            list_modules
            exit 0
            ;;
        -kv | --kvm)
            modules+=("$KVM")
            shift
            ;;
        -vb | --virtualbox)
            modules+=("$VIRTUALBOX")
            shift
            ;;
        -vm | --vmware)
            modules+=("$VMWARE")
            shift
            ;;
        -s | --status)
            show_status
            exit 0
            ;;
        *)
            echo "ERROR: Invalid argument: $1" >&2
            show_help
            exit 1
            ;;
        esac
    done

    # Validate module combinations
    if [ ${#modules[@]} -gt 0 ]; then
        if ! validate_module_combination "${modules[@]}"; then
            exit 1
        fi

        # Process modules
        local failed=false
        for module in "${modules[@]}"; do
            case $module in
            $KVM)
                if ! enable_kvm; then
                    failed=true
                fi
                ;;
            $VIRTUALBOX)
                if ! enable_virtualbox; then
                    failed=true
                fi
                ;;
            $VMWARE)
                if ! enable_vmware; then
                    failed=true
                fi
                ;;
            esac
        done
        if [ "$failed" = true ]; then
            exit 1
        fi
    fi
}

# =============================================================================
# EXECUTION
# =============================================================================

main "$@"
