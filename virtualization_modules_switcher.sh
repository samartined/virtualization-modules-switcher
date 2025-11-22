#!/bin/bash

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

# =============================================================================
# ARCHITECTURE DETECTION FUNCTIONS
# ================================

# Function to detect CPU vendor
detect_cpu_vendor() {
    if [ -f /proc/cpuinfo ]; then
        if grep -q "GenuineIntel" /proc/cpuinfo 2>/dev/null; then
            echo "intel"
            return 0
        elif grep -q "AuthenticAMD" /proc/cpuinfo 2>/dev/null; then
            echo "amd"
            return 0
        fi
    fi

    # Fallback: try to detect via lscpu
    if command -v lscpu &>/dev/null; then
        local vendor=$(lscpu 2>/dev/null | grep -i "vendor id" | awk '{print $3}')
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
# Return 0 if the combination is valid, 1 otherwise
validate_module_combination() {
    local modules=("$@")

    # Validate module combinations
    if [[ " ${modules[@]} " =~ " $KVM " ]] && [ ${#modules[@]} -gt 1 ]; then
        print_validation_error
        return 1
    fi

    return 0
}

# Print error message for invalid module combination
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
enable_kvm() {
    echo "Enabling kvm module..."

    # Stop vmware services
    sudo systemctl stop vmware 2>/dev/null
    sudo systemctl stop vmware-workstation-server 2>/dev/null
    sudo /etc/init.d/vmware stop 2>/dev/null

    # Remove vmware modules
    sudo modprobe -r vmnet 2>/dev/null
    sudo modprobe -r vmmon 2>/dev/null

    # Stop virtualbox services
    sudo modprobe -r vboxdrv 2>/dev/null
    sudo modprobe -r vboxnetflt 2>/dev/null
    sudo modprobe -r vboxnetadp 2>/dev/null

    # Enable kvm module
    sudo modprobe kvm
    if [ $? -ne 0 ]; then
        echo "ERROR: Failed to enable kvm module. Please check if kvm is supported by your CPU." >&2
        return 1
    fi

    # Detect CPU vendor and load appropriate module
    local vendor=$(detect_cpu_vendor)
    if [ "$vendor" = "intel" ]; then
        sudo modprobe kvm_intel
        if [ $? -ne 0 ]; then
            echo "ERROR: Failed to load kvm_intel module" >&2
            return 1
        fi
    elif [ "$vendor" = "amd" ]; then
        sudo modprobe kvm_amd
        if [ $? -ne 0 ]; then
            echo "ERROR: Failed to load kvm_amd module" >&2
            return 1
        fi
    else
        echo "ERROR: Could not detect CPU vendor. Please enable kvm manually." >&2
        return 1
    fi

    # Print success message
    echo "KVM module enabled successfully."
    return 0
}

# Function to enable virtualbox module
enable_virtualbox() {
    echo "Enabling virtualbox module..."

    # Stop kvm module
    sudo modprobe -r kvm 2>/dev/null
    sudo modprobe -r kvm_intel 2>/dev/null
    sudo modprobe -r kvm_amd 2>/dev/null

    # Enable virtualbox module
    sudo modprobe vboxdrv
    if [ $? -ne 0 ]; then
        echo "ERROR: Failed to load vboxdrv module" >&2
        return 1
    fi

    sudo modprobe vboxnetflt
    if [ $? -ne 0 ]; then
        echo "ERROR: Failed to load vboxnetflt module" >&2
        return 1
    fi

    sudo modprobe vboxnetadp
    if [ $? -ne 0 ]; then
        echo "ERROR: Failed to load vboxnetadp module" >&2
        return 1
    fi

    # Print success message
    echo "VirtualBox module enabled successfully."
    return 0
}

# Function to enable vmware module
enable_vmware() {
    echo "Enabling vmware module..."

    # Stop kvm module
    sudo modprobe -r kvm 2>/dev/null
    sudo modprobe -r kvm_intel 2>/dev/null
    sudo modprobe -r kvm_amd 2>/dev/null

    # Enable vmware module
    sudo modprobe vmmon
    if [ $? -ne 0 ]; then
        echo "ERROR: Failed to load vmmon module" >&2
        return 1
    fi

    sudo modprobe vmnet
    if [ $? -ne 0 ]; then
        echo "ERROR: Failed to load vmnet module" >&2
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
list_modules() {
    echo "=== Installed Virtualization Modules ==="
    echo ""

    # Check KVM modules
    echo "KVM Modules:"
    local kvm_found=false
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
    if [ "$kvm_found" = false ]; then
        echo "  ✗ No KVM modules found"
    fi
    echo ""

    # Check VirtualBox modules
    echo "VirtualBox Modules:"
    local vbox_found=false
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
    if [ "$vbox_found" = false ]; then
        echo "  ✗ No VirtualBox modules found"
    fi
    echo ""

    # Check VMware modules
    echo "VMware Modules:"
    local vmware_found=false
    local kernel_version=$(uname -r)

    # Check for vmmon module
    # Try modinfo first (works for some installations)
    if modinfo vmmon &>/dev/null; then
        echo "  ✓ vmmon"
        vmware_found=true
    # If modinfo fails, check for module file directly (works for other installations)
    elif [ -f "/lib/modules/$kernel_version/misc/vmmon.ko" ] ||
        find /lib/modules -name "vmmon.ko" 2>/dev/null | grep -q .; then
        echo "  ✓ vmmon"
        vmware_found=true
    fi

    if modinfo vmnet &>/dev/null; then
        echo "  ✓ vmnet"
        vmware_found=true
    elif [ -f "/lib/modules/$kernel_version/misc/vmnet.ko" ] ||
        find /lib/modules -name "vmnet.ko" 2>/dev/null | grep -q .; then
        echo "  ✓ vmnet"
        vmware_found=true
    fi

    if [ "$vmware_found" = false ]; then
        if systemctl list-unit-files 2>/dev/null | grep -q "vmware.service" ||
            command -v vmware &>/dev/null ||
            command -v vmware-workstation &>/dev/null; then
            echo "  ✓ VMware installed (modules may need compilation)"
            vmware_found=true
        fi
    fi

    if [ "$vmware_found" = false ]; then
        echo "  ✗ No VMware modules found"
    fi
}

# Function to show status of all virtualization modules
show_status() {
    echo "=== Virtualization Modules Status ==="
    echo ""

    # Check KVM status
    echo "KVM:"
    if lsmod | grep -q "^kvm"; then
        local kvm_type=""
        if lsmod | grep -q "^kvm_intel"; then
            kvm_type="Intel"
        elif lsmod | grep -q "^kvm_amd"; then
            kvm_type="AMD"
        fi
        if [ -n "$kvm_type" ]; then
            echo "  Status: ✓ Loaded ($kvm_type)"
        else
            echo "  Status: ✓ Loaded (generic)"
        fi
        lsmod | grep "^kvm" | awk '{printf "    - %s (size: %s, used by: %s)\n", $1, $2, $3}'
    else
        echo "  Status: ✗ Not loaded"
    fi
    echo ""

    # Check VirtualBox status
    echo "VirtualBox:"
    if lsmod | grep -q "^vboxdrv"; then
        echo "  Status: ✓ Loaded"
        lsmod | grep "^vbox" | awk '{printf "    - %s (size: %s, used by: %s)\n", $1, $2, $3}'
    else
        echo "  Status: ✗ Not loaded"
    fi
    echo ""

    # Check VMware status
    echo "VMware:"
    if lsmod | grep -q "^vmmon"; then
        echo "  Status: ✓ Loaded"
        lsmod | grep "^vm" | awk '{printf "    - %s (size: %s, used by: %s)\n", $1, $2, $3}'
    else
        echo "  Status: ✗ Not loaded"
    fi
    echo ""

    # Summary
    echo "Summary:"
    local loaded_count=0
    if lsmod | grep -q "^kvm"; then
        loaded_count=$((loaded_count + 1))
    fi
    if lsmod | grep -q "^vboxdrv"; then
        loaded_count=$((loaded_count + 1))
    fi
    if lsmod | grep -q "^vmmon"; then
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

# Function to show help
show_help() {
    cat <<EOF
Usage: $SCRIPT_NAME [OPTIONS]

Manage virtualization modules (KVM, VirtualBox, VMware) on Linux systems.

OPTIONS:
    -h, --help              Display this help message and exit
    -v, --verbose           Enable verbose output (currently not implemented)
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

main() {
    local modules=()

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
