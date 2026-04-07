#!/bin/bash
# =============================================================================
# Video Hotspot Setup Script - Enhanced Edition
# Features: Beautiful Web UI, Multi-distro Support, Config Management, Monitoring
# =============================================================================

set -euo pipefail

# =============================================================================
# CONFIGURATION DEFAULTS
# =============================================================================
readonly DEFAULT_SSID="VideoShare"
readonly DEFAULT_VIDEO_FOLDER="$HOME/Videos/Shared"
readonly DEFAULT_PORT=8000
readonly DEFAULT_MAX_CLIENTS=250
readonly SCRIPT_VERSION="2.0.0"

# Runtime configuration (will be set interactively or via CLI)
HOTSPOT_SSID=""
HOTSPOT_PASSWORD=""
USE_PASSWORD=true
VIDEO_FOLDER=""
WIFI_INTERFACE=""
GATEWAY_IP=""
ORIGINAL_USER=""
USER_HOME=""
CONFIG_FILE="/etc/video-hotspot/config.conf"
LOG_DIR="/var/log/video-hotspot"
LOG_FILE="$LOG_DIR/server.log"
ACTIVITY_LOG="$LOG_DIR/activity.log"

# =============================================================================
# COLOR DEFINITIONS
# =============================================================================
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly CYAN='\033[0;36m'
readonly BLUE='\033[0;34m'
readonly MAGENTA='\033[0;35m'
readonly BOLD='\033[1m'
readonly NC='\033[0m' # No Color

# =============================================================================
# UTILITY FUNCTIONS
# =============================================================================

print_status() { echo -e "${GREEN}[✓]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[!]${NC} $1"; }
print_error() { echo -e "${RED}[✗]${NC} $1" >&2; }
print_info() { echo -e "${BLUE}[ℹ]${NC} $1"; }
print_step() { echo -e "\n${BOLD}${CYAN}════════════════════════════════════════${NC}"; echo -e "${BOLD}${CYAN}$1${NC}"; echo -e "${BOLD}${CYAN}════════════════════════════════════════${NC}\n"; }

log_message() {
    local level="$1"
    local message="$2"
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "$timestamp | $level | $message" >> "$LOG_FILE" 2>/dev/null || true
}

cleanup_on_exit() {
    local exit_code=$?
    if [ $exit_code -ne 0 ]; then
        print_warning "Script exited with error code $exit_code"
        log_message "ERROR" "Script exited with code $exit_code"
    fi
}

trap cleanup_on_exit EXIT

# =============================================================================
# ROOT & USER VALIDATION
# =============================================================================

check_root() {
    if [[ $EUID -ne 0 ]]; then
        print_error "This script must be run as root (use sudo)."
        exit 1
    fi
    
    ORIGINAL_USER=${SUDO_USER:-${USER:-}}
    if [ "$ORIGINAL_USER" = "root" ] || [ -z "$ORIGINAL_USER" ]; then
        print_error "Please run with sudo from a regular user account."
        exit 1
    fi
    
    USER_HOME=$(eval echo ~$ORIGINAL_USER)
    log_message "INFO" "Script started by user: $ORIGINAL_USER"
}

# =============================================================================
# DISTRO DETECTION & PACKAGE MANAGEMENT
# =============================================================================

detect_distro() {
    if [ -f /etc/arch-release ]; then
        DISTRO="arch"
        PM_CMD="pacman"
    elif [ -f /etc/debian_version ]; then
        DISTRO="debian"
        PM_CMD="apt"
    elif [ -f /etc/fedora-release ] || [ -f /etc/redhat-release ]; then
        DISTRO="fedora"
        PM_CMD="dnf"
    elif [ -f /etc/alpine-release ]; then
        DISTRO="alpine"
        PM_CMD="apk"
    else
        DISTRO="unknown"
        PM_CMD=""
    fi
    print_info "Detected distribution: $DISTRO"
}

install_packages() {
    local packages=("$@")
    print_status "Installing required packages..."
    
    case "$DISTRO" in
        arch)
            pacman -Syu --noconfirm --needed "${packages[@]}" 2>/dev/null || {
                # Try without refresh if mirror is slow
                pacman -S --noconfirm --needed "${packages[@]}"
            }
            ;;
        debian|ubuntu)
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -qq
            apt-get install -y -qq "${packages[@]}"
            ;;
        fedora)
            dnf install -y -q "${packages[@]}"
            ;;
        alpine)
            apk add --no-cache "${packages[@]}"
            ;;
        *)
            print_warning "Unknown distribution. Please install packages manually."
            return 1
            ;;
    esac
    
    log_message "INFO" "Installed packages: ${packages[*]}"
}

install_aur_package() {
    local package="$1"
    local aur_helper=""
    
    # Check for existing AUR helpers
    if command -v yay &> /dev/null; then
        aur_helper="yay"
    elif command -v pamac &> /dev/null; then
        aur_helper="pamac"
    elif command -v paru &> /dev/null; then
        aur_helper="paru"
    fi
    
    if [ -n "$aur_helper" ]; then
        print_status "Installing $package using $aur_helper..."
        case "$aur_helper" in
            yay|paru)
                sudo -u "$ORIGINAL_USER" "$aur_helper" -S --noconfirm "$package"
                ;;
            pamac)
                sudo -u "$ORIGINAL_USER" pamac build "$package" --no-confirm
                ;;
        esac
    else
        print_warning "No AUR helper found. Installing yay first..."
        sudo -u "$ORIGINAL_USER" bash -c "
            cd /tmp && 
            rm -rf yay && 
            git clone https://aur.archlinux.org/yay.git && 
            cd yay && 
            makepkg -si --noconfirm
        "
        sudo -u "$ORIGINAL_USER" yay -S --noconfirm "$package"
    fi
    
    log_message "INFO" "Installed AUR package: $package"
}

# =============================================================================
# HARDWARE DETECTION
# =============================================================================

detect_wifi_interface() {
    print_info "Detecting wireless interface..."
    
    # Try multiple methods to detect WiFi interface
    WIFI_INTERFACE=$(iw dev 2>/dev/null | awk '$1=="Interface"{print $2}' | head -1)
    
    if [ -z "$WIFI_INTERFACE" ]; then
        # Fallback: check /sys/class/net
        for iface in /sys/class/net/*; do
            if [ -d "$iface/phy80211" ]; then
                WIFI_INTERFACE=$(basename "$iface")
                break
            fi
        done
    fi
    
    if [ -z "$WIFI_INTERFACE" ]; then
        print_error "No wireless interface found. Please ensure WiFi adapter is connected."
        exit 1
    fi
    
    # Verify interface exists and is up
    if ! ip link show "$WIFI_INTERFACE" &>/dev/null; then
        print_error "Wireless interface $WIFI_INTERFACE not found."
        exit 1
    fi
    
    print_status "Using wireless interface: ${CYAN}$WIFI_INTERFACE${NC}"
    log_message "INFO" "WiFi interface detected: $WIFI_INTERFACE"
}

check_ap_mode_support() {
    print_info "Checking AP mode support..."
    
    if ! iw list 2>/dev/null | grep -A 10 "Supported interface modes" | grep -q "\* AP"; then
        print_error "Wi-Fi adapter does not support AP (Access Point) mode."
        print_warning "Try updating your WiFi driver or use a different adapter."
        exit 1
    fi
    
    print_status "AP mode supported ✓"
}

# =============================================================================
# INTERACTIVE CONFIGURATION
# =============================================================================

show_banner() {
    echo -e "\n${GREEN}"
    echo "╔═══════════════════════════════════════════════════════════╗"
    echo "║                                                           ║"
    echo "║           🎬  Video Hotspot Setup Script  📡              ║"
    echo "║                    Version $SCRIPT_VERSION                        ║"
    echo "║                                                           ║"
    echo "║     Create a beautiful offline video streaming hotspot    ║"
    echo "║                                                           ║"
    echo "╚═══════════════════════════════════════════════════════════╝"
    echo -e "${NC}\n"
}

configure_interactive() {
    print_step "Interactive Configuration"
    
    # SSID
    read -p "Enter Hotspot SSID [$DEFAULT_SSID]: " input_ssid
    HOTSPOT_SSID=${input_ssid:-$DEFAULT_SSID}
    
    # Validate SSID length (1-32 characters)
    if [ ${#HOTSPOT_SSID} -lt 1 ] || [ ${#HOTSPOT_SSID} -gt 32 ]; then
        print_error "SSID must be between 1 and 32 characters."
        exit 1
    fi
    
    # Password option
    read -p "Use password protection? (y/n) [y]: " use_pw
    if [[ "$use_pw" =~ ^[Nn]$ ]]; then
        USE_PASSWORD=false
        print_warning "Open network selected – anyone within range can connect."
    else
        USE_PASSWORD=true
        while true; do
            echo ""
            read -s -p "Enter Hotspot Password (min 8 characters): " HOTSPOT_PASSWORD
            echo ""
            read -s -p "Confirm Password: " password_confirm
            echo ""
            
            if [ "$HOTSPOT_PASSWORD" != "$password_confirm" ]; then
                print_error "Passwords do not match. Please try again."
            elif [ ${#HOTSPOT_PASSWORD} -lt 8 ]; then
                print_error "Password must be at least 8 characters for WPA2 security."
            elif [[ ! "$HOTSPOT_PASSWORD" =~ [[:alnum:]] ]]; then
                print_warning "Consider using a mix of letters and numbers for better security."
                break
            else
                break
            fi
        done
    fi
    
    # Video folder
    echo ""
    read -p "Enter full path to video folder [$USER_HOME/Videos/Shared]: " input_folder
    VIDEO_FOLDER=${input_folder:-$USER_HOME/Videos/Shared}
    
    # Expand tilde if present
    VIDEO_FOLDER="${VIDEO_FOLDER/#\~/$USER_HOME}"
    
    mkdir -p "$VIDEO_FOLDER"
    chown -R "$ORIGINAL_USER":"$ORIGINAL_USER" "$VIDEO_FOLDER"
    chmod 755 "$VIDEO_FOLDER"
    
    print_status "Video folder created: $VIDEO_FOLDER"
}

# =============================================================================
# HOTSPOT CREATION
# =============================================================================

stop_conflicting_services() {
    print_info "Stopping potentially conflicting services..."
    
    systemctl stop hostapd dnsmasq 2>/dev/null || true
    systemctl stop nodogsplash 2>/dev/null || true
    
    # Reset WiFi radio
    if command -v nmcli &> /dev/null; then
        nmcli radio wifi off 2>/dev/null && sleep 2 && nmcli radio wifi on 2>/dev/null && sleep 2 || true
    fi
    
    log_message "INFO" "Stopped conflicting services"
}

create_hotspot() {
    print_step "Creating WiFi Hotspot"
    
    print_status "Creating hotspot '${CYAN}$HOTSPOT_SSID${NC}'..."
    
    # Delete existing connection with same name
    nmcli connection delete "$HOTSPOT_SSID" 2>/dev/null || true
    sleep 1
    
    if [ "$USE_PASSWORD" = true ]; then
        # Create WPA2 protected hotspot
        nmcli dev wifi hotspot \
            ifname "$WIFI_INTERFACE" \
            ssid "$HOTSPOT_SSID" \
            password "$HOTSPOT_PASSWORD" \
            ipv4.method shared \
            band bg \
            channel 0 2>/dev/null || {
            # Fallback for older NetworkManager versions
            nmcli connection add type wifi ifname "$WIFI_INTERFACE" mode ap \
                con-name "$HOTSPOT_SSID" ssid "$HOTSPOT_SSID" \
                802-11-wireless-security.key-mgmt wpa-psk \
                802-11-wireless-security.psk "$HOTSPOT_PASSWORD" \
                ipv4.method shared
            nmcli connection up "$HOTSPOT_SSID"
        }
    else
        # Create open hotspot
        nmcli connection add type wifi ifname "$WIFI_INTERFACE" mode ap \
            con-name "$HOTSPOT_SSID" ssid "$HOTSPOT_SSID"
        nmcli connection modify "$HOTSPOT_SSID" \
            802-11-wireless.mode ap \
            802-11-wireless-security.key-mgmt none \
            ipv4.method shared
        nmcli connection up "$HOTSPOT_SSID"
    fi
    
    sleep 3
    
    # Get gateway IP
    GATEWAY_IP=$(ip -4 addr show "$WIFI_INTERFACE" 2>/dev/null | \
                 grep -oP '(?<=inet\s)\d+(\.\d+){3}' | \
                 grep -v '127.0.0.1' | head -1)
    
    if [ -z "$GATEWAY_IP" ]; then
        GATEWAY_IP="10.42.0.1"
        print_warning "Could not auto-detect gateway IP, using default: $GATEWAY_IP"
    fi
    
    print_status "Hotspot active! Gateway IP: ${CYAN}$GATEWAY_IP${NC}"
    log_message "INFO" "Hotspot created: SSID=$HOTSPOT_SSID, Gateway=$GATEWAY_IP"
}

# =============================================================================
# NODOGSPLASH CAPTIVE PORTAL
# =============================================================================

configure_nodogsplash() {
    print_step "Configuring Captive Portal (nodogsplash)"
    
    local config_file="/etc/nodogsplash/nodogsplash.conf"
    
    # Backup existing config
    if [ -f "$config_file" ]; then
        cp "$config_file" "${config_file}.bak.$(date +%Y%m%d%H%M%S)"
        print_info "Backed up existing nodogsplash configuration"
    fi
    
    # Create config directory if needed
    mkdir -p /etc/nodogsplash
    
    cat > "$config_file" << EOF
# Nodogsplash Configuration - Auto-generated by Video Hotspot Setup
# Generated: $(date)

GatewayInterface $WIFI_INTERFACE
GatewayAddress $GATEWAY_IP

# Client limits
MaxClients $DEFAULT_MAX_CLIENTS
ClientIdleTimeout 120
AuthIdleTimeout 480
ClientForceTimeout 360

# Redirect to video gallery
RedirectURL http://$GATEWAY_IP:$DEFAULT_PORT/

# Firewall rules for authenticated users
FirewallRuleSet authenticated-users {
    FirewallRule allow tcp port 80
    FirewallRule allow tcp port 443
    FirewallRule allow tcp port $DEFAULT_PORT
    FirewallRule allow udp port 53
    FirewallRule allow udp port 67
    FirewallRule allow icmp
}

# Firewall rules for pre-authenticated users (before login)
FirewallRuleSet preauthenticated-users {
    FirewallRule allow tcp port $DEFAULT_PORT
    FirewallRule allow udp port 53
    FirewallRule allow tcp port 80
    FirewallRule allow tcp port 443
}

# Default policy
EmptyRuleSetPolicy passthrough

# Trusted MAC addresses (comma-separated or in file)
TrustedMACList /etc/nodogsplash/trusted_mac.lst

# Logging
DebugLevel 1
LogSyslogFacility daemon

# Refresh intervals
CheckInterval 300
EOF

    # Create trusted MAC list
    touch /etc/nodogsplash/trusted_mac.lst
    chmod 644 /etc/nodogsplash/trusted_mac.lst
    
    # Enable and start service
    systemctl enable nodogsplash 2>/dev/null || true
    systemctl daemon-reload
    systemctl restart nodogsplash 2>/dev/null || {
        print_warning "nodogsplash service could not be started. It may need to be installed first."
    }
    
    print_status "Captive portal configured"
    log_message "INFO" "Nodogsplash configured"
}

# =============================================================================
# VIDEO GALLERY SERVER
# =============================================================================

create_video_server() {
    print_step "Setting Up Video Gallery Server"
    
    # Create log directory
    mkdir -p "$LOG_DIR"
    touch "$LOG_FILE" "$ACTIVITY_LOG"
    chmod 644 "$LOG_FILE" "$ACTIVITY_LOG"
    
    # Create the Python server script
    cat > /usr/local/bin/video-gallery-server.py << 'PYTHON_EOF'
#!/usr/bin/env python3
"""
Video Gallery Server - Beautiful web interface for offline video streaming
"""

import http.server
import socketserver
import os
import sys
import urllib.parse
import json
from datetime import datetime
from pathlib import Path
from typing import List, Dict, Any

# Configuration
PORT = 8000
VIDEO_DIR = sys.argv[1] if len(sys.argv) > 1 else "."
LOG_FILE = "/var/log/video-hotspot/activity.log"
ERROR_LOG = "/var/log/video-hotspot/server.log"

# Supported video extensions
VIDEO_EXTENSIONS = {'.mp4', '.webm', '.mkv', '.avi', '.mov', '.m4v', '.ogv', '.flv', '.wmv'}

def log_activity(message: str):
    """Log activity to file and console"""
    timestamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    try:
        with open(LOG_FILE, "a") as f:
            f.write(f"{timestamp} | {message}\n")
        print(f"[{timestamp}] {message}")
    except Exception as e:
        print(f"Logging error: {e}", file=sys.stderr)

def get_file_size_str(size_bytes: int) -> str:
    """Convert bytes to human-readable format"""
    for unit in ['B', 'KB', 'MB', 'GB', 'TB']:
        if size_bytes < 1024.0:
            return f"{size_bytes:.1f} {unit}"
        size_bytes /= 1024.0
    return f"{size_bytes:.1f} PB"

def get_file_mtime_str(path: Path) -> str:
    """Get file modification time as readable string"""
    try:
        mtime = path.stat().st_mtime
        dt = datetime.fromtimestamp(mtime)
        return dt.strftime("%Y-%m-%d")
    except:
        return "Unknown"

def scan_video_files(video_dir: Path) -> List[Dict[str, Any]]:
    """Scan directory recursively for video files"""
    video_files = []
    
    # Scan root and subdirectories (up to 3 levels deep)
    for depth in range(4):
        pattern = f"{'*/' * depth}*"
        for ext in VIDEO_EXTENSIONS:
            # Lowercase extensions
            for f in video_dir.glob(f"{pattern}{ext}"):
                if f.is_file():
                    try:
                        rel_path = f.relative_to(video_dir)
                        video_files.append({
                            'path': str(rel_path),
                            'name': f.name,
                            'size': f.stat().st_size,
                            'size_str': get_file_size_str(f.stat().st_size),
                            'mtime': f.stat().st_mtime,
                            'date_str': get_file_mtime_str(f),
                            'subdir': str(rel_path.parent) if rel_path.parent != Path('.') else ''
                        })
                    except Exception as e:
                        log_activity(f"Error processing file {f}: {e}")
            
            # Uppercase extensions
            for f in video_dir.glob(f"{pattern}{ext.upper()}"):
                if f.is_file():
                    try:
                        rel_path = f.relative_to(video_dir)
                        # Avoid duplicates
                        if not any(v['path'] == str(rel_path) for v in video_files):
                            video_files.append({
                                'path': str(rel_path),
                                'name': f.name,
                                'size': f.stat().st_size,
                                'size_str': get_file_size_str(f.stat().st_size),
                                'mtime': f.stat().st_mtime,
                                'date_str': get_file_mtime_str(f),
                                'subdir': str(rel_path.parent) if rel_path.parent != Path('.') else ''
                            })
                    except Exception as e:
                        log_activity(f"Error processing file {f}: {e}")
    
    # Remove duplicates and sort by name (case-insensitive)
    seen = set()
    unique_files = []
    for vf in sorted(video_files, key=lambda x: x['name'].lower()):
        if vf['path'] not in seen:
            seen.add(vf['path'])
            unique_files.append(vf)
    
    return unique_files

# HTML Template with modern styling and features
HTML_TEMPLATE = '''<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=yes">
    <meta name="theme-color" content="#0f0f1a">
    <title>🎬 Video Gallery</title>
    <style>
        :root {
            --bg-primary: #0f0f1a;
            --bg-secondary: #1a1a2e;
            --bg-card: #1e1e3f;
            --text-primary: #ffffff;
            --text-secondary: #a1a1aa;
            --accent: #a855f7;
            --accent-hover: #9333ea;
            --border: #2a2a3c;
            --success: #10b981;
        }
        
        * { margin: 0; padding: 0; box-sizing: border-box; }
        
        body {
            font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
            background: var(--bg-primary);
            color: var(--text-primary);
            padding: 20px;
            min-height: 100vh;
            line-height: 1.6;
        }
        
        .container { max-width: 1600px; margin: 0 auto; }
        
        /* Header */
        .header {
            display: flex;
            align-items: center;
            justify-content: space-between;
            flex-wrap: wrap;
            margin-bottom: 30px;
            padding-bottom: 20px;
            border-bottom: 1px solid var(--border);
            gap: 15px;
        }
        
        h1 {
            font-size: clamp(1.8rem, 4vw, 2.5rem);
            font-weight: 700;
            background: linear-gradient(135deg, #a855f7, #ec4899, #f59e0b);
            -webkit-background-clip: text;
            -webkit-text-fill-color: transparent;
            background-clip: text;
        }
        
        .stats {
            color: var(--text-secondary);
            font-size: 0.95rem;
            display: flex;
            gap: 20px;
            flex-wrap: wrap;
        }
        
        .stat-item {
            background: var(--bg-secondary);
            padding: 8px 16px;
            border-radius: 20px;
            font-size: 0.85rem;
        }
        
        /* Search and Filter */
        .controls {
            display: flex;
            gap: 15px;
            margin-bottom: 25px;
            flex-wrap: wrap;
        }
        
        .search-box {
            flex: 1;
            min-width: 250px;
            position: relative;
        }
        
        .search-box input {
            width: 100%;
            padding: 12px 20px 12px 45px;
            background: var(--bg-secondary);
            border: 1px solid var(--border);
            border-radius: 12px;
            color: var(--text-primary);
            font-size: 1rem;
            transition: all 0.3s;
        }
        
        .search-box input:focus {
            outline: none;
            border-color: var(--accent);
            box-shadow: 0 0 0 3px rgba(168, 85, 247, 0.2);
        }
        
        .search-box::before {
            content: "🔍";
            position: absolute;
            left: 15px;
            top: 50%;
            transform: translateY(-50%);
            font-size: 1.1rem;
        }
        
        .filter-select {
            padding: 12px 20px;
            background: var(--bg-secondary);
            border: 1px solid var(--border);
            border-radius: 12px;
            color: var(--text-primary);
            font-size: 0.95rem;
            cursor: pointer;
            min-width: 150px;
        }
        
        .filter-select:focus {
            outline: none;
            border-color: var(--accent);
        }
        
        /* Video Grid */
        .video-grid {
            display: grid;
            grid-template-columns: repeat(auto-fill, minmax(280px, 1fr));
            gap: 24px;
        }
        
        @media (max-width: 600px) {
            .video-grid { grid-template-columns: 1fr; }
        }
        
        /* Video Card */
        .video-card {
            background: var(--bg-card);
            border-radius: 16px;
            overflow: hidden;
            transition: all 0.3s cubic-bezier(0.4, 0, 0.2, 1);
            box-shadow: 0 4px 6px rgba(0, 0, 0, 0.3);
            border: 1px solid var(--border);
            cursor: pointer;
            position: relative;
        }
        
        .video-card:hover {
            transform: translateY(-6px) scale(1.02);
            box-shadow: 0 20px 40px rgba(0, 0, 0, 0.5);
            border-color: var(--accent);
        }
        
        .video-thumb {
            position: relative;
            padding-top: 56.25%;
            background: linear-gradient(135deg, #1a1a2e 0%, #0f0f1a 100%);
            overflow: hidden;
        }
        
        .video-thumb video {
            position: absolute;
            top: 0;
            left: 0;
            width: 100%;
            height: 100%;
            object-fit: cover;
            pointer-events: none;
        }
        
        .play-overlay {
            position: absolute;
            top: 50%;
            left: 50%;
            transform: translate(-50%, -50%) scale(0.9);
            width: 70px;
            height: 70px;
            background: linear-gradient(135deg, var(--accent), var(--accent-hover));
            border-radius: 50%;
            display: flex;
            align-items: center;
            justify-content: center;
            transition: all 0.3s;
            box-shadow: 0 4px 15px rgba(168, 85, 247, 0.4);
        }
        
        .video-card:hover .play-overlay {
            transform: translate(-50%, -50%) scale(1.1);
            box-shadow: 0 8px 25px rgba(168, 85, 247, 0.6);
        }
        
        .play-overlay::after {
            content: "▶";
            color: white;
            font-size: 32px;
            margin-left: 4px;
            text-shadow: 0 2px 4px rgba(0,0,0,0.3);
        }
        
        .video-info {
            padding: 16px;
        }
        
        .video-title {
            font-weight: 600;
            font-size: 1.05rem;
            margin-bottom: 8px;
            white-space: nowrap;
            overflow: hidden;
            text-overflow: ellipsis;
            color: var(--text-primary);
        }
        
        .video-meta {
            display: flex;
            justify-content: space-between;
            align-items: center;
            color: var(--text-secondary);
            font-size: 0.8rem;
            flex-wrap: wrap;
            gap: 8px;
        }
        
        .video-subdir {
            background: var(--bg-secondary);
            padding: 2px 8px;
            border-radius: 4px;
            font-size: 0.75rem;
            max-width: 120px;
            overflow: hidden;
            text-overflow: ellipsis;
            white-space: nowrap;
        }
        
        /* Empty State */
        .empty-state {
            text-align: center;
            padding: 80px 20px;
            color: var(--text-secondary);
        }
        
        .empty-state-icon {
            font-size: 5rem;
            margin-bottom: 20px;
            opacity: 0.5;
        }
        
        .empty-state h2 {
            font-size: 1.8rem;
            margin-bottom: 10px;
            color: var(--text-primary);
        }
        
        /* Modal Player */
        .player-modal {
            display: none;
            position: fixed;
            top: 0;
            left: 0;
            width: 100%;
            height: 100%;
            background: rgba(0, 0, 0, 0.95);
            z-index: 1000;
            align-items: center;
            justify-content: center;
            backdrop-filter: blur(10px);
        }
        
        .player-modal.active {
            display: flex;
            animation: fadeIn 0.3s ease;
        }
        
        @keyframes fadeIn {
            from { opacity: 0; }
            to { opacity: 1; }
        }
        
        .player-container {
            width: 90%;
            max-width: 1400px;
            position: relative;
        }
        
        .close-btn {
            position: absolute;
            top: -50px;
            right: 0;
            background: rgba(255,255,255,0.1);
            border: none;
            color: white;
            font-size: 32px;
            cursor: pointer;
            padding: 10px 15px;
            border-radius: 8px;
            transition: all 0.3s;
            z-index: 1001;
        }
        
        .close-btn:hover {
            background: var(--accent);
            transform: rotate(90deg);
        }
        
        #main-video {
            width: 100%;
            max-height: 80vh;
            background: #000;
            border-radius: 12px;
            box-shadow: 0 0 60px rgba(168, 85, 247, 0.3);
        }
        
        .video-title-modal {
            color: white;
            margin-top: 20px;
            font-size: 1.4rem;
            text-align: center;
            font-weight: 600;
        }
        
        /* Footer */
        .footer {
            margin-top: 50px;
            text-align: center;
            color: var(--text-secondary);
            font-size: 0.85rem;
            padding: 20px;
            border-top: 1px solid var(--border);
        }
        
        /* Loading Animation */
        .loading {
            display: inline-block;
            width: 20px;
            height: 20px;
            border: 3px solid var(--border);
            border-radius: 50%;
            border-top-color: var(--accent);
            animation: spin 1s linear infinite;
        }
        
        @keyframes spin {
            to { transform: rotate(360deg); }
        }
        
        /* Scrollbar */
        ::-webkit-scrollbar {
            width: 10px;
        }
        
        ::-webkit-scrollbar-track {
            background: var(--bg-primary);
        }
        
        ::-webkit-scrollbar-thumb {
            background: var(--border);
            border-radius: 5px;
        }
        
        ::-webkit-scrollbar-thumb:hover {
            background: var(--accent);
        }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <h1>🎥 Video Library</h1>
            <div class="stats">
                <span class="stat-item">📹 <span id="video-count">0</span> videos</span>
                <span class="stat-item">📁 <span id="folder-count">0</span> folders</span>
                <span class="stat-item">💾 <span id="total-size">0 GB</span> total</span>
            </div>
        </div>
        
        <div class="controls">
            <div class="search-box">
                <input type="text" id="search-input" placeholder="Search videos..." autocomplete="off">
            </div>
            <select class="filter-select" id="sort-select">
                <option value="name_asc">Name (A-Z)</option>
                <option value="name_desc">Name (Z-A)</option>
                <option value="date_desc">Newest First</option>
                <option value="date_asc">Oldest First</option>
                <option value="size_desc">Largest First</option>
                <option value="size_asc">Smallest First</option>
            </select>
        </div>
        
        <div class="video-grid" id="video-grid">
            <!-- Video cards will be inserted here -->
        </div>
        
        <div class="footer">
            ✨ Connect to <strong>{ssid}</strong> Wi‑Fi and start watching<br>
            <small>Videos are served locally • No internet required</small>
        </div>
    </div>

    <!-- Video Player Modal -->
    <div class="player-modal" id="player-modal">
        <div class="player-container">
            <button class="close-btn" id="close-player">✕</button>
            <video id="main-video" controls autoplay playsinline preload="metadata"></video>
            <div class="video-title-modal" id="modal-title"></div>
        </div>
    </div>

    <script>
        // Video data from server
        const videos = {videos_json};
        let filteredVideos = [...videos];
        
        // Initialize
        document.addEventListener('DOMContentLoaded', () => {
            renderVideos(filteredVideos);
            updateStats();
            setupEventListeners();
        });
        
        function updateStats() {
            document.getElementById('video-count').textContent = videos.length;
            
            const folders = new Set(videos.map(v => v.subdir).filter(s => s));
            document.getElementById('folder-count').textContent = folders.size;
            
            const totalSize = videos.reduce((sum, v) => sum + v.size, 0);
            const sizeGB = (totalSize / (1024 * 1024 * 1024)).toFixed(2);
            document.getElementById('total-size').textContent = `${sizeGB} GB`;
        }
        
        function renderVideos(videoList) {
            const grid = document.getElementById('video-grid');
            
            if (videoList.length === 0) {
                grid.innerHTML = `
                    <div class="empty-state" style="grid-column: 1 / -1;">
                        <div class="empty-state-icon">🎬</div>
                        <h2>No videos found</h2>
                        <p>Add video files to the shared folder to see them here.</p>
                    </div>
                `;
                return;
            }
            
            grid.innerHTML = videoList.map(video => `
                <div class="video-card" onclick="playVideo('${encodeURIComponent(video.path)}', '${video.name.replace(/'/g, "\\'")}')">
                    <div class="video-thumb">
                        <video src="${encodeURIComponent(video.path)}" preload="metadata" muted></video>
                        <div class="play-overlay"></div>
                    </div>
                    <div class="video-info">
                        <div class="video-title" title="${video.name}">${video.name}</div>
                        <div class="video-meta">
                            <span>${video.size_str}</span>
                            ${video.subdir ? `<span class="video-subdir">📁 ${video.subdir}</span>` : ''}
                            <span>${video.date_str}</span>
                            <span>▶ Play</span>
                        </div>
                    </div>
                </div>
            `).join('');
        }
        
        function playVideo(encodedPath, title) {
            const modal = document.getElementById('player-modal');
            const video = document.getElementById('main-video');
            const modalTitle = document.getElementById('modal-title');
            
            const path = decodeURIComponent(encodedPath);
            video.src = path;
            modalTitle.textContent = title;
            modal.classList.add('active');
            
            // Log playback
            fetch('/api/log', {
                method: 'POST',
                headers: {'Content-Type': 'application/json'},
                body: JSON.stringify({action: 'play', video: path})
            }).catch(() => {});
            
            video.play().catch(e => console.log('Autoplay prevented:', e));
        }
        
        function closePlayer() {
            const modal = document.getElementById('player-modal');
            const video = document.getElementById('main-video');
            modal.classList.remove('active');
            video.pause();
            video.src = '';
        }
        
        function setupEventListeners() {
            // Close player
            document.getElementById('close-player').addEventListener('click', closePlayer);
            
            // ESC key
            document.addEventListener('keydown', e => {
                if (e.key === 'Escape') closePlayer();
            });
            
            // Click outside
            document.getElementById('player-modal').addEventListener('click', e => {
                if (e.target.id === 'player-modal') closePlayer();
            });
            
            // Search
            document.getElementById('search-input').addEventListener('input', e => {
                const query = e.target.value.toLowerCase().trim();
                filterVideos(query);
            });
            
            // Sort
            document.getElementById('sort-select').addEventListener('change', e => {
                sortVideos(e.target.value);
            });
        }
        
        function filterVideos(query) {
            if (!query) {
                filteredVideos = [...videos];
            } else {
                filteredVideos = videos.filter(v => 
                    v.name.toLowerCase().includes(query) ||
                    v.subdir.toLowerCase().includes(query)
                );
            }
            renderVideos(filteredVideos);
        }
        
        function sortVideos(criteria) {
            filteredVideos.sort((a, b) => {
                switch(criteria) {
                    case 'name_asc': return a.name.localeCompare(b.name);
                    case 'name_desc': return b.name.localeCompare(a.name);
                    case 'date_desc': return b.mtime - a.mtime;
                    case 'date_asc': return a.mtime - b.mtime;
                    case 'size_desc': return b.size - a.size;
                    case 'size_asc': return a.size - b.size;
                    default: return 0;
                }
            });
            renderVideos(filteredVideos);
        }
    </script>
</body>
</html>
'''

class GalleryHandler(http.server.SimpleHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=VIDEO_DIR, **kwargs)
    
    def log_message(self, format, *args):
        client_ip = self.client_address[0]
        request_line = format % args
        log_activity(f"{client_ip} | {request_line}")
    
    def do_GET(self):
        parsed_path = urllib.parse.urlparse(self.path)
        path = parsed_path.path
        
        # Serve gallery page for root
        if path == '/' or path == '':
            self.serve_gallery()
            return
        
        # API endpoint for logging
        if path == '/api/log':
            self.send_response(200)
            self.send_header('Content-type', 'application/json')
            self.end_headers()
            self.wfile.write(b'{"status": "ok"}')
            return
        
        # Serve static files (videos, etc.)
        super().do_GET()
    
    def do_POST(self):
        parsed_path = urllib.parse.urlparse(self.path)
        
        if parsed_path.path == '/api/log':
            content_length = int(self.headers.get('Content-Length', 0))
            post_data = self.rfile.read(content_length)
            
            try:
                data = json.loads(post_data.decode())
                log_activity(f"API | {self.client_address[0]} | {json.dumps(data)}")
            except:
                pass
            
            self.send_response(200)
            self.send_header('Content-type', 'application/json')
            self.send_header('Content-Length', '15')
            self.end_headers()
            self.wfile.write(b'{"status": "ok"}')
            return
        
        self.send_error(404)
    
    def serve_gallery(self):
        video_dir_path = Path(VIDEO_DIR)
        video_files = scan_video_files(video_dir_path)
        
        # Calculate stats
        total_size = sum(v['size'] for v in video_files)
        folders = set(v['subdir'] for v in video_files if v['subdir'])
        
        html = HTML_TEMPLATE.format(
            ssid=os.environ.get('HOTSPOT_SSID', 'VideoShare'),
            videos_json=json.dumps(video_files)
        )
        
        self.send_response(200)
        self.send_header('Content-type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(html.encode())))
        self.send_header('Cache-Control', 'no-cache, no-store, must-revalidate')
        self.end_headers()
        self.wfile.write(html.encode())

class ReusableTCPServer(socketserver.TCPServer):
    allow_reuse_address = True

if __name__ == '__main__':
    os.chdir(VIDEO_DIR)
    
    print(f"\n{'='*60}")
    print(f"🎬 Video Gallery Server Starting...")
    print(f"{'='*60}")
    print(f"📁 Serving from: {VIDEO_DIR}")
    print(f"🌐 Port: {PORT}")
    print(f"📝 Activity log: {LOG_FILE}")
    print(f"{'='*60}\n")
    
    log_activity("Server started")
    
    try:
        with ReusableTCPServer(("0.0.0.0", PORT), GalleryHandler) as httpd:
            httpd.serve_forever()
    except KeyboardInterrupt:
        print("\n\n⚠️  Server stopped by user")
        log_activity("Server stopped")
    except Exception as e:
        print(f"\n❌ Server error: {e}", file=sys.stderr)
        log_activity(f"Server error: {e}")
        sys.exit(1)
PYTHON_EOF

    chmod +x /usr/local/bin/video-gallery-server.py
    print_status "Video gallery server script created"
    
    # Create systemd service
    cat > /etc/systemd/system/video-hotspot-server.service << EOF
[Unit]
Description=Video Hotspot Gallery Server
After=network.target nodogsplash.service
Wants=nodogsplash.service

[Service]
Type=simple
User=$ORIGINAL_USER
Group=$ORIGINAL_USER
WorkingDirectory=$VIDEO_FOLDER
Environment="HOTSPOT_SSID=$HOTSPOT_SSID"
Environment="VIDEO_FOLDER=$VIDEO_FOLDER"
ExecStart=/usr/local/bin/video-gallery-server.py "$VIDEO_FOLDER"
Restart=always
RestartSec=5
StandardOutput=journal
StandardError=journal

# Security hardening
NoNewPrivileges=true
ProtectSystem=strict
ReadWritePaths=$VIDEO_FOLDER $LOG_DIR

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable video-hotspot-server.service
    systemctl restart video-hotspot-server.service
    
    print_status "Video gallery server running on port $DEFAULT_PORT"
    log_message "INFO" "Video gallery server started on port $DEFAULT_PORT"
}

# =============================================================================
# FIREWALL CONFIGURATION
# =============================================================================

configure_firewall() {
    print_step "Configuring Firewall Rules"
    
    local firewall_configured=false
    
    # firewalld (Fedora/RHEL/CentOS)
    if systemctl is-active --quiet firewalld 2>/dev/null; then
        print_info "Configuring firewalld..."
        firewall-cmd --zone=public --add-port=$DEFAULT_PORT/tcp --permanent 2>/dev/null || true
        firewall-cmd --zone=public --add-service=http --permanent 2>/dev/null || true
        firewall-cmd --zone=public --add-service=https --permanent 2>/dev/null || true
        firewall-cmd --zone=public --add-service=dns --permanent 2>/dev/null || true
        firewall-cmd --reload 2>/dev/null || true
        firewall_configured=true
        print_status "firewalld configured"
    fi
    
    # ufw (Ubuntu/Debian)
    if command -v ufw &> /dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
        print_info "Configuring ufw..."
        ufw allow $DEFAULT_PORT/tcp comment "Video Gallery" 2>/dev/null || true
        ufw allow 80/tcp comment "HTTP" 2>/dev/null || true
        ufw allow 443/tcp comment "HTTPS" 2>/dev/null || true
        ufw allow 53/udp comment "DNS" 2>/dev/null || true
        firewall_configured=true
        print_status "ufw configured"
    fi
    
    # iptables (fallback)
    if ! $firewall_configured && command -v iptables &> /dev/null; then
        print_info "Adding iptables rules..."
        iptables -A INPUT -p tcp --dport $DEFAULT_PORT -j ACCEPT 2>/dev/null || true
        iptables -A INPUT -p tcp --dport 80 -j ACCEPT 2>/dev/null || true
        iptables -A INPUT -p tcp --dport 443 -j ACCEPT 2>/dev/null || true
        iptables -A INPUT -p udp --dport 53 -j ACCEPT 2>/dev/null || true
        print_status "iptables rules added"
    fi
    
    log_message "INFO" "Firewall configured"
}

# =============================================================================
# MONITORING SCRIPT
# =============================================================================

create_monitor_script() {
    print_step "Creating Monitoring Tools"
    
    cat > /usr/local/bin/hotspot-monitor << 'MONITOR_EOF'
#!/bin/bash
# Video Hotspot Monitor - Shows connected clients and activity

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

# Files
LOG_FILE="/var/log/video-hotspot/activity.log"
LEASE_FILE="/var/lib/misc/dnsmasq.leases"
SERVER_SERVICE="video-hotspot-server"
HOTSPOT_SERVICE="nodogsplash"

echo -e "${BOLD}${GREEN}"
echo "╔═══════════════════════════════════════════════════════════╗"
echo "║          📊 Video Hotspot Monitor Dashboard               ║"
echo "╚═══════════════════════════════════════════════════════════╝"
echo -e "${NC}\n"

# Service Status
echo -e "${BOLD}Service Status:${NC}"
echo "─────────────────────────────────────────────────────────────"

for service in $SERVER_SERVICE $HOTSPOT_SERVICE; do
    if systemctl is-active --quiet "$service" 2>/dev/null; then
        echo -e "  ${GREEN}●${NC} $service - ${GREEN}Running${NC}"
    else
        echo -e "  ${RED}●${NC} $service - ${RED}Not Running${NC}"
    fi
done

echo ""

# Connected Devices
echo -e "${BOLD}Connected Devices:${NC}"
echo "─────────────────────────────────────────────────────────────"

declare -A LEASES
if [ -f "$LEASE_FILE" ] && [ -s "$LEASE_FILE" ]; then
    while IFS=' ' read -r timestamp mac ip hostname clientid; do
        [ -n "$ip" ] && LEASES["$ip"]="$mac|$hostname"
    done < "$LEASE_FILE"
fi

if [ ${#LEASES[@]} -eq 0 ]; then
    echo -e "  ${YELLOW}No active DHCP leases found.${NC}"
else
    for ip in "${!LEASES[@]}"; do
        IFS='|' read -r mac hostname <<< "${LEASES[$ip]}"
        echo -e "  ${CYAN}● $ip${NC}"
        echo -e "    MAC: $mac"
        [ "$hostname" != "*" ] && echo -e "    Hostname: $hostname"
        
        # Check recent activity
        if [ -f "$LOG_FILE" ]; then
            last_req=$(grep " | $ip | " "$LOG_FILE" 2>/dev/null | tail -1)
            if [ -n "$last_req" ]; then
                timestamp=$(echo "$last_req" | cut -d'|' -f1)
                request=$(echo "$last_req" | cut -d'|' -f3-)
                file=$(echo "$request" | grep -oP 'GET /\K[^ ]+' | head -1)
                if [ -n "$file" ]; then
                    file=$(echo "$file" | python3 -c "import sys, urllib.parse; print(urllib.parse.unquote(sys.stdin.read().strip()))" 2>/dev/null || echo "$file")
                    echo -e "    ${YELLOW}▶ Last activity:${NC} $file"
                    echo -e "    ${CYAN}⏰${NC} $timestamp"
                fi
            fi
        fi
        echo ""
    done
fi

# Recent Activity
echo -e "${BOLD}Recent Activity (Last 15 requests):${NC}"
echo "─────────────────────────────────────────────────────────────"

if [ -f "$LOG_FILE" ] && [ -s "$LOG_FILE" ]; then
    tail -15 "$LOG_FILE" | while IFS= read -r line; do
        echo -e "  ${CYAN}│${NC} $line"
    done
else
    echo -e "  ${YELLOW}No activity logged yet.${NC}"
fi

echo ""
echo -e "${BOLD}Quick Commands:${NC}"
echo "─────────────────────────────────────────────────────────────"
echo "  ${CYAN}sudo systemctl status $SERVER_SERVICE${NC}  - Server status"
echo "  ${CYAN}sudo journalctl -u $SERVER_SERVICE -f${NC}  - Live server logs"
echo "  ${CYAN}sudo hotspot-restart${NC}                   - Restart all services"
echo ""
MONITOR_EOF

    chmod +x /usr/local/bin/hotspot-monitor
    print_status "Monitor script created: /usr/local/bin/hotspot-monitor"
    
    # Create restart helper
    cat > /usr/local/bin/hotspot-restart << 'RESTART_EOF'
#!/bin/bash
# Restart all hotspot services

set -e

echo "Restarting Video Hotspot services..."

systemctl restart nodogsplash 2>/dev/null || true
systemctl restart video-hotspot-server

echo "✓ All services restarted successfully!"
systemctl status video-hotspot-server --no-pager
RESTART_EOF

    chmod +x /usr/local/bin/hotspot-restart
    print_status "Restart helper created: /usr/local/bin/hotspot-restart"
    
    # Create uninstall script
    cat > /usr/local/bin/hotspot-uninstall << 'UNINSTALL_EOF'
#!/bin/bash
# Uninstall Video Hotspot and clean up

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo -e "${YELLOW}Warning: This will remove the Video Hotspot setup.${NC}"
read -p "Are you sure? (y/N): " confirm

if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
    echo "Cancelled."
    exit 0
fi

echo "Stopping services..."
systemctl stop video-hotspot-server 2>/dev/null || true
systemctl disable video-hotspot-server 2>/dev/null || true
systemctl stop nodogsplash 2>/dev/null || true
systemctl disable nodogsplash 2>/dev/null || true

echo "Removing files..."
rm -f /usr/local/bin/video-gallery-server.py
rm -f /usr/local/bin/hotspot-monitor
rm -f /usr/local/bin/hotspot-restart
rm -f /usr/local/bin/hotspot-uninstall
rm -f /etc/systemd/system/video-hotspot-server.service
rm -f /etc/nodogsplash/nodogsplash.conf
rm -rf /var/log/video-hotspot
rm -rf /etc/video-hotspot

systemctl daemon-reload

echo ""
echo -e "${GREEN}✓ Video Hotspot uninstalled successfully!${NC}"
echo ""
echo "Note: WiFi hotspot connection may still exist in NetworkManager."
echo "To remove it manually:"
echo "  nmcli connection delete VideoShare"
echo "(Replace 'VideoShare' with your SSID if different)"
UNINSTALL_EOF

    chmod +x /usr/local/bin/hotspot-uninstall
    print_status "Uninstall script created: /usr/local/bin/hotspot-uninstall"
    
    log_message "INFO" "Monitoring tools created"
}

# =============================================================================
# SAVE CONFIGURATION
# =============================================================================

save_configuration() {
    print_step "Saving Configuration"
    
    mkdir -p "$(dirname "$CONFIG_FILE")"
    
    cat > "$CONFIG_FILE" << EOF
# Video Hotspot Configuration
# Generated: $(date)
# Version: $SCRIPT_VERSION

SSID="$HOTSPOT_SSID"
PASSWORD="$HOTSPOT_PASSWORD"
USE_PASSWORD=$USE_PASSWORD
VIDEO_FOLDER="$VIDEO_FOLDER"
WIFI_INTERFACE="$WIFI_INTERFACE"
GATEWAY_IP="$GATEWAY_IP"
PORT=$DEFAULT_PORT
MAX_CLIENTS=$DEFAULT_MAX_CLIENTS
ORIGINAL_USER="$ORIGINAL_USER"
EOF

    chmod 600 "$CONFIG_FILE"
    print_status "Configuration saved to: $CONFIG_FILE"
    log_message "INFO" "Configuration saved"
}

# =============================================================================
# DISPLAY SUMMARY
# =============================================================================

show_summary() {
    echo -e "\n${GREEN}"
    echo "╔═══════════════════════════════════════════════════════════╗"
    echo "║              🎉 Setup Complete!                           ║"
    echo "╚═══════════════════════════════════════════════════════════╝"
    echo -e "${NC}\n"
    
    echo -e "${BOLD}Hotspot Details:${NC}"
    echo "─────────────────────────────────────────────────────────────"
    echo -e "  📡 SSID:             ${YELLOW}$HOTSPOT_SSID${NC}"
    
    if [ "$USE_PASSWORD" = true ]; then
        echo -e "  🔑 Password:         ${YELLOW}$HOTSPOT_PASSWORD${NC}"
    else
        echo -e "  🔓 Security:         ${YELLOW}OPEN (no password)${NC}"
    fi
    
    echo -e "  🌐 Gateway IP:       ${YELLOW}$GATEWAY_IP${NC}"
    echo -e "  🎬 Video Folder:     ${YELLOW}$VIDEO_FOLDER${NC}"
    echo -e "  🌐 Gallery URL:      ${YELLOW}http://$GATEWAY_IP:$DEFAULT_PORT/${NC}"
    echo ""
    
    echo -e "${BOLD}Management Commands:${NC}"
    echo "─────────────────────────────────────────────────────────────"
    echo -e "  ${CYAN}sudo hotspot-monitor${NC}     - View connected devices & activity"
    echo -e "  ${CYAN}sudo hotspot-restart${NC}     - Restart all services"
    echo -e "  ${CYAN}sudo hotspot-uninstall${NC}   - Remove hotspot setup"
    echo -e "  ${CYAN}journalctl -u video-hotspot-server -f${NC} - Live server logs"
    echo ""
    
    echo -e "${BOLD}Next Steps:${NC}"
    echo "─────────────────────────────────────────────────────────────"
    echo -e "  1. Add video files to: ${YELLOW}$VIDEO_FOLDER${NC}"
    echo -e "  2. Connect devices to WiFi: ${YELLOW}$HOTSPOT_SSID${NC}"
    echo -e "  3. Open browser and go to: ${YELLOW}http://$GATEWAY_IP:$DEFAULT_PORT/${NC}"
    echo ""
    
    echo -e "${GREEN}✨ Enjoy your offline video streaming hotspot!${NC}\n"
    
    log_message "INFO" "Setup completed successfully"
}

# =============================================================================
# NON-INTERACTIVE MODE (CLI Arguments)
# =============================================================================

show_usage() {
    cat << EOF
Usage: $0 [OPTIONS]

Create a beautiful offline video streaming hotspot.

Options:
  -s, --ssid SSID          Hotspot network name (default: VideoShare)
  -p, --password PASS      Hotspot password (min 8 chars)
  -o, --open               Create open network (no password)
  -f, --folder PATH        Path to video folder
  -i, --interface IFACE    WiFi interface name (auto-detected if not specified)
  -c, --config FILE        Load configuration from file
  -n, --non-interactive    Run without prompts (requires --ssid and --folder)
  -h, --help               Show this help message
  -v, --version            Show version number

Examples:
  $0 -s MyHotspot -p MyPassword123 -f /home/user/Videos
  $0 --config /etc/video-hotspot/config.conf
  $0 --non-interactive --ssid TestNet --folder /videos

Management Commands (after installation):
  hotspot-monitor      - View connected devices and activity
  hotspot-restart      - Restart all hotspot services
  hotspot-uninstall    - Remove hotspot setup
EOF
}

parse_arguments() {
    NON_INTERACTIVE=false
    
    while [[ $# -gt 0 ]]; do
        case $1 in
            -s|--ssid)
                HOTSPOT_SSID="$2"
                shift 2
                ;;
            -p|--password)
                HOTSPOT_PASSWORD="$2"
                USE_PASSWORD=true
                shift 2
                ;;
            -o|--open)
                USE_PASSWORD=false
                shift
                ;;
            -f|--folder)
                VIDEO_FOLDER="$2"
                shift 2
                ;;
            -i|--interface)
                WIFI_INTERFACE="$2"
                shift 2
                ;;
            -c|--config)
                load_configuration "$2"
                shift 2
                ;;
            -n|--non-interactive)
                NON_INTERACTIVE=true
                shift
                ;;
            -h|--help)
                show_usage
                exit 0
                ;;
            -v|--version)
                echo "Video Hotspot Setup Script v$SCRIPT_VERSION"
                exit 0
                ;;
            *)
                print_error "Unknown option: $1"
                show_usage
                exit 1
                ;;
        esac
    done
}

load_configuration() {
    local config_file="$1"
    
    if [ ! -f "$config_file" ]; then
        print_error "Configuration file not found: $config_file"
        exit 1
    fi
    
    print_info "Loading configuration from: $config_file"
    source "$config_file"
    
    # Set variables from config
    HOTSPOT_SSID="${SSID:-}"
    HOTSPOT_PASSWORD="${PASSWORD:-}"
    USE_PASSWORD="${USE_PASSWORD:-true}"
    VIDEO_FOLDER="${VIDEO_FOLDER:-}"
    WIFI_INTERFACE="${WIFI_INTERFACE:-}"
}

validate_non_interactive() {
    if [ "$NON_INTERACTIVE" = true ]; then
        if [ -z "$HOTSPOT_SSID" ]; then
            print_error "Non-interactive mode requires --ssid"
            show_usage
            exit 1
        fi
        
        if [ -z "$VIDEO_FOLDER" ]; then
            print_error "Non-interactive mode requires --folder"
            show_usage
            exit 1
        fi
        
        if [ "$USE_PASSWORD" = true ] && [ -z "$HOTSPOT_PASSWORD" ]; then
            print_error "Password required when not using --open flag"
            show_usage
            exit 1
        fi
        
        if [ "$USE_PASSWORD" = true ] && [ ${#HOTSPOT_PASSWORD} -lt 8 ]; then
            print_error "Password must be at least 8 characters"
            exit 1
        fi
    fi
}

# =============================================================================
# MAIN EXECUTION
# =============================================================================

main() {
    # Parse command line arguments
    parse_arguments "$@"
    
    # Validate non-interactive requirements
    validate_non_interactive
    
    # Show banner (only in interactive mode)
    if [ "$NON_INTERACTIVE" = false ]; then
        show_banner
    fi
    
    # Pre-flight checks
    check_root
    detect_distro
    detect_wifi_interface
    check_ap_mode_support
    
    # Configuration
    if [ "$NON_INTERACTIVE" = false ] && [ -z "$HOTSPOT_SSID" ]; then
        configure_interactive
    else
        # Use provided or loaded values
        HOTSPOT_SSID="${HOTSPOT_SSID:-$DEFAULT_SSID}"
        VIDEO_FOLDER="${VIDEO_FOLDER:-$DEFAULT_VIDEO_FOLDER}"
        VIDEO_FOLDER="${VIDEO_FOLDER/#\~/$USER_HOME}"
        
        # Create video folder
        mkdir -p "$VIDEO_FOLDER"
        chown -R "$ORIGINAL_USER":"$ORIGINAL_USER" "$VIDEO_FOLDER"
        chmod 755 "$VIDEO_FOLDER"
        
        print_info "Using SSID: $HOTSPOT_SSID"
        print_info "Using video folder: $VIDEO_FOLDER"
        if [ "$USE_PASSWORD" = true ]; then
            print_info "Password protection: enabled"
        else
            print_info "Password protection: disabled (open network)"
        fi
    fi
    
    # Installation and setup
    stop_conflicting_services
    
    # Install packages based on distro
    case "$DISTRO" in
        arch)
            install_packages networkmanager dnsmasq python base-devel git
            if ! command -v nodogsplash &> /dev/null; then
                install_aur_package nodogsplash
            fi
            ;;
        debian|ubuntu)
            install_packages network-manager dnsmasq python3 python3-pip git curl wget
            # nodogsplash available in repos for some versions
            apt-get install -y nodogsplash 2>/dev/null || print_warning "nodogsplash not available, installing from source may be needed"
            ;;
        fedora)
            install_packages NetworkManager dnsmasq python3 python3-pip git curl wget
            # nodogsplash may need COPR or manual install
            dnf install -y nodogsplash 2>/dev/null || print_warning "nodogsplash not available in repositories"
            ;;
        *)
            print_warning "Unsupported distribution. Some features may not work."
            ;;
    esac
    
    create_hotspot
    configure_nodogsplash
    create_video_server
    configure_firewall
    create_monitor_script
    save_configuration
    show_summary
}

# Run main function with all arguments
main "$@"
