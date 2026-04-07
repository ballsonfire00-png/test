#!/bin/bash
# WiFi Hotspot setup module

source "$(dirname "${BASH_SOURCE[0]}")/colors.sh"
source "$(dirname "${BASH_SOURCE[0]}")/utils.sh"

print_section "Configuring WiFi Hotspot"

# Stop conflicting services
print_status "Stopping conflicting services..."
systemctl stop hostapd dnsmasq 2>/dev/null || true

# Reset WiFi radio
nmcli radio wifi off && sleep 2 && nmcli radio wifi on && sleep 2

# Remove existing hotspot with same name
nmcli connection delete "$CONFIG_SSID" 2>/dev/null || true

# Create hotspot
print_status "Creating hotspot '$CONFIG_SSID'..."

if [ "$CONFIG_USE_PASSWORD" = true ]; then
    nmcli dev wifi hotspot ifname "$CONFIG_WIFI_INTERFACE" ssid "$CONFIG_SSID" password "$CONFIG_PASSWORD" ipv4.method shared
else
    nmcli connection add type wifi ifname "$CONFIG_WIFI_INTERFACE" mode ap con-name "$CONFIG_SSID" ssid "$CONFIG_SSID"
    nmcli connection modify "$CONFIG_SSID" 802-11-wireless.mode ap
    nmcli connection modify "$CONFIG_SSID" 802-11-wireless-security.key-mgmt none
    nmcli connection modify "$CONFIG_SSID" ipv4.method shared
    nmcli connection up "$CONFIG_SSID"
fi

sleep 3

CONFIG_GATEWAY_IP=$(get_gateway_ip "$CONFIG_WIFI_INTERFACE")
print_status "Hotspot active. Gateway IP: $CONFIG_GATEWAY_IP"

# Save configuration for later use
save_config

print_status "WiFi hotspot configured successfully"
