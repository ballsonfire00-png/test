#!/bin/bash
# Package installation module

source "$(dirname "${BASH_SOURCE[0]}")/colors.sh"
source "$(dirname "${BASH_SOURCE[0]}")/utils.sh"

print_section "Installing Required Packages"

detect_package_manager() {
    if command -v pacman &> /dev/null; then
        echo "arch"
    elif command -v apt &> /dev/null; then
        echo "debian"
    elif command -v dnf &> /dev/null; then
        echo "fedora"
    elif command -v apk &> /dev/null; then
        echo "alpine"
    else
        print_error "Unsupported distribution. No supported package manager found."
        exit 1
    fi
}

install_packages_arch() {
    print_status "Updating system and installing packages (Arch Linux)..."
    pacman -Syu --noconfirm --needed networkmanager dnsmasq python base-devel git arp-scan
    
    # Install nodogsplash from AUR
    if ! command -v nodogsplash &> /dev/null; then
        print_status "Installing nodogsplash from AUR..."
        if command -v yay &> /dev/null; then
            sudo -u $ORIGINAL_USER yay -S --noconfirm nodogsplash
        elif command -v pamac &> /dev/null; then
            sudo -u $ORIGINAL_USER pamac build nodogsplash --no-confirm
        else
            print_info "Installing yay first..."
            sudo -u $ORIGINAL_USER bash -c "cd /tmp && rm -rf yay && git clone https://aur.archlinux.org/yay.git && cd yay && makepkg -si --noconfirm"
            sudo -u $ORIGINAL_USER yay -S --noconfirm nodogsplash
        fi
    fi
}

install_packages_debian() {
    print_status "Updating system and installing packages (Debian/Ubuntu)..."
    apt update
    apt install -y network-manager dnsmasq python3 python3-pip git arp-scan build-essential
    
    # Install nodogsplash
    if ! command -v nodogsplash &> /dev/null; then
        print_status "Installing nodogsplash..."
        apt install -y nodogsplash || {
            print_warning "nodogsplash not available in repos, attempting manual install..."
            # Fallback to building from source could go here
        }
    fi
}

install_packages_fedora() {
    print_status "Updating system and installing packages (Fedora)..."
    dnf install -y NetworkManager dnsmasq python3 python3-pip git arp-scan gcc make
    
    if ! command -v nodogsplash &> /dev/null; then
        print_status "Installing nodogsplash..."
        dnf install -y nodogsplash || {
            print_warning "nodogsplash not available, may need manual installation"
        }
    fi
}

install_packages_alpine() {
    print_status "Updating system and installing packages (Alpine)..."
    apk update
    apk add networkmanager dnsmasq python3 py3-pip git arp-scan build-base linux-headers
    
    if ! command -v nodogsplash &> /dev/null; then
        print_warning "nodogsplash may need manual installation on Alpine"
    fi
}

# Main execution
PM=$(detect_package_manager)

case $PM in
    arch)
        install_packages_arch
        ;;
    debian)
        install_packages_debian
        ;;
    fedora)
        install_packages_fedora
        ;;
    alpine)
        install_packages_alpine
        ;;
esac

print_status "Package installation complete"
