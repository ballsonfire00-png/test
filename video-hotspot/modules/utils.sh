#!/bin/bash
# Module: Utility Functions
# Common utilities used across the project

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BLUE='\033[0;34m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[+]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[!]${NC} $1"; }
print_error() { echo -e "${RED}[-]${NC} $1"; }
print_info() { echo -e "${BLUE}[i]${NC} $1"; }

# Check if running as root
check_root() {
    if [[ $EUID -ne 0 ]]; then
        print_error "This script must be run as root (use sudo)."
        return 1
    fi
    
    local original_user=${SUDO_USER:-$USER}
    if [ "$original_user" = "root" ]; then
        print_error "Please run with sudo from a regular user."
        return 1
    fi
    
    return 0
}

# Get original user (the one who ran sudo)
get_original_user() {
    echo "${SUDO_USER:-$USER}"
}

# Check dependencies and install if missing
check_dependencies() {
    local missing=()
    local pkg_manager=""
    local install_cmd=""
    
    # Detect package manager
    if command -v pacman &> /dev/null; then
        pkg_manager="pacman"
        install_cmd="pacman -Sy --noconfirm"
    elif command -v apt-get &> /dev/null; then
        pkg_manager="apt"
        install_cmd="apt-get update && apt-get install -y"
    elif command -v dnf &> /dev/null; then
        pkg_manager="dnf"
        install_cmd="dnf install -y"
    elif command -v apk &> /dev/null; then
        pkg_manager="apk"
        install_cmd="apk add"
    else
        print_error "No supported package manager found (pacman, apt, dnf, apk)."
        return 1
    fi
    
    # Check required commands
    for cmd in nmcli iw ip python3; do
        if ! command -v "$cmd" &> /dev/null; then
            missing+=("$cmd")
        fi
    done
    
    if [ ${#missing[@]} -ne 0 ]; then
        print_warning "Missing dependencies: ${missing[*]}"
        print_info "Attempting to install using $pkg_manager..."
        
        case "$pkg_manager" in
            apt)
                sudo apt-get update
                sudo apt-get install -y "${missing[@]}"
                ;;
            pacman)
                sudo pacman -Sy --noconfirm "${missing[@]}"
                ;;
            dnf)
                sudo dnf install -y "${missing[@]}"
                ;;
            apk)
                sudo apk add "${missing[@]}"
                ;;
        esac
        
        print_status "Dependencies installed."
    fi
    
    # Verify Python
    if ! python3 --version &> /dev/null; then
        print_error "Python 3 is required but not found."
        return 1
    fi
    
    return 0
}

# Stop conflicting services
stop_conflicting_services() {
    print_status "Stopping conflicting services..."
    systemctl stop hostapd dnsmasq nodogsplash 2>/dev/null || true
    
    # Toggle WiFi to ensure clean state
    nmcli radio wifi off
    sleep 2
    nmcli radio wifi on
    sleep 2
}

# If run directly, provide utility functions
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "$1" in
        check-deps)
            check_dependencies
            ;;
        stop-services)
            stop_conflicting_services
            ;;
        *)
            echo "Utility module - source this file or use:"
            echo "  $0 check-deps     - Check and install dependencies"
            echo "  $0 stop-services  - Stop conflicting services"
            exit 1
            ;;
    esac
fi
