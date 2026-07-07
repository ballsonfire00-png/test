# AegisLink - Security-Hardened Android Tunneling Application

## Overview

AegisLink is a custom, security-hardened Android tunneling application designed for:
- **Single user** operation
- **Two Android devices** (one stationary at home, one traveling)
- **Zero ongoing setup** requirement

## Architecture

### Single APK Dual-Mode Design
The application operates in two modes from a single APK:

1. **Gateway Mode** (Home Phone)
   - Runs as a persistent foreground service
   - Accepts incoming UDP connections on port 49152
   - Uses UPnP/IGD for automatic port forwarding
   - Routes decrypted traffic to local network

2. **Client Mode** (Travel Phone)
   - Creates a VPN interface using VpnService
   - Initiates secure connection to home gateway
   - Implements kill switch and DNS leak protection
   - Encrypts all traffic via Noise Protocol

### Key Features

#### NAT Traversal
- **Primary**: Automatic UPnP port forwarding
- **Fallback**: One-time manual port forward prompt

#### Security Hardening
- **Noise Protocol Framework** (Noise_XX pattern)
- **X25519** key exchange
- **ChaCha20-Poly1305** encryption
- **BLAKE2s** hashing
- **Replay protection** with sliding window
- **Android Keystore** for hardware-backed key storage
- **Root detection** to prevent key extraction

#### Battery Optimization
- Foreground service with persistent notification
- Partial WakeLock for CPU wakefulness
- Network callback for reconnection on network changes
- Boot receiver for auto-start (Gateway mode)

## Project Structure

```
app/src/main/
├── java/com/aegislink/tunnel/
│   ├── crypto/
│   │   └── SecureKeyManager.kt      # Key management & Noise Protocol
│   ├── service/
│   │   └── TunnelService.kt         # Main tunnel service
│   ├── tunnel/
│   │   └── AegisVpnService.kt       # VPN interface implementation
│   ├── ui/
│   │   └── MainActivity.kt          # User interface
│   └── util/
│       ├── NatTraversal.kt          # UPnP port forwarding
│       └── BootReceiver.kt          # Auto-start on boot
├── cpp/                              # NDK native code (for Noise Protocol)
└── res/                              # Android resources
```

## Build Instructions

### Prerequisites
- Android Studio Arctic Fox or later
- Android SDK 34
- NDK r25 or later
- Kotlin 1.9+

### Building
1. Open project in Android Studio
2. Sync Gradle files
3. Build → Build Bundle(s) / APK(s) → Build APK(s)

### Installation
1. Install APK on both devices
2. On travel phone (Client): Generate PSK and display QR code
3. On home phone (Gateway): Scan QR code to pair
4. Configure Gateway mode on home phone
5. Start Gateway service on home phone
6. Connect from Client mode when traveling

## Configuration

### Gateway Mode (Home Phone)
- Automatically attempts UPnP port forwarding on port 49152
- If UPnP fails, prompts for manual port forward
- Can auto-start on boot (configurable)
- Requires battery optimization exemption

### Client Mode (Travel Phone)
- Enter home public IP or DDNS hostname
- Port number (default: 49152)
- Scans QR code from Gateway for pairing
- Requires VPN permission

## Security Considerations

1. **Never store keys in SharedPreferences** - All keys use Android Keystore
2. **Enable battery optimization exemption** - Required for reliable operation
3. **Root detection enabled** - Gateway mode disabled on rooted devices
4. **Minimal permissions** - Only essential permissions requested
5. **Code obfuscation** - R8/ProGuard enabled for release builds

## Threat Model Mitigations

| Threat | Mitigation |
|--------|------------|
| ISP Snooping | Full traffic encryption via Noise Protocol |
| MITM Attacks | X25519 mutual authentication |
| Replay Attacks | Sliding window packet counter |
| Device Theft | Hardware-backed Keystore |
| Router Compromise | End-to-end encryption |
| Battery Drain | Foreground service + WakeLock |

## Dependencies

- AndroidX Core, AppCompat, Material Design
- ZXing (QR Code generation/scanning)
- weupnp (UPnP port forwarding)
- Conscrypt (BoringSSL for cryptography)
- Kotlin Coroutines

## License

This project is provided as-is for personal use.
