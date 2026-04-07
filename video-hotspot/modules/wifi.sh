#!/bin/bash
# Module: WiFi Hotspot Management
# Handles hotspot creation and configuration

create_hotspot() {
    local ssid="$1"
    local password="$2"
    local interface="$3"
    local use_password="${4:-true}"
    
    if [ -z "$ssid" ] || [ -z "$interface" ]; then
        echo "Usage: create_hotspot <ssid> <password> <interface> [use_password]"
        return 1
    fi
    
    # Delete existing connection with same SSID
    nmcli connection delete "$ssid" 2>/dev/null || true
    
    if [ "$use_password" = true ]; then
        nmcli dev wifi hotspot ifname "$interface" ssid "$ssid" password "$password" ipv4.method shared
    else
        nmcli connection add type wifi ifname "$interface" mode ap con-name "$ssid" ssid "$ssid"
        nmcli connection modify "$ssid" 802-11-wireless.mode ap
        nmcli connection modify "$ssid" 802-11-wireless-security.key-mgmt none
        nmcli connection modify "$ssid" ipv4.method shared
        nmcli connection up "$ssid"
    fi
    
    sleep 3
    
    # Get gateway IP
    local gateway_ip
    gateway_ip=$(ip -4 addr show "$interface" | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | head -1)
    [ -z "$gateway_ip" ] && gateway_ip="10.42.0.1"
    
    echo "$gateway_ip"
}

detect_wifi_interface() {
    local interface
    interface=$(iw dev | awk '$1=="Interface"{print $2}' | head -1)
    echo "$interface"
}

check_ap_support() {
    local interface="$1"
    if ! iw list | grep -A 10 "Supported interface modes" | grep -q "\* AP"; then
        return 1
    fi
    return 0
}

stop_hotspot() {
    local ssid="$1"
    nmcli connection delete "$ssid" 2>/dev/null || true
}

# If run directly, provide CLI interface
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "$1" in
        detect)
            detect_wifi_interface
            ;;
        check-ap)
            if check_ap_support; then
                echo "AP mode supported"
                exit 0
            else
                echo "AP mode NOT supported"
                exit 1
            fi
            ;;
        create)
            create_hotspot "$2" "$3" "$4" "$5"
            ;;
        stop)
            stop_hotspot "$2"
            ;;
        *)
            echo "Usage: $0 {detect|check-ap|create|stop} [args...]"
            echo "  detect              - Detect WiFi interface"
            echo "  check-ap            - Check if AP mode is supported"
            echo "  create <ssid> <pass> <iface> [no] - Create hotspot"
            echo "  stop <ssid>         - Stop hotspot"
            exit 1
            ;;
    esac
fi
