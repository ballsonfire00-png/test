#!/usr/bin/env python3
"""
Video Gallery Web Server Module
Serves a beautiful video gallery interface
"""

import http.server
import socketserver
import os
import sys
import urllib.parse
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
