#!/bin/bash
set -euo pipefail

# =============================
# Zyper VM Manager (No-KVM / Software Emulation Mode)
# =============================

display_header() {
    clear
    cat << "EOF"
========================================================================
  _____ ______ _____  ______ _____   __     ____  __ 
 / ____|  ____|  __ \|  ____|  __ \  \ \   / /  \/  |
| |    | |__  | |__) | |__  | |__) |  \ \_/ /| \  / |
| |    |  __| |  _  /|  __| |  _  /    \   / | |\/| |
| |____| |____| | \ \| |____| | \ \     | |  | |  | |
 \_____|______|_|  \_\______|_|  \_\    |_|  |_|  |_|
                                                     
                    POWERED BY ZYPER VM
========================================================================
EOF
    echo
}

print_status() {
    local type=$1
    local message=$2
    
    case $type in
        "INFO") echo -e "\033[1;34m[INFO]\033[0m $message" ;;
        "WARN") echo -e "\033[1;33m[WARN]\033[0m $message" ;;
        "ERROR") echo -e "\033[1;31m[ERROR]\033[0m $message" ;;
        "SUCCESS") echo -e "\033[1;32m[SUCCESS]\033[0m $message" ;;
        "INPUT") echo -e "\033[1;36m[INPUT]\033[0m $message" ;;
        *) echo "[$type] $message" ;;
    esac
}

validate_input() {
    local type=$1
    local value=$2
    
    case $type in
        "number")
            if ! [[ "$value" =~ ^[0-9]+$ ]]; then
                print_status "ERROR" "Must be a number"
                return 1
            fi
            ;;
        "size")
            if ! [[ "$value" =~ ^[0-9]+[GgMm]$ ]]; then
                print_status "ERROR" "Must be a size with unit (e.g., 20G, 512M)"
                return 1
            fi
            ;;
        "port")
            if ! [[ "$value" =~ ^[0-9]+$ ]] || [ "$value" -lt 23 ] || [ "$value" -gt 65535 ]; then
                print_status "ERROR" "Must be a valid port number (23-65535)"
                return 1
            fi
            ;;
        "name")
            if ! [[ "$value" =~ ^[a-zA-Z0-9_-]+$ ]]; then
                print_status "ERROR" "VM name can only contain letters, numbers, hyphens, and underscores"
                return 1
            fi
            ;;
        "username")
            if ! [[ "$value" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
                print_status "ERROR" "Username must start with a letter/underscore"
                return 1
            fi
            ;;
    esac
    return 0
}

check_dependencies() {
    local deps=("qemu-system-x86_64" "wget" "cloud-localds" "qemu-img")
    local missing_deps=()
    
    for dep in "${deps[@]}"; do
        if ! command -v "$dep" &> /dev/null; then
            missing_deps+=("$dep")
        fi
    done
    
    if [ ${#missing_deps[@]} -ne 0 ]; then
        print_status "ERROR" "Missing dependencies: ${missing_deps[*]}"
        print_status "INFO" "Install via: sudo apt update && sudo apt install -y qemu-system-x86 qemu-utils cloud-image-utils wget openssl"
        exit 1
    fi
}

cleanup() {
    if [ -f "user-data" ]; then rm -f "user-data"; fi
    if [ -f "meta-data" ]; then rm -f "meta-data"; fi
}

get_vm_list() {
    find "$VM_DIR" -name "*.conf" -exec basename {} .conf \; 2>/dev/null | sort
}

load_vm_config() {
    local vm_name=$1
    local config_file="$VM_DIR/$vm_name.conf"
    
    if [[ -f "$config_file" ]]; then
        unset VM_NAME OS_TYPE CODENAME IMG_URL HOSTNAME USERNAME PASSWORD
        unset DISK_SIZE MEMORY CPUS SSH_PORT GUI_MODE PORT_FORWARDS IMG_FILE SEED_FILE CREATED
        source "$config_file"
        return 0
    else
        print_status "ERROR" "Configuration for VM '$vm_name' not found"
        return 1
    fi
}

save_vm_config() {
    local config_file="$VM_DIR/$VM_NAME.conf"
    
    cat > "$config_file" <<EOF
VM_NAME="$VM_NAME"
OS_TYPE="$OS_TYPE"
CODENAME="$CODENAME"
IMG_URL="$IMG_URL"
HOSTNAME="$HOSTNAME"
USERNAME="$USERNAME"
PASSWORD="$PASSWORD"
DISK_SIZE="$DISK_SIZE"
MEMORY="$MEMORY"
CPUS="$CPUS"
SSH_PORT="$SSH_PORT"
GUI_MODE="$GUI_MODE"
PORT_FORWARDS="$PORT_FORWARDS"
IMG_FILE="$IMG_FILE"
SEED_FILE="$SEED_FILE"
CREATED="$CREATED"
EOF
    print_status "SUCCESS" "Configuration saved."
}

create_new_vm() {
    print_status "INFO" "Creating a new Zyper Virtual Machine (No-KVM Mode)"
    
    local os_options=()
    local i=1
    for os in "${!OS_OPTIONS[@]}"; do
        echo "   $i) $os"
        os_options[$i]="$os"
        ((i++))
    done
    
    while true; do
        read -p "$(print_status "INPUT" "Enter OS choice (1-${#OS_OPTIONS[@]}): ")" choice
        if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le ${#OS_OPTIONS[@]} ]; then
            local os="${os_options[$choice]}"
            IFS='|' read -r OS_TYPE CODENAME IMG_URL DEFAULT_HOSTNAME DEFAULT_USERNAME DEFAULT_PASSWORD <<< "${OS_OPTIONS[$os]}"
            break
        else
            print_status "ERROR" "Invalid selection."
        fi
    done

    while true; do
        read -p "$(print_status "INPUT" "VM Name (default: $DEFAULT_HOSTNAME): ")" VM_NAME
        VM_NAME="${VM_NAME:-$DEFAULT_HOSTNAME}"
        if validate_input "name" "$VM_NAME"; then
            if [[ -f "$VM_DIR/$VM_NAME.conf" ]]; then
                print_status "ERROR" "VM name already exists!"
            else
                break
            fi
        fi
    done

    read -p "$(print_status "INPUT" "Hostname (default: $VM_NAME): ")" HOSTNAME
    HOSTNAME="${HOSTNAME:-$VM_NAME}"

    read -p "$(print_status "INPUT" "Username (default: $DEFAULT_USERNAME): ")" USERNAME
    USERNAME="${USERNAME:-$DEFAULT_USERNAME}"

    read -s -p "$(print_status "INPUT" "Password (default: $DEFAULT_PASSWORD): ")" PASSWORD
    PASSWORD="${PASSWORD:-$DEFAULT_PASSWORD}"
    echo

    read -p "$(print_status "INPUT" "Disk Size (default: 20G): ")" DISK_SIZE
    DISK_SIZE="${DISK_SIZE:-20G}"

    read -p "$(print_status "INPUT" "Memory in MB (default: 1024): ")" MEMORY
    MEMORY="${MEMORY:-1024}"

    read -p "$(print_status "INPUT" "CPUs (default: 1): ")" CPUS
    CPUS="${CPUS:-1}"

    read -p "$(print_status "INPUT" "SSH Port (default: 2222): ")" SSH_PORT
    SSH_PORT="${SSH_PORT:-2222}"

    GUI_MODE=false
    PORT_FORWARDS=""

    IMG_FILE="$VM_DIR/$VM_NAME.qcow2"
    SEED_FILE="$VM_DIR/$VM_NAME-seed.iso"
    CREATED="$(date)"

    setup_vm_image
    save_vm_config
}

setup_vm_image() {
    print_status "INFO" "Preparing base disk image..."
    mkdir -p "$VM_DIR"
    local BASE_IMG="$VM_DIR/base-${CODENAME}.qcow2"

    if [[ ! -f "$BASE_IMG" ]]; then
        print_status "INFO" "Downloading base image..."
        wget --progress=bar:force "$IMG_URL" -O "$BASE_IMG.tmp"
        mv "$BASE_IMG.tmp" "$BASE_IMG"
    fi

    if [[ ! -f "$IMG_FILE" ]]; then
        qemu-img create -f qcow2 -b "$BASE_IMG" -F qcow2 "$IMG_FILE" "$DISK_SIZE"
    fi

    cat > user-data <<EOF
#cloud-config
hostname: $HOSTNAME
ssh_pwauth: true
disable_root: false
users:
  - name: $USERNAME
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    password: $(openssl passwd -6 "$PASSWORD" | tr -d '\n')
chpasswd:
  list: |
    root:$PASSWORD
    $USERNAME:$PASSWORD
  expire: false
EOF

    cat > meta-data <<EOF
instance-id: iid-$VM_NAME
local-hostname: $HOSTNAME
EOF

    cloud-localds "$SEED_FILE" user-data meta-data
    print_status "SUCCESS" "Zyper VM '$VM_NAME' disk setup completed."
}

start_vm() {
    local vm_name=$1
    if load_vm_config "$vm_name"; then
        print_status "WARN" "Starting Zyper VM without KVM (TCG Emulation Mode)..."
        print_status "INFO" "Connect via SSH: ssh -p $SSH_PORT $USERNAME@localhost"
        print_status "INFO" "Password: $PASSWORD"

        local qemu_cmd=(
            qemu-system-x86_64
            -cpu max
            -m "$MEMORY"
            -smp "$CPUS"
            -drive "file=$IMG_FILE,format=qcow2,if=virtio"
            -drive "file=$SEED_FILE,format=raw,if=virtio"
            -boot order=c
            -nographic
            -serial mon:stdio
        )

        local net_user_config="user,id=n0,hostfwd=tcp::$SSH_PORT-:22"
        qemu_cmd+=(
            -device virtio-net-pci,netdev=n0
            -netdev "$net_user_config"
        )

        "${qemu_cmd[@]}"
    fi
}

is_vm_running() {
    pgrep -f "qemu-system-x86_64.*$1" >/dev/null
}

stop_vm() {
    local vm_name=$1
    if load_vm_config "$vm_name"; then
        if is_vm_running "$vm_name"; then
            pkill -f "qemu-system-x86_64.*$IMG_FILE"
            print_status "SUCCESS" "VM stopped."
        else
            print_status "INFO" "VM is not running."
        fi
    fi
}

delete_vm() {
    local vm_name=$1
    read -p "$(print_status "INPUT" "Delete Zyper VM $vm_name? (y/N): ")" -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        if load_vm_config "$vm_name"; then
            rm -f "$IMG_FILE" "$SEED_FILE" "$VM_DIR/$vm_name.conf"
            print_status "SUCCESS" "Deleted successfully."
        fi
    fi
}

main_menu() {
    while true; do
        display_header
        local vms=($(get_vm_list))
        local vm_count=${#vms[@]}
        
        if [ $vm_count -gt 0 ]; then
            print_status "INFO" "Existing Zyper VMs:"
            for i in "${!vms[@]}"; do
                local status="Stopped"
                if is_vm_running "${vms[$i]}"; then status="Running"; fi
                echo "   $((i+1))) ${vms[$i]} ($status)"
            done
            echo
        fi
        
        echo "1) Create VM"
        if [ $vm_count -gt 0 ]; then
            echo "2) Start VM"
            echo "3) Stop VM"
            echo "4) Delete VM"
        fi
        echo "0) Exit"
        
        read -p "$(print_status "INPUT" "Choice: ")" choice
        case $choice in
            1) create_new_vm ;;
            2) 
               read -p "Select VM Number: " num
               start_vm "${vms[$((num-1))]}" ;;
            3) 
               read -p "Select VM Number: " num
               stop_vm "${vms[$((num-1))]}" ;;
            4) 
               read -p "Select VM Number: " num
               delete_vm "${vms[$((num-1))]}" ;;
            0) exit 0 ;;
        esac
        read -p "Press Enter to continue..."
    done
}

trap cleanup EXIT
check_dependencies

VM_DIR="${VM_DIR:-$HOME/vms}"
mkdir -p "$VM_DIR"

declare -A OS_OPTIONS=(
    ["Ubuntu 22.04"]="ubuntu|jammy|https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-amd64.img|ubuntu22|ubuntu|ubuntu"
    ["Debian 12"]="debian|bookworm|https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-generic-amd64.qcow2|debian12|debian|debian"
    ["Alpine Linux 3.19 (Ultra Light)"]="alpine|latest|https://dl-cdn.alpinelinux.org/alpine/v3.19/releases/x86_64/alpine-virt-3.19.1-x86_64.iso|alpine|root|root"
)

main_menu
