#!/bin/bash
# ============================================================
# Video Hotspot Setup - Portable Modular Edition
# Run directly after cloning, no installation required
# ============================================================

set -e

# Get script directory (works even when symlinked)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODULES_DIR="$SCRIPT_DIR/modules"
TEMP_DIR=$(mktemp -d)

# Cleanup on exit
cleanup() {
    print_status "Cleaning up..."
    rm -rf "$TEMP_DIR"
    # Kill background processes
    if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
        kill "$SERVER_PID" 2>/dev/null || true
    fi
    if [ -n "$HOTSPOT_ACTIVE" ]; then
        print_warning "Hotspot still active. Manual cleanup may be needed."
    fi
}
trap cleanup EXIT INT TERM

# ---------- Colors Module (embedded for portability) ----------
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

# ---------- Dependency Checker ----------
check_dependencies() {
    local missing=()
    local install_cmd=""
    
    # Detect package manager
    if command -v pacman &> /dev/null; then
        install_cmd="pacman -Sy --noconfirm"
        pkg_manager="pacman"
    elif command -v apt-get &> /dev/null; then
        install_cmd="apt-get update && apt-get install -y"
        pkg_manager="apt"
    elif command -v dnf &> /dev/null; then
        install_cmd="dnf install -y"
        pkg_manager="dnf"
    elif command -v apk &> /dev/null; then
        install_cmd="apk add"
        pkg_manager="apk"
    else
        print_error "No supported package manager found (pacman, apt, dnf, apk)."
        exit 1
    fi
    
    # Check required commands
    for cmd in nmcli iw ip python3; do
        if ! command -v "$cmd" &> /dev/null; then
            missing+=("$cmd")
        fi
    done
    
    # Check for optional but recommended
    if ! command -v dnsmasq &> /dev/null; then
        missing+=("dnsmasq")
    fi
    
    if [ ${#missing[@]} -ne 0 ]; then
        print_warning "Missing dependencies: ${missing[*]}"
        print_info "Attempting to install using $pkg_manager..."
        
        if [ "$pkg_manager" = "apt" ]; then
            sudo apt-get update
            sudo apt-get install -y "${missing[@]}"
        elif [ "$pkg_manager" = "pacman" ]; then
            sudo pacman -Sy --noconfirm "${missing[@]}"
        elif [ "$pkg_manager" = "dnf" ]; then
            sudo dnf install -y "${missing[@]}"
        elif [ "$pkg_manager" = "apk" ]; then
            sudo apk add "${missing[@]}"
        fi
        
        print_status "Dependencies installed."
    fi
    
    # Verify Python version
    if ! python3 --version &> /dev/null; then
        print_error "Python 3 is required but not found."
        exit 1
    fi
}

# ---------- Root Check ----------
if [[ $EUID -ne 0 ]]; then
   print_error "This script must be run as root (use sudo)."
   exit 1
fi

ORIGINAL_USER=${SUDO_USER:-$USER}
if [ "$ORIGINAL_USER" = "root" ]; then
    print_error "Please run with sudo from a regular user."
    exit 1
fi

echo -e "\n${GREEN}========================================"
echo -e "     Video Hotspot - Portable Edition"
echo -e "========================================${NC}\n"

# ---------- Check for modules ----------
if [ ! -d "$MODULES_DIR" ]; then
    print_error "Modules directory not found at $MODULES_DIR"
    print_info "Ensure you cloned the entire repository."
    exit 1
fi

# Load utility modules
for module in utils.sh wifi.sh firewall.sh webserver.sh; do
    if [ -f "$MODULES_DIR/$module" ]; then
        source "$MODULES_DIR/$module"
    else
        print_warning "Module $module not found, using embedded fallback."
    fi
done

# ---------- Interactive Configuration ----------
HOTSPOT_SSID="VideoShare"
USE_PASSWORD=true
HOTSPOT_PASSWORD=""
VIDEO_FOLDER="$HOME/Videos/Shared"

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

read -p "Enter full path to video folder [$HOME/Videos/Shared]: " input_folder
VIDEO_FOLDER=${input_folder:-$HOME/Videos/Shared}
mkdir -p "$VIDEO_FOLDER"
chown -R $ORIGINAL_USER:$ORIGINAL_USER "$VIDEO_FOLDER"

# ---------- Auto-detect Wi-Fi interface ----------
WIFI_INTERFACE=$(iw dev | awk '$1=="Interface"{print $2}' | head -1)
[ -z "$WIFI_INTERFACE" ] && { print_error "No wireless interface found."; exit 1; }
print_status "Using wireless interface: $WIFI_INTERFACE"

# Verify AP mode support
if ! iw list | grep -A 10 "Supported interface modes" | grep -q "\* AP"; then
    print_error "Wi-Fi adapter does not support AP mode."
    exit 1
fi

# ---------- Install Dependencies ----------
check_dependencies

# ---------- Stop Conflicts ----------
print_status "Stopping conflicting services..."
systemctl stop hostapd dnsmasq nodogsplash 2>/dev/null || true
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

# ---------- Start Web Server (from module or embedded) ----------
print_status "Starting video gallery server..."

# Check if we have external webserver module
if [ -f "$MODULES_DIR/webserver.py" ]; then
    SERVER_SCRIPT="$MODULES_DIR/webserver.py"
else
    # Embedded fallback - create temp file
    SERVER_SCRIPT="$TEMP_DIR/video-gallery-server.py"
    cat > "$SERVER_SCRIPT" << 'PYTHON_SCRIPT'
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
LOG_FILE = "/tmp/video-hotspot-server.log"

VIDEO_EXTENSIONS = {'.mp4', '.webm', '.mkv', '.avi', '.mov', '.m4v', '.ogv', '.flv'}

HTML_TEMPLATE = '''<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>🎬 Video Gallery</title>
    <style>
        * { margin: 0; padding: 0; box-sizing: border-box; }
        body {
            font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
            background: #0f0f1a;
            color: #ffffff;
            padding: 20px;
            min-height: 100vh;
        }
        .container { max-width: 1400px; margin: 0 auto; }
        h1 {
            font-size: 2.5rem;
            margin-bottom: 10px;
            background: linear-gradient(135deg, #a855f7, #ec4899);
            -webkit-background-clip: text;
            -webkit-text-fill-color: transparent;
            background-clip: text;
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
        .stats { color: #a1a1aa; font-size: 0.95rem; }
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
            cursor: pointer;
        }
        .video-card:hover {
            transform: translateY(-4px);
            box-shadow: 0 12px 24px rgba(0, 0, 0, 0.5);
            border-color: #a855f7;
        }
        .video-thumb {
            position: relative;
            padding-top: 56.25%;
            background: #0f0f1a;
        }
        .video-thumb video {
            position: absolute;
            top: 0; left: 0;
            width: 100%; height: 100%;
            object-fit: cover;
            pointer-events: none;
        }
        .play-overlay {
            position: absolute;
            top: 50%; left: 50%;
            transform: translate(-50%, -50%);
            width: 60px; height: 60px;
            background: rgba(168, 85, 247, 0.8);
            border-radius: 50%;
            display: flex;
            align-items: center;
            justify-content: center;
        }
        .play-overlay::after {
            content: "▶";
            color: white;
            font-size: 28px;
            margin-left: 4px;
        }
        .video-info { padding: 16px; }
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
        .player-modal {
            display: none;
            position: fixed;
            top: 0; left: 0;
            width: 100%; height: 100%;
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
            top: -50px; right: 0;
            background: none;
            border: none;
            color: white;
            font-size: 32px;
            cursor: pointer;
        }
        #main-video {
            width: 100%;
            max-height: 80vh;
            background: #000;
            border-radius: 8px;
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
        }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <h1>🎥 Video Library</h1>
            <div class="stats"><span id="video-count">{video_count}</span> videos available</div>
        </div>
        <div class="video-grid" id="video-grid">{video_cards}</div>
    </div>
    <div class="player-modal" id="player-modal">
        <div class="player-container">
            <button class="close-btn" id="close-player">&times;</button>
            <video id="main-video" controls autoplay playsinline></video>
            <div class="video-title-modal" id="modal-title"></div>
        </div>
    </div>
    <script>
        function playVideo(url, title) {
            const modal = document.getElementById('player-modal');
            const video = document.getElementById('main-video');
            const modalTitle = document.getElementById('modal-title');
            video.src = url;
            modalTitle.textContent = title;
            modal.style.display = 'flex';
            video.play();
        }
        document.getElementById('close-player').addEventListener('click', function() {
            const modal = document.getElementById('player-modal');
            const video = document.getElementById('main-video');
            modal.style.display = 'none';
            video.pause();
            video.src = '';
        });
        document.addEventListener('keydown', function(e) {
            if (e.key === 'Escape') {
                document.getElementById('player-modal').style.display = 'none';
                document.getElementById('main-video').pause();
            }
        });
    </script>
</body>
</html>
'''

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

    def do_GET(self):
        parsed_path = urllib.parse.urlparse(self.path)
        if parsed_path.path == '/' or parsed_path.path == '':
            self.send_response(200)
            self.send_header('Content-type', 'text/html')
            self.end_headers()
            
            video_files = []
            video_dir_path = Path(VIDEO_DIR)
            for ext in VIDEO_EXTENSIONS:
                video_files.extend(video_dir_path.glob(f'*{ext}'))
                video_files.extend(video_dir_path.glob(f'*{ext.upper()}'))
            video_files = list(set(video_files))
            video_files.sort(key=lambda x: x.name.lower())
            
            cards_html = ""
            for vf in video_files:
                rel = vf.relative_to(video_dir_path)
                cards_html += generate_video_card(vf, str(rel))
            
            if not cards_html:
                cards_html = '<div class="empty-state"><h2>No videos yet</h2><p>Add video files to get started.</p></div>'
            
            html = HTML_TEMPLATE.format(video_count=len(video_files), video_cards=cards_html)
            self.wfile.write(html.encode())
            return
        
        super().do_GET()

if __name__ == '__main__':
    os.chdir(VIDEO_DIR)
    with socketserver.TCPServer(("0.0.0.0", PORT), GalleryHandler) as httpd:
        print(f"🎬 Server running at http://0.0.0.0:{PORT}")
        print(f"📁 Serving: {VIDEO_DIR}")
        httpd.serve_forever()
PYTHON_SCRIPT
fi

chmod +x "$SERVER_SCRIPT"

# Start server in background
python3 "$SERVER_SCRIPT" "$VIDEO_FOLDER" > /tmp/hotspot-server.log 2>&1 &
SERVER_PID=$!
sleep 2

if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    print_error "Failed to start web server. Check /tmp/hotspot-server.log"
    exit 1
fi

print_status "Gallery server running on port 8000."

# ---------- Firewall Rules (temporary) ----------
if systemctl is-active --quiet firewalld 2>/dev/null; then
    firewall-cmd --zone=public --add-port=8000/tcp
    print_info "Added temporary firewall rule for port 8000."
fi

if command -v ufw &> /dev/null && ufw status | grep -q "Status: active"; then
    ufw allow 8000/tcp
    print_info "Added UFW rule for port 8000."
fi

# ---------- Summary ----------
HOTSPOT_ACTIVE=true
echo -e "\n${GREEN}========================================"
echo -e "     🎉 Hotspot Ready!"
echo -e "========================================${NC}\n"
echo -e "📡 SSID:            ${YELLOW}$HOTSPOT_SSID${NC}"
if [ "$USE_PASSWORD" = true ]; then
    echo -e "🔑 Password:        ${YELLOW}$HOTSPOT_PASSWORD${NC}"
else
    echo -e "🔓 Security:        ${YELLOW}OPEN (no password)${NC}"
fi
echo -e "🎬 Video folder:    ${YELLOW}$VIDEO_FOLDER${NC}"
echo -e "🌐 Gallery URL:     ${YELLOW}http://$GATEWAY_IP:8000/${NC}"
echo -e "\n${YELLOW}Press Ctrl+C to stop the hotspot.${NC}"
echo -e "${GREEN}Add video files to '$VIDEO_FOLDER' and refresh the page.${NC}\n"

# Keep running
wait $SERVER_PID
