#!/bin/bash
# Web server setup module

source "$(dirname "${BASH_SOURCE[0]}")/colors.sh"
source "$(dirname "${BASH_SOURCE[0]}")/utils.sh"

print_section "Setting Up Video Gallery Web Server"

WEB_DIR="/workspace/video-hotspot/web"
LOG_FILE="/var/log/video-hotspot-server.log"

# Create the Python server script
cat > /usr/local/bin/video-gallery-server.py << 'PYTHON_SCRIPT'
#!/usr/bin/env python3
"""Video Gallery HTTP Server with beautiful web interface"""

import http.server
import socketserver
import os
import sys
import urllib.parse
import json
from datetime import datetime
from pathlib import Path

PORT = 8000
VIDEO_DIR = sys.argv[1] if len(sys.argv) > 1 else "."
LOG_FILE = "/var/log/video-hotspot-server.log"

VIDEO_EXTENSIONS = {'.mp4', '.webm', '.mkv', '.avi', '.mov', '.m4v', '.ogv', '.flv'}

def get_html_template():
    return '''<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>🎬 Video Gallery</title>
    <style>
        :root {
            --bg-primary: #0f0f1a;
            --bg-secondary: #1a1a2e;
            --accent: #a855f7;
            --accent-pink: #ec4899;
            --text-primary: #ffffff;
            --text-secondary: #a1a1aa;
            --border: #2a2a3c;
        }
        * { margin: 0; padding: 0; box-sizing: border-box; }
        body {
            font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
            background: var(--bg-primary);
            color: var(--text-primary);
            padding: 20px;
            min-height: 100vh;
        }
        .container { max-width: 1400px; margin: 0 auto; }
        h1 {
            font-size: 2.5rem;
            font-weight: 600;
            margin-bottom: 10px;
            background: linear-gradient(135deg, var(--accent), var(--accent-pink));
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
            border-bottom: 1px solid var(--border);
            gap: 15px;
        }
        .controls {
            display: flex;
            gap: 10px;
            flex-wrap: wrap;
        }
        .search-box {
            padding: 8px 16px;
            border-radius: 8px;
            border: 1px solid var(--border);
            background: var(--bg-secondary);
            color: var(--text-primary);
            font-size: 14px;
            min-width: 200px;
        }
        .sort-select {
            padding: 8px 16px;
            border-radius: 8px;
            border: 1px solid var(--border);
            background: var(--bg-secondary);
            color: var(--text-primary);
            font-size: 14px;
            cursor: pointer;
        }
        .stats { color: var(--text-secondary); font-size: 0.95rem; }
        .video-grid {
            display: grid;
            grid-template-columns: repeat(auto-fill, minmax(300px, 1fr));
            gap: 24px;
        }
        .video-card {
            background: var(--bg-secondary);
            border-radius: 16px;
            overflow: hidden;
            transition: transform 0.2s, box-shadow 0.2s, border-color 0.2s;
            box-shadow: 0 4px 6px rgba(0, 0, 0, 0.3);
            border: 1px solid var(--border);
            cursor: pointer;
        }
        .video-card:hover {
            transform: translateY(-4px);
            box-shadow: 0 12px 24px rgba(0, 0, 0, 0.5);
            border-color: var(--accent);
        }
        .video-thumb {
            position: relative;
            padding-top: 56.25%;
            background: #000;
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
            transition: background 0.2s;
        }
        .play-overlay::after {
            content: "▶";
            color: white;
            font-size: 28px;
            margin-left: 4px;
        }
        .video-card:hover .play-overlay { background: var(--accent); }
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
            color: var(--text-secondary);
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
            padding: 10px;
        }
        .close-btn:hover { color: var(--accent); }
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
        .footer {
            margin-top: 40px;
            text-align: center;
            color: #52525b;
            font-size: 0.85rem;
        }
        @media (max-width: 600px) {
            body { padding: 12px; }
            h1 { font-size: 2rem; }
            .video-grid { grid-template-columns: 1fr; }
            .header { flex-direction: column; align-items: flex-start; }
            .controls { width: 100%; }
            .search-box { width: 100%; }
        }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <h1>🎥 Video Library</h1>
            <div class="controls">
                <input type="text" class="search-box" id="search" placeholder="🔍 Search videos..." onkeyup="filterVideos()">
                <select class="sort-select" id="sort" onchange="sortVideos()">
                    <option value="name">Sort by Name</option>
                    <option value="size">Sort by Size</option>
                    <option value="date">Sort by Date</option>
                </select>
            </div>
            <div class="stats"><span id="video-count">{video_count}</span> videos available</div>
        </div>
        <div class="video-grid" id="video-grid">{video_cards}</div>
        <div class="footer">✨ Connect to Wi‑Fi and start watching</div>
    </div>
    <div class="player-modal" id="player-modal">
        <div class="player-container">
            <button class="close-btn" id="close-player">&times;</button>
            <video id="main-video" controls autoplay playsinline></video>
            <div class="video-title-modal" id="modal-title"></div>
        </div>
    </div>
    <script>
        let videos = {video_data};
        
        function filterVideos() {
            const query = document.getElementById('search').value.toLowerCase();
            const filtered = videos.filter(v => v.name.toLowerCase().includes(query));
            renderGrid(filtered);
        }
        
        function sortVideos() {
            const sort = document.getElementById('sort').value;
            let sorted = [...videos];
            if (sort === 'name') sorted.sort((a, b) => a.name.localeCompare(b.name));
            else if (sort === 'size') sorted.sort((a, b) => b.size - a.size);
            else if (sort === 'date') sorted.sort((a, b) => b.date - a.date);
            renderGrid(sorted);
        }
        
        function renderGrid(videoList) {
            const grid = document.getElementById('video-grid');
            grid.innerHTML = videoList.map(v => `
                <div class="video-card" onclick="playVideo('${v.url}', '${v.name.replace(/'/g, "\\'")}')">
                    <div class="video-thumb">
                        <video src="${v.url}" preload="metadata" muted></video>
                        <div class="play-overlay"></div>
                    </div>
                    <div class="video-info">
                        <div class="video-title" title="${v.name}">${v.name}</div>
                        <div class="video-meta">
                            <span>${v.sizeStr}</span>
                            <span>▶ Play</span>
                        </div>
                    </div>
                </div>
            `).join('');
        }
        
        function playVideo(url, title) {
            const modal = document.getElementById('player-modal');
            const video = document.getElementById('main-video');
            document.getElementById('modal-title').textContent = title;
            video.src = url;
            modal.style.display = 'flex';
            video.play();
        }
        
        function closeModal() {
            const modal = document.getElementById('player-modal');
            const video = document.getElementById('main-video');
            modal.style.display = 'none';
            video.pause();
            video.src = '';
        }
        
        document.getElementById('close-player').onclick = closeModal;
        document.addEventListener('keydown', e => { if (e.key === 'Escape') closeModal(); });
        document.getElementById('player-modal').onclick = e => { if (e.target === this) closeModal(); };
    </script>
</body>
</html>
'''

def log_request(client_ip, request_line):
    timestamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    try:
        with open(LOG_FILE, "a") as f:
            f.write(f"{timestamp} | {client_ip} | {request_line}\n")
        print(f"{timestamp} | {client_ip} | {request_line}")
    except Exception as e:
        print(f"Log error: {e}")

def format_size(size_bytes):
    for unit in ['B', 'KB', 'MB', 'GB']:
        if size_bytes < 1024.0:
            return f"{size_bytes:.1f} {unit}"
        size_bytes /= 1024.0
    return f"{size_bytes:.1f} TB"

def scan_videos(video_dir):
    """Scan directory recursively for video files"""
    video_files = []
    video_dir_path = Path(video_dir)
    
    for ext in VIDEO_EXTENSIONS:
        for pattern in [f'*{ext}', f'*{ext.upper()}']:
            for f in video_dir_path.rglob(pattern):
                if f.is_file():
                    try:
                        stat = f.stat()
                        video_files.append({
                            'path': f,
                            'rel_path': f.relative_to(video_dir_path),
                            'name': f.name,
                            'size': stat.st_size,
                            'date': stat.st_mtime
                        })
                    except Exception:
                        continue
    
    # Remove duplicates (case-insensitive)
    seen = set()
    unique = []
    for v in video_files:
        key = v['name'].lower()
        if key not in seen:
            seen.add(key)
            unique.append(v)
    
    return unique

class GalleryHandler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=VIDEO_DIR, **kwargs)

    def log_message(self, format, *args):
        log_request(self.client_address[0], format % args)

    def do_GET(self):
        parsed_path = urllib.parse.urlparse(self.path)
        path = parsed_path.path
        
        if path == '/' or path == '':
            self.send_response(200)
            self.send_header('Content-type', 'text/html')
            self.end_headers()
            
            video_files = scan_videos(VIDEO_DIR)
            video_files.sort(key=lambda x: x['name'].lower())
            
            video_data = []
            cards_html = ""
            
            for vf in video_files:
                rel_str = str(vf['rel_path'])
                url_path = urllib.parse.quote(rel_str)
                size_str = format_size(vf['size'])
                
                video_data.append({
                    'url': url_path,
                    'name': vf['name'],
                    'size': vf['size'],
                    'sizeStr': size_str,
                    'date': vf['date']
                })
                
                cards_html += f'''
                <div class="video-card" onclick="playVideo('{url_path}', '{vf["name"].replace("'", "\\'")}')">
                    <div class="video-thumb">
                        <video src="{url_path}" preload="metadata" muted></video>
                        <div class="play-overlay"></div>
                    </div>
                    <div class="video-info">
                        <div class="video-title" title="{vf['name']}">{vf['name']}</div>
                        <div class="video-meta">
                            <span>{size_str}</span>
                            <span>▶ Play</span>
                        </div>
                    </div>
                </div>
                '''
            
            if not cards_html:
                cards_html = '''
                <div class="empty-state">
                    <h2>📭 No videos yet</h2>
                    <p>Add video files to the folder to get started.</p>
                </div>
                '''
            
            html = get_html_template().format(
                video_count=len(video_files),
                video_cards=cards_html,
                video_data=json.dumps(video_data)
            )
            self.wfile.write(html.encode())
            return
        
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
WorkingDirectory=$CONFIG_VIDEO_FOLDER
ExecStart=/usr/local/bin/video-gallery-server.py "$CONFIG_VIDEO_FOLDER"
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable video-hotspot-server.service
systemctl restart video-hotspot-server.service

print_status "Video gallery server running on port 8000"
