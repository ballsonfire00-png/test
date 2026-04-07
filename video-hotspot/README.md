# Video Hotspot - Modular WiFi Hotspot with Video Sharing

A **modular, maintainable** WiFi hotspot setup script that creates a beautiful video sharing web interface.

## 🏗️ Architecture

```
video-hotspot/
├── video-hotspot          # Main entry point
├── lib/
│   ├── colors.sh          # Color definitions & printing utilities
│   ├── utils.sh           # Common functions (validation, parsing, etc.)
│   ├── config.sh          # Configuration management
│   ├── install-packages.sh # Multi-distro package installation
│   ├── setup-wifi.sh      # WiFi hotspot configuration
│   ├── setup-nodogsplash.sh # Captive portal setup
│   ├── setup-web-server.sh # Video gallery server setup
│   ├── setup-firewall.sh  # Firewall configuration
│   └── create-tools.sh    # Management tools creation
├── web/                   # (Optional) Custom web assets
└── tools/                 # (Optional) Additional utilities
```

## ✨ Features

- **Modular Design** - Each function in its own script for easy maintenance
- **Multi-Distro Support** - Works on Arch, Debian/Ubuntu, Fedora, and Alpine
- **CLI Arguments** - Automate setup: `sudo ./video-hotspot -s MySSID -p Password123`
- **Interactive Mode** - Guided setup when run without arguments
- **Beautiful Web UI** - Search, sort, responsive design with video thumbnails
- **Management Tools** - `hotspot-monitor`, `hotspot-restart`, `hotspot-uninstall`
- **Configuration Persistence** - Settings saved to `/etc/video-hotspot/config.conf`

## 🚀 Quick Start

### Interactive Setup
```bash
cd /workspace/video-hotspot
sudo ./video-hotspot
```

### Automated Setup
```bash
sudo ./video-hotspot --ssid MyHotspot --password SecurePass123 --folder /path/to/videos
```

### Options
```
-s, --ssid SSID          Hotspot network name (default: VideoShare)
-p, --password PASS      Hotspot password (min 8 characters)
-f, --folder PATH        Path to video folder (default: ~/Videos/Shared)
-n, --no-password        Create open network without password
-i, --interface IFACE    WiFi interface (auto-detected if not specified)
-h, --help               Show help message
```

## 🛠️ Management Commands

After installation, use these commands anywhere:

```bash
# View connected devices and video activity
sudo hotspot-monitor

# Restart all hotspot services
sudo hotspot-restart

# Completely remove Video Hotspot
sudo hotspot-uninstall
```

## 📁 Adding Videos

Simply copy video files to your configured video folder:
```bash
cp /path/to/video.mp4 ~/Videos/Shared/
```

The web gallery automatically detects new videos. Supported formats: `.mp4`, `.webm`, `.mkv`, `.avi`, `.mov`, `.m4v`, `.ogv`, `.flv`

## 🌐 Accessing the Gallery

1. Connect to the WiFi hotspot (SSID: `VideoShare` or your custom name)
2. Open any browser - you'll be redirected to the captive portal
3. Click to authenticate, then visit `http://10.42.0.1:8000/`

## 🔧 Modifying Components

Each module is independent:

- **Change web UI?** Edit `lib/setup-web-server.sh`
- **Add packages?** Edit `lib/install-packages.sh`
- **Modify firewall rules?** Edit `lib/setup-firewall.sh`
- **Adjust hotspot settings?** Edit `lib/setup-wifi.sh`

## 📝 Logs

- Setup log: `/var/log/video-hotspot-setup.log`
- Server access log: `/var/log/video-hotspot-server.log`

## 🗑️ Uninstallation

```bash
sudo hotspot-uninstall
```

This removes all components except WiFi connections (remove those manually with `nmcli connection delete <name>`).

## 📄 License

MIT License - Feel free to modify and distribute!
