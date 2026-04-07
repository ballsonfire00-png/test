#!/bin/bash
# Utility functions

source "$(dirname "${BASH_SOURCE[0]}")/colors.sh"

LOG_FILE="/var/log/video-hotspot-setup.log"

log_setup() {
    local msg="$1"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "$timestamp | $msg" >> "$LOG_FILE" 2>/dev/null || true
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        print_error "This script must be run as root (use sudo)."
        exit 1
    fi
    
    # Detect original user properly
    if [ -n "$SUDO_USER" ] && [ "$SUDO_USER" != "root" ]; then
        ORIGINAL_USER="$SUDO_USER"
    elif [ -n "$PKEXEC_UID" ]; then
        ORIGINAL_USER=$(id -un "$PKEXEC_UID")
    else
        # Running directly as root (Docker, CI, etc.)
        ORIGINAL_USER="root"
    fi
}

get_original_user() {
    echo "${SUDO_USER:-$USER}"
}

detect_wifi_interface() {
    local iface=$(iw dev | awk '$1=="Interface"{print $2}' | head -1)
    if [ -z "$iface" ]; then
        print_error "No wireless interface found."
        exit 1
    fi
    echo "$iface"
}

check_ap_support() {
    local iface="$1"
    if ! iw list | grep -A 10 "Supported interface modes" | grep -q "\* AP"; then
        print_error "Wi-Fi adapter does not support AP mode."
        exit 1
    fi
}

get_gateway_ip() {
    local iface="$1"
    local ip=$(ip -4 addr show "$iface" | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | head -1)
    echo "${ip:-10.42.0.1}"
}

show_help() {
    cat << EOF
Video Hotspot Setup - Create a WiFi hotspot with video sharing

USAGE:
    sudo ./video-hotspot [OPTIONS]

OPTIONS:
    -s, --ssid SSID          Hotspot network name (default: VideoShare)
    -p, --password PASS      Hotspot password (min 8 chars, required if using auth)
    -f, --folder PATH        Path to video folder (default: ~/Videos/Shared)
    -n, --no-password        Create open network without password
    -i, --interface IFACE    WiFi interface (auto-detected if not specified)
    -h, --help               Show this help message

EXAMPLES:
    sudo ./video-hotspot
    sudo ./video-hotspot -s MyHotspot -p SecurePass123
    sudo ./video-hotspot -s GuestWiFi -n -f /media/videos

EOF
}

parse_args() {
    ARGS=()
    while [[ $# -gt 0 ]]; do
        case $1 in
            -s|--ssid)
                ARGS+=("SSID='$2'")
                shift 2
                ;;
            -p|--password)
                ARGS+=("PASSWORD='$2'")
                shift 2
                ;;
            -f|--folder)
                ARGS+=("VIDEO_FOLDER='$2'")
                shift 2
                ;;
            -n|--no-password)
                ARGS+=("USE_PASSWORD=false")
                shift
                ;;
            -i|--interface)
                ARGS+=("WIFI_INTERFACE='$2'")
                shift 2
                ;;
            *)
                print_error "Unknown option: $1"
                echo "Use --help for usage information."
                exit 1
                ;;
        esac
    done
}

run_interactive_setup() {
    print_section "Interactive Configuration"
    
    read -p "Enter Hotspot SSID [VideoShare]: " input_ssid
    CONFIG_SSID=${input_ssid:-VideoShare}
    
    read -p "Use password? (y/n) [y]: " use_pw
    if [[ "$use_pw" =~ ^[Nn] ]]; then
        CONFIG_USE_PASSWORD=false
        print_warning "Open network selected – anyone can connect."
        CONFIG_PASSWORD=""
    else
        CONFIG_USE_PASSWORD=true
        while true; do
            read -s -p "Enter Hotspot Password (min 8 characters): " CONFIG_PASSWORD
            echo
            read -s -p "Confirm Password: " password_confirm
            echo
            if [ "$CONFIG_PASSWORD" != "$password_confirm" ]; then
                print_error "Passwords do not match."
            elif [ ${#CONFIG_PASSWORD} -lt 8 ]; then
                print_error "Password must be at least 8 characters."
            else
                break
            fi
        done
    fi
    
    read -p "Enter full path to video folder [$USER_HOME/Videos/Shared]: " input_folder
    CONFIG_VIDEO_FOLDER=${input_folder:-$USER_HOME/Videos/Shared}
    
    mkdir -p "$CONFIG_VIDEO_FOLDER"
    chown -R $ORIGINAL_USER:$ORIGINAL_USER "$CONFIG_VIDEO_FOLDER"
    
    # Auto-detect WiFi interface
    CONFIG_WIFI_INTERFACE=$(detect_wifi_interface)
    print_status "Using wireless interface: $CONFIG_WIFI_INTERFACE"
    
    check_ap_support "$CONFIG_WIFI_INTERFACE"
}

apply_args_to_config() {
    for arg in "${ARGS[@]}"; do
        eval "$arg"
    done
    
    # Set defaults if not provided
    CONFIG_SSID=${CONFIG_SSID:-VideoShare}
    CONFIG_USE_PASSWORD=${CONFIG_USE_PASSWORD:-true}
    CONFIG_VIDEO_FOLDER=${CONFIG_VIDEO_FOLDER:-$USER_HOME/Videos/Shared}
    CONFIG_WIFI_INTERFACE=${CONFIG_WIFI_INTERFACE:-$(detect_wifi_interface)}
    
    # Validate password if using auth
    if [ "$CONFIG_USE_PASSWORD" = true ] && [ -z "$CONFIG_PASSWORD" ]; then
        print_error "Password is required when authentication is enabled."
        exit 1
    fi
    
    if [ "$CONFIG_USE_PASSWORD" = true ] && [ ${#CONFIG_PASSWORD} -lt 8 ]; then
        print_error "Password must be at least 8 characters."
        exit 1
    fi
    
    mkdir -p "$CONFIG_VIDEO_FOLDER"
    chown -R $ORIGINAL_USER:$ORIGINAL_USER "$CONFIG_VIDEO_FOLDER"
    
    check_ap_support "$CONFIG_WIFI_INTERFACE"
}
