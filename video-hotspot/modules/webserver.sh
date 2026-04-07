#!/bin/bash
# Module: Web Server for Video Gallery
# Can be used standalone or sourced by run.sh

PORT=${VIDEO_PORT:-8000}
LOG_FILE="/tmp/video-hotspot-server.log"

start_video_server() {
    local video_dir="$1"
    
    if [ -z "$video_dir" ]; then
        echo "Usage: start_video_server <video_directory>"
        return 1
    fi
    
    python3 "$(dirname "${BASH_SOURCE[0]}")/webserver.py" "$video_dir" &
    echo $!
}

stop_video_server() {
    local pid="$1"
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid"
        echo "Server stopped."
    fi
}

# If run directly, start the server
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    if [ -z "$1" ]; then
        echo "Usage: $0 <video_directory>"
        exit 1
    fi
    start_video_server "$1"
    wait
fi
