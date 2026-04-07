#!/bin/bash
# ============================================================
# Video Hotspot Setup Script - Beautiful Web Interface Edition
# ============================================================

set -e

# ---------- Configuration (will be set interactively) ----------
HOTSPOT_SSID="VideoShare"
HOTSPOT_PASSWORD=""
USE_PASSWORD=true
VIDEO_FOLDER="$HOME/Videos/Shared"
WIFI_INTERFACE=""
# -----------------------------------------------------------------------

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[+]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[!]${NC} $1"; }
print_error() { echo -e "${RED}[-]${NC} $1"; }

# Must be run as root
if [[ $EUID -ne 0 ]]; then
   print_error "This script must be run as root (use sudo)."
   exit 1
fi

ORIGINAL_USER=${SUDO_USER:-$USER}
if [ "$ORIGINAL_USER" = "root" ]; then
    print_error "Please run with sudo from a regular user."
    exit 1
fi
USER_HOME=$(eval echo ~$ORIGINAL_USER)

echo -e "\n${GREEN}========================================"
echo -e "     Video Hotspot Setup"
echo -e "========================================${NC}\n"

# ---------- Interactive Configuration ----------
read -p "Enter Hotspot SSID [VideoShare]: " input_ssid
HOTSPOT_SSID=${input_ssid:-$HOTSPOT_SSID}

read -p "Use password? (y/n) [y]: " use_pw
if [[ "$use_pw" =~ ^[Nn] ]]; then
    USE_PASSWORD=false
    print_warning "Open network selected – anyone can connect."
else
    USE_PASSWORD=true
    while true; do
        read -s -p "Enter Hotspot Password (min 8 characters): " HOTSPOT_PASSWORD
        echo
        read -s -p "Confirm Password: " password_confirm
        echo
        if [ "$HOTSPOT_PASSWORD" != "$password_confirm" ]; then
            print_error "Passwords do not match."
        elif [ ${#HOTSPOT_PASSWORD} -lt 8 ]; then
            print_error "Password must be at least 8 characters."
        else
            break
        fi
    done
fi

read -p "Enter full path to video folder [$USER_HOME/Videos/Shared]: " input_folder
VIDEO_FOLDER=${input_folder:-$USER_HOME/Videos/Shared}
mkdir -p "$VIDEO_FOLDER"
chown -R $ORIGINAL_USER:$ORIGINAL_USER "$VIDEO_FOLDER"

# Auto-detect Wi-Fi interface
WIFI_INTERFACE=$(iw dev | awk '$1=="Interface"{print $2}' | head -1)
[ -z "$WIFI_INTERFACE" ] && { print_error "No wireless interface found."; exit 1; }
print_status "Using wireless interface: $WIFI_INTERFACE"

# Verify AP mode support
if ! iw list | grep -A 10 "Supported interface modes" | grep -q "\* AP"; then
    print_error "Wi-Fi adapter does not support AP mode."
    exit 1
fi

# ---------- Install Packages ----------
print_status "Installing required packages..."
pacman -Syu --noconfirm --needed networkmanager dnsmasq python base-devel git arp-scan

# Install nodogsplash from AUR
if ! command -v nodogsplash &> /dev/null; then
    print_status "Installing nodogsplash..."
    if command -v yay &> /dev/null; then
        sudo -u $ORIGINAL_USER yay -S --noconfirm nodogsplash
    elif command -v pamac &> /dev/null; then
        sudo -u $ORIGINAL_USER pamac build nodogsplash --no-confirm
    else
        sudo -u $ORIGINAL_USER bash -c "cd /tmp && git clone https://aur.archlinux.org/yay.git && cd yay && makepkg -si --noconfirm"
        sudo -u $ORIGINAL_USER yay -S --noconfirm nodogsplash
    fi
fi

# ---------- Stop Conflicts ----------
systemctl stop hostapd dnsmasq 2>/dev/null || true
nmcli radio wifi off && sleep 2 && nmcli radio wifi on && sleep 2

# ---------- Create WiFi Hotspot ----------
print_status "Creating hotspot '$HOTSPOT_SSID'..."
nmcli connection delete "$HOTSPOT_SSID" 2>/dev/null || true

if [ "$USE_PASSWORD" = true ]; then
    nmcli dev wifi hotspot ifname "$WIFI_INTERFACE" ssid "$HOTSPOT_SSID" password "$HOTSPOT_PASSWORD" ipv4.method shared
else
    nmcli connection add type wifi ifname "$WIFI_INTERFACE" mode ap con-name "$HOTSPOT_SSID" ssid "$HOTSPOT_SSID"
    nmcli connection modify "$HOTSPOT_SSID" 802-11-wireless.mode ap
    nmcli connection modify "$HOTSPOT_SSID" 802-11-wireless-security.key-mgmt none
    nmcli connection modify "$HOTSPOT_SSID" ipv4.method shared
    nmcli connection up "$HOTSPOT_SSID"
fi

sleep 3
GATEWAY_IP=$(ip -4 addr show "$WIFI_INTERFACE" | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | head -1)
[ -z "$GATEWAY_IP" ] && GATEWAY_IP="10.42.0.1"
print_status "Hotspot active. Gateway IP: $GATEWAY_IP"

# ---------- Nodogsplash Config ----------
print_status "Configuring captive portal..."
[ -f /etc/nodogsplash/nodogsplash.conf ] && cp /etc/nodogsplash/nodogsplash.conf /etc/nodogsplash/nodogsplash.conf.bak

cat > /etc/nodogsplash/nodogsplash.conf << EOF
GatewayInterface $WIFI_INTERFACE
GatewayAddress $GATEWAY_IP
MaxClients 250
ClientIdleTimeout 120
AuthIdleTimeout 480
RedirectURL http://$GATEWAY_IP:8000/

FirewallRuleSet authenticated-users {
    FirewallRule allow tcp port 80
    FirewallRule allow tcp port 443
    FirewallRule allow tcp port 8000
    FirewallRule allow udp port 53
    FirewallRule allow udp port 67
}

FirewallRuleSet preauthenticated-users {
    FirewallRule allow tcp port 8000
    FirewallRule allow udp port 53
    FirewallRule allow tcp port 80
    FirewallRule allow tcp port 443
}

EmptyRuleSetPolicy passthrough
TrustedMACList /etc/nodogsplash/trusted_mac.lst
ClientForceTimeout 360
DebugLevel 2
EOF

touch /etc/nodogsplash/trusted_mac.lst
systemctl enable nodogsplash
systemctl restart nodogsplash

# ---------- Beautiful Video Gallery Server ----------
print_status "Setting up beautiful video gallery server..."

LOG_FILE="/var/log/video-hotspot-server.log"

# Create the Python server script with embedded HTML template
cat > /usr/local/bin/video-gallery-server.py << 'PYTHON_SCRIPT'
#!/usr/bin/env python3
import http.server
import socketserver
import os
import sys
import urllib.parse
import mimetypes
from datetime import datetime
from pathlib import Path

PORT = 8000
VIDEO_DIR = sys.argv[1] if len(sys.argv) > 1 else "."
LOG_FILE = "/var/log/video-hotspot-server.log"

# Video file extensions we want to display
VIDEO_EXTENSIONS = {'.mp4', '.webm', '.mkv', '.avi', '.mov', '.m4v', '.ogv', '.flv'}

# HTML Template for the gallery page
HTML_TEMPLATE = '''<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=yes">
    <title>🎬 Video Gallery</title>
    <style>
        * {
            margin: 0;
            padding: 0;
            box-sizing: border-box;
        }
        body {
            font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
            background: #0f0f1a;
            color: #ffffff;
            padding: 20px;
            min-height: 100vh;
        }
        .container {
            max-width: 1400px;
            margin: 0 auto;
        }
        h1 {
            font-size: 2.5rem;
            font-weight: 600;
            margin-bottom: 10px;
            background: linear-gradient(135deg, #a855f7, #ec4899);
            -webkit-background-clip: text;
            -webkit-text-fill-color: transparent;
            background-clip: text;
            display: inline-block;
        }
        .header {
            display: flex;
            align-items: center;
            justify-content: space-between;
            flex-wrap: wrap;
            margin-bottom: 30px;
            padding-bottom: 20px;
            border-bottom: 1px solid #2a2a3c;
        }
        .stats {
            color: #a1a1aa;
            font-size: 0.95rem;
        }
        .video-grid {
            display: grid;
            grid-template-columns: repeat(auto-fill, minmax(300px, 1fr));
            gap: 24px;
        }
        .video-card {
            background: #1a1a2e;
            border-radius: 16px;
            overflow: hidden;
            transition: transform 0.2s, box-shadow 0.2s;
            box-shadow: 0 4px 6px rgba(0, 0, 0, 0.3);
            border: 1px solid #2a2a3c;
        }
        .video-card:hover {
            transform: translateY(-4px);
            box-shadow: 0 12px 24px rgba(0, 0, 0, 0.5);
            border-color: #a855f7;
        }
        .video-thumb {
            position: relative;
            padding-top: 56.25%; /* 16:9 Aspect Ratio */
            background: #0f0f1a;
            cursor: pointer;
        }
        .video-thumb video {
            position: absolute;
            top: 0;
            left: 0;
            width: 100%;
            height: 100%;
            object-fit: cover;
            pointer-events: none;  /* so click goes to link */
        }
        .play-overlay {
            position: absolute;
            top: 50%;
            left: 50%;
            transform: translate(-50%, -50%);
            width: 60px;
            height: 60px;
            background: rgba(168, 85, 247, 0.8);
            border-radius: 50%;
            display: flex;
            align-items: center;
            justify-content: center;
            transition: background 0.2s;
        }
        .play-overlay::after {
            content: "▶";
            color: white;
            font-size: 28px;
            margin-left: 4px;
        }
        .video-card:hover .play-overlay {
            background: rgba(168, 85, 247, 1);
        }
        .video-info {
            padding: 16px;
        }
        .video-title {
            font-weight: 600;
            font-size: 1.1rem;
            margin-bottom: 8px;
            white-space: nowrap;
            overflow: hidden;
            text-overflow: ellipsis;
            color: #e4e4e7;
        }
        .video-meta {
            display: flex;
            justify-content: space-between;
            color: #a1a1aa;
            font-size: 0.85rem;
        }
        .empty-state {
            text-align: center;
            padding: 60px 20px;
            color: #71717a;
        }
        .empty-state svg {
            width: 80px;
            height: 80px;
            margin-bottom: 20px;
            opacity: 0.5;
        }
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
        }
        .player-container {
            width: 90%;
            max-width: 1200px;
            position: relative;
        }
        .close-btn {
            position: absolute;
            top: -50px;
            right: 0;
            background: none;
            border: none;
            color: white;
            font-size: 32px;
            cursor: pointer;
            padding: 10px;
            line-height: 1;
        }
        .close-btn:hover {
            color: #a855f7;
        }
        #main-video {
            width: 100%;
            max-height: 80vh;
            background: #000;
            border-radius: 8px;
            box-shadow: 0 0 40px rgba(168, 85, 247, 0.3);
        }
        .video-title-modal {
            color: white;
            margin-top: 16px;
            font-size: 1.2rem;
            text-align: center;
        }
        @media (max-width: 600px) {
            body { padding: 12px; }
            h1 { font-size: 2rem; }
            .video-grid { grid-template-columns: 1fr; }
            .header { flex-direction: column; align-items: start; gap: 10px; }
        }
        .footer {
            margin-top: 40px;
            text-align: center;
            color: #52525b;
            font-size: 0.85rem;
        }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <h1>🎥 Video Library</h1>
            <div class="stats">
                <span id="video-count">{video_count}</span> videos available
            </div>
        </div>
        <div class="video-grid" id="video-grid">
            {video_cards}
        </div>
        <div class="footer">
            ✨ Connect to Wi‑Fi and start watching
        </div>
    </div>

    <!-- Video Player Modal -->
    <div class="player-modal" id="player-modal">
        <div class="player-container">
            <button class="close-btn" id="close-player">&times;</button>
            <video id="main-video" controls autoplay playsinline></video>
            <div class="video-title-modal" id="modal-title"></div>
        </div>
    </div>

    <script>
        // Open video in modal player
        function playVideo(url, title) {
            const modal = document.getElementById('player-modal');
            const video = document.getElementById('main-video');
            const modalTitle = document.getElementById('modal-title');
            
            video.src = url;
            modalTitle.textContent = title;
            modal.style.display = 'flex';
            video.play();
        }

        // Close modal
        document.getElementById('close-player').addEventListener('click', function() {
            const modal = document.getElementById('player-modal');
            const video = document.getElementById('main-video');
            modal.style.display = 'none';
            video.pause();
            video.src = '';
        });

        // Close on escape key
        document.addEventListener('keydown', function(e) {
            if (e.key === 'Escape') {
                document.getElementById('player-modal').style.display = 'none';
                document.getElementById('main-video').pause();
            }
        });

        // Click outside to close
        document.getElementById('player-modal').addEventListener('click', function(e) {
            if (e.target === this) {
                this.style.display = 'none';
                document.getElementById('main-video').pause();
            }
        });
    </script>
</body>
</html>
'''

def log_request(client_ip, request_line):
    timestamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    with open(LOG_FILE, "a") as f:
        f.write(f"{timestamp} | {client_ip} | {request_line}\n")
    print(f"{timestamp} | {client_ip} | {request_line}")

def get_file_size_str(path):
    size = os.path.getsize(path)
    for unit in ['B', 'KB', 'MB', 'GB']:
        if size < 1024.0:
            return f"{size:.1f} {unit}"
        size /= 1024.0
    return f"{size:.1f} TB"

def generate_video_card(file_path, rel_path):
    name = file_path.name
    size_str = get_file_size_str(file_path)
    # Use the video file itself as poster frame by setting preload="metadata"
    # Browsers will show the first frame as thumbnail when video element is used.
    card_html = f'''
    <div class="video-card" onclick="playVideo('{urllib.parse.quote(rel_path)}', '{name}')">
        <div class="video-thumb">
            <video src="{urllib.parse.quote(rel_path)}" preload="metadata" muted></video>
            <div class="play-overlay"></div>
        </div>
        <div class="video-info">
            <div class="video-title" title="{name}">{name}</div>
            <div class="video-meta">
                <span>{size_str}</span>
                <span>▶ Play</span>
            </div>
        </div>
    </div>
    '''
    return card_html

class GalleryHandler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=VIDEO_DIR, **kwargs)

    def log_message(self, format, *args):
        # Override to use our custom logger
        log_request(self.client_address[0], format % args)

    def do_GET(self):
        parsed_path = urllib.parse.urlparse(self.path)
        path = parsed_path.path
        
        # If requesting root, serve the gallery page
        if path == '/' or path == '':
            self.send_response(200)
            self.send_header('Content-type', 'text/html')
            self.end_headers()
            
            # Scan directory for video files
            video_files = []
            video_dir_path = Path(VIDEO_DIR)
            for ext in VIDEO_EXTENSIONS:
                for f in video_dir_path.glob(f'*{ext}'):
                    video_files.append(f)
                for f in video_dir_path.glob(f'*{ext.upper()}'):
                    video_files.append(f)
            # Remove duplicates (case insensitive)
            video_files = list(set(video_files))
            video_files.sort(key=lambda x: x.name.lower())
            
            # Generate cards
            cards_html = ""
            for vf in video_files:
                rel = vf.relative_to(video_dir_path)
                cards_html += generate_video_card(vf, str(rel))
            
            if not cards_html:
                cards_html = '''
                <div class="empty-state">
                    <svg xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                        <path stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5" d="M15 10l4.553-2.276A1 1 0 0121 8.618v6.764a1 1 0 01-1.447.894L15 14M5 18h8a2 2 0 002-2V8a2 2 0 00-2-2H5a2 2 0 00-2 2v8a2 2 0 002 2z" />
                    </svg>
                    <h2>No videos yet</h2>
                    <p>Add some video files to the folder to get started.</p>
                </div>
                '''
            
            html = HTML_TEMPLATE.format(
                video_count=len(video_files),
                video_cards=cards_html
            )
            self.wfile.write(html.encode())
            return
        
        # Otherwise serve static files
        super().do_GET()

if __name__ == '__main__':
    os.chdir(VIDEO_DIR)
    with socketserver.TCPServer(("0.0.0.0", PORT), GalleryHandler) as httpd:
        print(f"🎬 Video Gallery Server running at http://0.0.0.0:{PORT}")
        print(f"📁 Serving files from: {VIDEO_DIR}")
        print(f"📝 Logging to: {LOG_FILE}")
        httpd.serve_forever()
PYTHON_SCRIPT

chmod +x /usr/local/bin/video-gallery-server.py

# Create systemd service
cat > /etc/systemd/system/video-hotspot-server.service << EOF
[Unit]
Description=Video Hotspot Gallery Server
After=network.target nodogsplash.service

[Service]
Type=simple
User=$ORIGINAL_USER
WorkingDirectory=$VIDEO_FOLDER
ExecStart=/usr/local/bin/video-gallery-server.py "$VIDEO_FOLDER"
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable video-hotspot-server.service
systemctl restart video-hotspot-server.service
print_status "Beautiful gallery server running on port 8000."

# ---------- Firewall ----------
if systemctl is-active --quiet firewalld; then
    firewall-cmd --zone=public --add-port=8000/tcp --permanent
    firewall-cmd --zone=public --add-service={http,https,dns} --permanent
    firewall-cmd --reload
fi
if command -v ufw &> /dev/null && ufw status | grep -q "Status: active"; then
    ufw allow 8000/tcp
    ufw allow 80,443/tcp
    ufw allow 53/udp
fi

# ---------- Monitoring Script ----------
print_status "Creating monitoring script /usr/local/bin/hotspot-monitor..."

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
            file=$(echo "$request" | grep -oP 'GET /\K[^ ]+' | head -1 | python3 -c "import sys, urllib.parse; print(urllib.parse.unquote(sys.stdin.read().strip()))")
            [ -n "$file" ] && echo -e "   ${YELLOW}▶ Last video:${NC} $file ($timestamp)"
        else
            echo "   No video activity yet"
        fi
        echo
    done
fi

echo -e "${GREEN}--- Recent Activity (last 20 lines) ---${NC}"
tail -20 "$LOG_FILE" 2>/dev/null | while IFS= read -r line; do
    echo "$line"
done
SCRIPT

chmod +x /usr/local/bin/hotspot-monitor

# ---------- Summary ----------
echo -e "\n${GREEN}========================================"
echo -e "     🎉 Setup Complete!"
echo -e "========================================${NC}\n"
echo -e "📡 SSID:            ${YELLOW}$HOTSPOT_SSID${NC}"
if [ "$USE_PASSWORD" = true ]; then
    echo -e "🔑 Password:        ${YELLOW}$HOTSPOT_PASSWORD${NC}"
else
    echo -e "🔓 Security:        ${YELLOW}OPEN (no password)${NC}"
fi
echo -e "🎬 Video folder:    ${YELLOW}$VIDEO_FOLDER${NC}"
echo -e "🌐 Gallery URL:     ${YELLOW}http://$GATEWAY_IP:8000/${NC}"
echo -e "\n${GREEN}Monitoring:${NC}"
echo -e "  Run ${CYAN}sudo hotspot-monitor${NC} to see connected devices and activity."
echo -e "\n${YELLOW}Add video files to '$VIDEO_FOLDER' and they'll appear automatically.${NC}"
echo -e "${GREEN}Enjoy your beautiful video hotspot!${NC}\n"
