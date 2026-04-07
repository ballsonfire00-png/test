#!/bin/bash
# Configuration management

CONFIG_DIR="/etc/video-hotspot"
CONFIG_FILE="$CONFIG_DIR/config.conf"

save_config() {
    mkdir -p "$CONFIG_DIR"
    cat > "$CONFIG_FILE" << EOF
# Video Hotspot Configuration
SSID="$CONFIG_SSID"
USE_PASSWORD=$CONFIG_USE_PASSWORD
PASSWORD="$CONFIG_PASSWORD"
VIDEO_FOLDER="$CONFIG_VIDEO_FOLDER"
WIFI_INTERFACE="$CONFIG_WIFI_INTERFACE"
GATEWAY_IP="$CONFIG_GATEWAY_IP"
ORIGINAL_USER="$ORIGINAL_USER"
EOF
    chmod 600 "$CONFIG_FILE"
}

load_config() {
    if [ -f "$CONFIG_FILE" ]; then
        source "$CONFIG_FILE"
        print_status "Loaded existing configuration from $CONFIG_FILE"
    else
        print_info "No existing configuration found, using defaults"
    fi
}
