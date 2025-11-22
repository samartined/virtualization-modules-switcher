# Virtualization Modules Manager

A Bash script to manage virtualization kernel modules (KVM, VirtualBox, VMware) on Linux systems. This tool allows you to easily switch between different virtualization solutions and manage their kernel modules.

## Features

- **Automatic CPU detection**: Detects Intel or AMD architecture and loads the appropriate KVM module
- **Module conflict management**: Automatically disables conflicting modules when enabling others
- **Status monitoring**: Check which modules are installed and currently loaded
- **Flexible combinations**: VirtualBox and VMware can run simultaneously, but KVM must run alone
- **User-friendly**: Simple command-line interface with clear help messages

## Requirements

- Linux operating system
- Bash shell
- Sudo privileges (required to load/unload kernel modules)
- One or more virtualization solutions installed:
  - KVM/QEMU
  - VirtualBox
  - VMware Workstation/Player

## Installation

### Option 1: Alias (Recommended)

Add the following to your `~/.zshrc` or `~/.bashrc`:

```bash
alias vmm='SCRIPT_NAME=vmm /path/to/virtualization_modules_manager.sh'
```

Or as a function (more flexible):

```bash
vmm() {
    SCRIPT_NAME=vmm /path/to/virtualization_modules_manager.sh "$@"
}
```

**Note**: The recommended alias name is `vmm` (Virtualization Modules Manager). This ensures the help messages display correctly.

After adding the alias, reload your shell configuration:

```bash
source ~/.zshrc  # or source ~/.bashrc
```

### Option 2: Direct Execution

You can also execute the script directly:

```bash
./virtualization_modules_manager.sh [OPTIONS]
```

## Usage

### Basic Commands

```bash
# Show help
vmm -h
vmm --help

# List all installed virtualization modules
vmm -l
vmm --list

# Show current status of loaded modules
vmm -s
vmm --status

# Enable KVM
vmm -kv
vmm --kvm

# Enable VirtualBox
vmm -vb
vmm --virtualbox

# Enable VMware
vmm -vm
vmm --vmware
```

### Module Combinations

**KVM** must be enabled alone (cannot be combined with other modules):
```bash
vmm -kv                    # ✅ Valid
vmm -kv -vb                # ❌ Error: KVM cannot be combined
vmm -kv -vm                # ❌ Error: KVM cannot be combined
```

**VirtualBox and VMware** can be enabled together:
```bash
vmm -vb -vm                # ✅ Valid: Both enabled, KVM disabled
vmm -vb                    # ✅ Valid: VirtualBox only
vmm -vm                    # ✅ Valid: VMware only
```

### Examples

```bash
# Check what modules are installed
vmm -l

# Check current status
vmm -s

# Switch to KVM for QEMU/libvirt
vmm -kv

# Enable both VirtualBox and VMware
vmm -vb -vm

# Switch back to VirtualBox only
vmm -vb
```

## How It Works

### Module Management

When you enable a virtualization solution, the script:

1. **Stops conflicting services**: Automatically stops services of other virtualization solutions
2. **Unloads conflicting modules**: Removes kernel modules that conflict with the selected solution
3. **Loads required modules**: Loads the necessary kernel modules for the selected solution
4. **Architecture detection**: For KVM, automatically detects Intel or AMD CPU and loads the appropriate module

### Module Conflicts

- **KVM** conflicts with both VirtualBox and VMware
- **VirtualBox** conflicts with KVM (but can coexist with VMware)
- **VMware** conflicts with KVM (but can coexist with VirtualBox)

## Command Reference

### Options

| Option | Long Form | Description |
|--------|-----------|-------------|
| `-h` | `--help` | Display help message and exit |
| `-v` | `--verbose` | Enable verbose output (currently not implemented) |
| `-kv` | `--kvm` | Enable KVM module and disable other modules |
| `-vb` | `--virtualbox` | Enable VirtualBox modules and disable KVM |
| `-vm` | `--vmware` | Enable VMware modules and disable KVM |
| `-s` | `--status` | Show current status of all virtualization modules |
| `-l` | `--list` | List all installed virtualization modules |

### Exit Codes

- `0`: Success
- `1`: Error (invalid arguments, module loading failure, etc.)

## Troubleshooting

### Permission Denied

If you get permission errors, ensure you have sudo privileges:

```bash
sudo vmm -kv
```

The script will prompt for your password when needed.

### Module Not Found

If a module is not found:

1. Ensure the virtualization solution is properly installed
2. Check if kernel modules need to be compiled (especially for VMware)
3. Verify kernel headers are installed: `sudo apt install linux-headers-$(uname -r)`

### KVM Not Working

If KVM fails to load:

1. Check if virtualization is enabled in BIOS/UEFI
2. Verify CPU supports virtualization: `grep -E 'vmx|svm' /proc/cpuinfo`
3. Check if KVM modules are available: `modinfo kvm`

### VMware Modules Not Detected

The script uses multiple methods to detect VMware modules:
- First tries `modinfo` (standard method)
- Falls back to checking module files directly
- Checks for VMware services/binaries as last resort

If VMware is installed but not detected, ensure the modules are compiled for your current kernel.

## Architecture Detection

The script automatically detects your CPU architecture:

- **Intel CPUs**: Loads `kvm_intel` module
- **AMD CPUs**: Loads `kvm_amd` module

Detection methods:
1. Checks `/proc/cpuinfo` for "GenuineIntel" or "AuthenticAMD"
2. Falls back to `lscpu` command if available

## Module Details

### KVM Modules
- `kvm`: Generic KVM module
- `kvm_intel`: Intel-specific KVM module
- `kvm_amd`: AMD-specific KVM module

### VirtualBox Modules
- `vboxdrv`: Main VirtualBox driver
- `vboxnetflt`: Network filter
- `vboxnetadp`: Network adapter

### VMware Modules
- `vmmon`: Virtual machine monitor
- `vmnet`: Virtual network

## Contributing

Feel free to submit issues or pull requests if you find bugs or have suggestions for improvements.

## License

This script is provided as-is for personal and educational use.

## Author

Created for managing virtualization modules on Linux systems.

---

**Note**: Always ensure you have proper backups before modifying kernel modules, and be aware that switching between virtualization solutions may affect running virtual machines.

