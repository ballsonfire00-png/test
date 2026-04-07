# Video Hotspot - Portable Modular Edition

A portable, modular video hotspot solution that requires **no installation**. Just clone and run!

## 🚀 Quick Start

```bash
# Clone the repository
git clone <repository-url>
cd video-hotspot

# Run it (requires sudo)
sudo ./run.sh
```

That's it! The script will:
1. Auto-detect your WiFi interface
2. Install any missing dependencies
3. Create a WiFi hotspot
4. Start a beautiful video gallery web server
5. Let you share videos with anyone connected to the hotspot

## 📁 Project Structure

```
video-hotspot/
├── run.sh                 # Main entry point - just run this!
├── README.md              # This file
└── modules/               # Modular components
    ├── utils.sh           # Utility functions & dependency management
    ├── wifi.sh            # WiFi hotspot creation & management
    ├── firewall.sh        # Firewall configuration
    ├── webserver.sh       # Web server launcher
    └── webserver.py       # Python video gallery server
```

## ✨ Features

- **No Installation Required**: Runs directly from the cloned directory
- **Auto Dependency Resolution**: Automatically installs missing packages
- **Modular Design**: Each function in its own module for easy maintenance
- **Multi-Distro Support**: Works on Arch, Debian/Ubuntu, Fedora, and Alpine
- **Beautiful Web UI**: Modern, responsive video gallery interface
- **Temporary Firewall Rules**: No permanent system changes
- **Clean Shutdown**: Press Ctrl+C to stop everything cleanly

## 🔧 Usage

### Basic Usage

```bash
sudo ./run.sh
```

Follow the interactive prompts to:
- Set your hotspot SSID
- Configure password (or open network)
- Specify video folder location

### How It Works

1. **Dependency Check**: Automatically detects and installs required packages (`nmcli`, `iw`, `python3`, etc.)
2. **WiFi Setup**: Creates a hotspot using NetworkManager
3. **Web Server**: Starts a Python-based video gallery on port 8000
4. **Firewall**: Adds temporary rules to allow connections
5. **Cleanup**: Everything is cleaned up when you press Ctrl+C

## 📱 Connecting Devices

1. Connect to the WiFi hotspot (SSID shown after startup)
2. Open browser and go to: `http://10.42.0.1:8000`
3. Browse and play videos!

## 🎬 Adding Videos

Add video files to your specified folder (default: `~/Videos/Shared`):
- Supported formats: `.mp4`, `.webm`, `.mkv`, `.avi`, `.mov`, `.m4v`, `.ogv`, `.flv`
- Videos appear automatically - just refresh the page!

## 🛑 Stopping

Press `Ctrl+C` to:
- Stop the web server
- Remove temporary firewall rules
- Clean up temporary files

**Note**: The WiFi hotspot connection remains active. To remove it:
```bash
nmcli connection delete "YourSSID"
```

## 🔒 Security Notes

- **Password Protection**: Recommended for production use
- **Open Networks**: Anyone can connect - use only in trusted environments
- **Temporary Rules**: Firewall rules are not persistent (removed on reboot)

## 🐛 Troubleshooting

### No WiFi Interface Detected
```bash
# Check if WiFi is enabled
nmcli radio wifi

# Enable if disabled
nmcli radio wifi on
```

### AP Mode Not Supported
Some WiFi adapters don't support Access Point mode. Try:
```bash
iw list | grep -A 10 "Supported interface modes"
```
Look for `* AP` in the output.

### Port Already in Use
If port 8000 is busy, modify `modules/webserver.py`:
```python
PORT = 8080  # Change to available port
```

### Dependencies Fail to Install
Manually install required packages:
```bash
# Arch Linux
sudo pacman -S networkmanager iw python

# Debian/Ubuntu
sudo apt-get install network-manager wireless-tools python3

# Fedora
sudo dnf install NetworkManager iw python3
```

## 📝 Modules Reference

### utils.sh
- `check_root()` - Verify root access
- `check_dependencies()` - Auto-install missing packages
- `stop_conflicting_services()` - Stop hostapd, dnsmasq, etc.

### wifi.sh
- `detect_wifi_interface()` - Find available WiFi interface
- `check_ap_support()` - Verify AP mode capability
- `create_hotspot()` - Create WiFi hotspot
- `stop_hotspot()` - Remove hotspot

### firewall.sh
- `configure_firewall_temp()` - Add temporary firewall rules
- `remove_firewall_temp()` - Remove temporary rules

### webserver.py
Standalone Python server - can be run directly:
```bash
python3 modules/webserver.py /path/to/videos
```

## 🤝 Contributing

This project is designed to be simple and portable. Contributions welcome!

## 📄 License

MIT License - Feel free to use and modify!
