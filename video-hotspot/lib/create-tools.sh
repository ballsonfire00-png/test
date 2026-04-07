#!/bin/bash
# Create management tools module

source "$(dirname "${BASH_SOURCE[0]}")/colors.sh"
source "$(dirname "${BASH_SOURCE[0]}")/utils.sh"

print_section "Creating Management Tools"

# Create hotspot-monitor tool
cat > /usr/local/bin/hotspot-monitor << 'SCRIPT'
#!/bin/bash
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

LOG_FILE="/var/log/video-hotspot-server.log"
LEASE_FILE="/var/lib/misc/dnsmasq.leases"

echo -e "${GREEN}=== Connected Devices & Video Activity ===${NC}\n"

declare -A LEASES
if [ -f "$LEASE_FILE" ]; then
    while IFS=' ' read -r timestamp mac ip hostname clientid; do
        LEASES["$ip"]="$mac ($hostname)"
    done < "$LEASE_FILE"
fi

if [ ${#LEASES[@]} -eq 0 ]; then
    echo "No active DHCP leases found."
else
    for ip in "${!LEASES[@]}"; do
        mac_info="${LEASES[$ip]}"
        echo -e "${CYAN}● $ip${NC}  (MAC: $mac_info)"
        
        last_req=$(grep " | $ip | " "$LOG_FILE" 2>/dev/null | tail -1)
        if [ -n "$last_req" ]; then
            timestamp=$(echo "$last_req" | cut -d'|' -f1)
            request=$(echo "$last_req" | cut -d'|' -f3-)
            file=$(echo "$request" | grep -oP 'GET /\K[^ ]+' | head -1 | python3 -c "import sys, urllib.parse; print(urllib.parse.unquote(sys.stdin.read().strip()))" 2>/dev/null)
            [ -n "$file" ] && echo -e "   ${YELLOW}▶ Last video:${NC} $file ($timestamp)"
        else
            echo "   No video activity yet"
        fi
        echo
    done
fi

echo -e "${GREEN}--- Recent Activity (last 20 lines) ---${NC}"
tail -20 "$LOG_FILE" 2>/dev/null || echo "No activity logged yet"
SCRIPT

chmod +x /usr/local/bin/hotspot-monitor

# Create hotspot-restart tool
cat > /usr/local/bin/hotspot-restart << 'SCRIPT'
#!/bin/bash
CYAN='\033[0;36m'
GREEN='\033[0;32m'
NC='\033[0m'

echo -e "${CYAN}Restarting Video Hotspot services...${NC}"

systemctl restart nodogsplash
echo -e "${GREEN}✓ Nodogsplash restarted${NC}"

systemctl restart video-hotspot-server
echo -e "${GREEN}✓ Video server restarted${NC}"

# Restart WiFi hotspot
CONFIG_FILE="/etc/video-hotspot/config.conf"
if [ -f "$CONFIG_FILE" ]; then
    source "$CONFIG_FILE"
    nmcli connection delete "$SSID" 2>/dev/null || true
    
    if [ "$USE_PASSWORD" = true ]; then
        nmcli dev wifi hotspot ifname "$WIFI_INTERFACE" ssid "$SSID" password "$PASSWORD" ipv4.method shared
    else
        nmcli connection add type wifi ifname "$WIFI_INTERFACE" mode ap con-name "$SSID" ssid "$SSID"
        nmcli connection modify "$SSID" 802-11-wireless.mode ap
        nmcli connection modify "$SSID" 802-11-wireless-security.key-mgmt none
        nmcli connection modify "$SSID" ipv4.method shared
        nmcli connection up "$SSID"
    fi
    echo -e "${GREEN}✓ Hotspot '$SSID' restarted${NC}"
else
    echo "No configuration found. Please run setup first."
    exit 1
fi

echo -e "\n${GREEN}All services restarted successfully!${NC}"
SCRIPT

chmod +x /usr/local/bin/hotspot-restart

# Create hotspot-uninstall tool
cat > /usr/local/bin/hotspot-uninstall << 'SCRIPT'
#!/bin/bash
RED='\033[0;31m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
NC='\033[0m'

echo -e "${RED}=== Video Hotspot Uninstall ===${NC}\n"
read -p "This will remove all Video Hotspot components. Continue? (y/N): " confirm

if [[ ! "$confirm" =~ ^[Yy] ]]; then
    echo "Cancelled."
    exit 0
fi

echo -e "${YELLOW}Stopping services...${NC}"
systemctl stop video-hotspot-server 2>/dev/null
systemctl disable video-hotspot-server 2>/dev/null
systemctl stop nodogsplash 2>/dev/null
systemctl disable nodogsplash 2>/dev/null

echo -e "${YELLOW}Removing files...${NC}"
rm -f /usr/local/bin/video-gallery-server.py
rm -f /usr/local/bin/hotspot-monitor
rm -f /usr/local/bin/hotspot-restart
rm -f /usr/local/bin/hotspot-uninstall
rm -rf /etc/video-hotspot
rm -f /etc/systemd/system/video-hotspot-server.service
rm -f /var/log/video-hotspot-server.log
rm -f /var/log/video-hotspot-setup.log

echo -e "${YELLOW}Cleaning up WiFi connections...${NC}"
# Don't delete the hotspot automatically - let user decide
nmcli connection show | grep -E "(VideoShare|Hotspot)" | awk '{print $1}' | while read conn; do
    echo "Found connection: $conn"
done

systemctl daemon-reload

echo -e "\n${GREEN}Uninstall complete!${NC}"
echo -e "${YELLOW}Note: WiFi hotspot connections were not deleted. Use 'nmcli connection delete <name>' to remove them manually.${NC}"
SCRIPT

chmod +x /usr/local/bin/hotspot-uninstall

print_status "Management tools created:"
echo "  • hotspot-monitor  - View connected devices and activity"
echo "  • hotspot-restart  - Restart all hotspot services"
echo "  • hotspot-uninstall - Remove Video Hotspot completely"
