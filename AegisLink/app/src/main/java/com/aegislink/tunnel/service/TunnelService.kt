package com.aegislink.tunnel.service

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Binder
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import com.aegislink.tunnel.R
import com.aegislink.tunnel.crypto.NoiseProtocol
import com.aegislink.tunnel.crypto.SecureKeyManager
import com.aegislink.tunnel.ui.MainActivity
import com.aegislink.tunnel.util.NatTraversal
import kotlinx.coroutines.*
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress

/**
 * TunnelService is the main foreground service that manages the tunnel connection.
 * It handles both Gateway Mode (home phone) and Client Mode (travel phone).
 * 
 * Features:
 * - Foreground service with persistent notification
 * - Partial WakeLock to keep CPU active
 * - Automatic reconnection on network changes
 * - UPnP/NAT-PMP for automatic port forwarding (Gateway mode)
 * - Noise Protocol encryption/decryption
 */
class TunnelService : Service() {
    
    companion object {
        private const val TAG = "TunnelService"
        private const val NOTIFICATION_ID = 1001
        private const val CHANNEL_ID = "aegis_tunnel_channel"
        private const val TUNNEL_PORT = 49152
        private const val KEEPALIVE_INTERVAL_MS = 25000L
    }
    
    enum class Mode {
        GATEWAY,    // Home phone - accepts incoming connections
        CLIENT,     // Travel phone - initiates connections
        STOPPED
    }
    
    private val binder = LocalBinder()
    private var currentMode = Mode.STOPPED
    private var isRunning = false
    
    private var udpSocket: DatagramSocket? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    
    private val serviceScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    
    // Configuration
    private var homePublicIP: String? = null
    private var homePort: Int = TUNNEL_PORT
    private var pskAlias: String? = null
    
    // NAT Traversal helper
    private lateinit var natTraversal: NatTraversal
    
    // Replay protection
    private val replayProtection = NoiseProtocol.ReplayProtection()
    
    inner class LocalBinder : Binder() {
        fun getService(): TunnelService = this@TunnelService
    }
    
    override fun onCreate() {
        super.onCreate()
        Log.d(TAG, "Service created")
        
        natTraversal = NatTraversal(this)
        createNotificationChannel()
        acquireWakeLock()
        registerNetworkCallback()
    }
    
    override fun onBind(intent: Intent?): IBinder {
        return binder
    }
    
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Log.d(TAG, "Service starting")
        
        when (intent?.action) {
            ACTION_START_GATEWAY -> startGatewayMode()
            ACTION_START_CLIENT -> startClientMode()
            ACTION_STOP -> stopTunnel()
        }
        
        return START_STICKY
    }
    
    override fun onDestroy() {
        Log.d(TAG, "Service destroying")
        stopTunnel()
        releaseWakeLock()
        unregisterNetworkCallback()
        serviceScope.cancel()
        super.onDestroy()
    }
    
    /**
     * Start in Gateway Mode (Home Phone)
     * - Opens UDP port for incoming connections
     * - Attempts UPnP port forwarding
     * - Waits for client connections
     */
    private fun startGatewayMode() {
        if (currentMode == Mode.GATEWAY) return
        
        Log.i(TAG, "Starting Gateway Mode")
        currentMode = Mode.GATEWAY
        
        serviceScope.launch {
            try {
                // Attempt UPnP port forwarding
                val upnpSuccess = natTraversal.setupPortForwarding(TUNNEL_PORT)
                
                if (!upnpSuccess) {
                    // UPnP failed - notify user to manually forward port
                    sendUpnpFailedNotification(TUNNEL_PORT)
                }
                
                // Bind to UDP port
                bindUdpSocket(TUNNEL_PORT)
                
                // Start listening for connections
                startForeground(NOTIFICATION_ID, createNotification("Gateway Mode Active"))
                isRunning = true
                
                launch {
                    listenForConnections()
                }
                
                Log.i(TAG, "Gateway Mode started successfully")
                
            } catch (e: Exception) {
                Log.e(TAG, "Error starting Gateway Mode", e)
                stopTunnel()
            }
        }
    }
    
    /**
     * Start in Client Mode (Travel Phone)
     * - Initiates connection to home gateway
     * - Performs Noise Protocol handshake
     * - Starts VPN service
     */
    private fun startClientMode() {
        if (currentMode == Mode.CLIENT) return
        
        Log.i(TAG, "Starting Client Mode")
        currentMode = Mode.CLIENT
        
        serviceScope.launch {
            try {
                // Resolve home IP (could be DDNS hostname)
                val gatewayIP = resolveGatewayIP(homePublicIP ?: "")
                
                if (gatewayIP == null) {
                    Log.e(TAG, "Failed to resolve gateway IP")
                    return@launch
                }
                
                // Create UDP socket with random port
                bindUdpSocket(0)
                
                // Start foreground notification
                startForeground(NOTIFICATION_ID, createNotification("Connecting to Gateway..."))
                isRunning = true
                
                // Initiate Noise Protocol handshake
                val handshakeSuccess = performHandshake(gatewayIP, homePort)
                
                if (handshakeSuccess) {
                    updateNotification("Connected to Gateway")
                    
                    // Start VPN service
                    val vpnIntent = Intent(this@TunnelService, com.aegislink.tunnel.tunnel.AegisVpnService::class.java).apply {
                        action = com.aegislink.tunnel.tunnel.AegisVpnService.ACTION_CONNECT
                    }
                    startService(vpnIntent)
                    
                    // Start packet processing
                    launch {
                        processTunnelPackets(gatewayIP, homePort)
                    }
                    
                    Log.i(TAG, "Client Mode connected successfully")
                } else {
                    Log.e(TAG, "Handshake failed")
                    stopTunnel()
                }
                
            } catch (e: Exception) {
                Log.e(TAG, "Error starting Client Mode", e)
                stopTunnel()
            }
        }
    }
    
    /**
     * Stop the tunnel and clean up resources
     */
    fun stopTunnel() {
        Log.i(TAG, "Stopping tunnel")
        isRunning = false
        currentMode = Mode.STOPPED
        
        serviceScope.launch {
            try {
                // Stop VPN if running
                try {
                    val vpnIntent = Intent(this@TunnelService, com.aegislink.tunnel.tunnel.AegisVpnService::class.java).apply {
                        action = com.aegislink.tunnel.tunnel.AegisVpnService.ACTION_DISCONNECT
                    }
                    startService(vpnIntent)
                } catch (e: Exception) {
                    // VPN may not be running
                }
                
                // Clear port forwarding (Gateway mode)
                if (natTraversal.hasPortForwarding()) {
                    natTraversal.removePortForwarding(TUNNEL_PORT)
                }
                
                // Close UDP socket
                udpSocket?.close()
                udpSocket = null
                
                // Reset replay protection
                replayProtection.reset()
                
                stopForeground(STOP_FOREGROUND_REMOVE)
                
                Log.i(TAG, "Tunnel stopped")
                
            } catch (e: Exception) {
                Log.e(TAG, "Error stopping tunnel", e)
            }
        }
    }
    
    /**
     * Bind UDP socket to specified port
     */
    private fun bindUdpSocket(port: Int) {
        udpSocket?.close()
        udpSocket = DatagramSocket(port).apply {
            soTimeout = 0 // Blocking
            reuseAddress = true
        }
        Log.d(TAG, "UDP socket bound to port $port")
    }
    
    /**
     * Gateway Mode: Listen for incoming client connections
     */
    private suspend fun listenForConnections() {
        withContext(Dispatchers.IO) {
            val buffer = ByteArray(65535)
            
            while (isRunning && currentMode == Mode.GATEWAY) {
                try {
                    val packet = DatagramPacket(buffer, buffer.size)
                    udpSocket?.receive(packet)
                    
                    val data = packet.data.copyOf(packet.length)
                    val senderAddress = packet.address
                    val senderPort = packet.port
                    
                    // Process incoming packet
                    handleIncomingPacket(data, senderAddress, senderPort)
                    
                } catch (e: Exception) {
                    if (isRunning) {
                        Log.e(TAG, "Error receiving packet", e)
                    }
                    delay(100)
                }
            }
        }
    }
    
    /**
     * Handle incoming packets (Gateway Mode)
     */
    private suspend fun handleIncomingPacket(data: ByteArray, address: InetAddress, port: Int) {
        // Check for handshake initiation
        // Decrypt using Noise Protocol
        // Verify replay protection
        // Route packet to local network
        
        // Placeholder for actual implementation
        Log.d(TAG, "Received ${data.size} bytes from $address:$port")
    }
    
    /**
     * Client Mode: Process tunnel packets
     */
    private suspend fun processTunnelPackets(gatewayIP: InetAddress, gatewayPort: Int) {
        withContext(Dispatchers.IO) {
            val buffer = ByteArray(65535)
            
            while (isRunning && currentMode == Mode.CLIENT) {
                try {
                    val packet = DatagramPacket(buffer, buffer.size)
                    udpSocket?.receive(packet)
                    
                    val data = packet.data.copyOf(packet.length)
                    
                    // Decrypt packet
                    // Verify replay protection
                    // Forward to VPN service
                    
                    delay(10)
                    
                } catch (e: Exception) {
                    if (isRunning) {
                        Log.e(TAG, "Error processing tunnel packet", e)
                    }
                    delay(100)
                }
            }
        }
    }
    
    /**
     * Perform Noise Protocol XX handshake
     */
    private suspend fun performHandshake(gatewayIP: InetAddress, gatewayPort: Int): Boolean {
        return withContext(Dispatchers.IO) {
            try {
                // Noise_XX Handshake Pattern:
                // <- s
                // ...
                // -> e, es
                // <- e, ee
                // -> s, se
                // <- se
                // -> encrypted payload
                
                // Generate ephemeral keypair
                val (ephemeralPriv, ephemeralPub) = NoiseProtocol.generateX25519KeyPair()
                
                // Send handshake initiation
                // Wait for response
                // Complete handshake
                
                // TODO: Implement full Noise Protocol handshake
                
                true // Placeholder
                
            } catch (e: Exception) {
                Log.e(TAG, "Handshake failed", e)
                false
            }
        }
    }
    
    /**
     * Resolve gateway IP address (supports DDNS hostnames)
     */
    private fun resolveGatewayIP(host: String): InetAddress? {
        return try {
            InetAddress.getByName(host)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to resolve gateway IP: $host", e)
            null
        }
    }
    
    /**
     * Create notification channel for foreground service
     */
    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                getString(R.string.channel_name),
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = getString(R.string.channel_description)
                setShowBadge(false)
            }
            
            val notificationManager = getSystemService(NotificationManager::class.java)
            notificationManager.createNotificationChannel(channel)
        }
    }
    
    /**
     * Create foreground service notification
     */
    private fun createNotification(statusText: String) = 
        NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(getString(R.string.notification_title))
            .setContentText(statusText)
            .setSmallIcon(R.drawable.ic_notification)
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(PendingIntent.getActivity(
                this,
                0,
                Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE
            ))
            .build()
    
    /**
     * Update notification text
     */
    private fun updateNotification(statusText: String) {
        val notificationManager = getSystemService(NotificationManager::class.java)
        notificationManager.notify(NOTIFICATION_ID, createNotification(statusText))
    }
    
    /**
     * Send notification when UPnP fails
     */
    private fun sendUpnpFailedNotification(port: Int) {
        // Show persistent notification or UI prompt
        Log.w(TAG, "UPnP failed - please manually forward UDP port $port")
    }
    
    /**
     * Acquire partial wake lock to keep CPU running
     */
    private fun acquireWakeLock() {
        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = powerManager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "AegisLink::TunnelWakeLock"
        ).apply {
            acquire(10*60*1000L /*10 minutes timeout*/)
        }
        Log.d(TAG, "WakeLock acquired")
    }
    
    /**
     * Release wake lock
     */
    private fun releaseWakeLock() {
        wakeLock?.let {
            if (it.isHeld) {
                it.release()
            }
        }
        wakeLock = null
        Log.d(TAG, "WakeLock released")
    }
    
    /**
     * Register network callback to handle network changes
     */
    private fun registerNetworkCallback() {
        val connectivityManager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        
        networkCallback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                Log.d(TAG, "Network available")
                // Could trigger reconnection if needed
            }
            
            override fun onLost(network: Network) {
                Log.d(TAG, "Network lost")
                // Handle network disconnection
            }
            
            override fun onCapabilitiesChanged(
                network: Network,
                networkCapabilities: NetworkCapabilities
            ) {
                // Detect network type change (WiFi <-> Cellular)
            }
        }
        
        val networkRequest = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        
        connectivityManager.registerNetworkCallback(networkRequest, networkCallback!!)
    }
    
    /**
     * Unregister network callback
     */
    private fun unregisterNetworkCallback() {
        networkCallback?.let {
            val connectivityManager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            try {
                connectivityManager.unregisterNetworkCallback(it)
            } catch (e: Exception) {
                // May throw if not registered
            }
        }
        networkCallback = null
    }
    
    /**
     * Set configuration for Client Mode
     */
    fun configureClient(ip: String, port: Int, pskAlias: String) {
        homePublicIP = ip
        homePort = port
        this.pskAlias = pskAlias
    }
    
    /**
     * Get current mode
     */
    fun getCurrentMode(): Mode = currentMode
    
    /**
     * Check if tunnel is running
     */
    fun isTunnelRunning(): Boolean = isRunning
    
    companion object {
        const val ACTION_START_GATEWAY = "com.aegislink.tunnel.START_GATEWAY"
        const val ACTION_START_CLIENT = "com.aegislink.tunnel.START_CLIENT"
        const val ACTION_STOP = "com.aegislink.tunnel.STOP"
    }
}
