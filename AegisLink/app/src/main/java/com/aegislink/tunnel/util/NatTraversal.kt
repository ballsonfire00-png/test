package com.aegislink.tunnel.util

import android.content.Context
import android.util.Log
import org.bitlet.weupnp.model.PortMappingEntry
import org.bitlet.weupnp.UPnPService

/**
 * NatTraversal handles automatic port forwarding using UPnP/IGD protocol.
 * This enables the "zero-setup" requirement by automatically configuring
 * the home router to forward the tunnel port.
 */
class NatTraversal(private val context: Context) {
    
    companion object {
        private const val TAG = "NatTraversal"
        private const val DISCOVERY_TIMEOUT_MS = 3000
        private const val LEASE_DURATION_SECONDS = 0 // Infinite lease
    }
    
    private var upnpService: UPnPService? = null
    private var gatewayDevice: org.bitlet.weupnp.GatewayDevice? = null
    private var hasForwarding = false
    
    /**
     * Discover UPnP-enabled gateway device on the network
     */
    private fun discoverGateway(): Boolean {
        return try {
            upnpService = UPnPService()
            
            // Discover gateway devices
            val discovered = upnpService!!.discover(DISCOVERY_TIMEOUT_MS)
            
            if (discovered && upnpService!!.gatewayDevices.isNotEmpty()) {
                gatewayDevice = upnpService!!.gatewayDevices[0]
                Log.i(TAG, "Found gateway: ${gatewayDevice?.friendlyName}")
                true
            } else {
                Log.w(TAG, "No UPnP gateway found")
                false
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error discovering gateway", e)
            false
        }
    }
    
    /**
     * Setup port forwarding for the tunnel
     * @param internalPort The port on the local device
     * @return true if successful, false if UPnP failed (manual forwarding needed)
     */
    fun setupPortForwarding(internalPort: Int): Boolean {
        if (hasForwarding) return true
        
        // Try to discover gateway
        if (!discoverGateway()) {
            return false
        }
        
        return try {
            val externalPort = internalPort
            val internalAddress = getLocalIPAddress()
            
            // Check if port is already forwarded
            if (isPortAlreadyForwarded(internalPort)) {
                Log.i(TAG, "Port $internalPort already forwarded")
                hasForwarding = true
                return true
            }
            
            // Add port mapping
            val success = gatewayDevice?.addPortMapping(
                externalPort,
                internalPort,
                internalAddress,
                "UDP",
                LEASE_DURATION_SECONDS,
                "AegisLink Tunnel",
                ""
            ) ?: false
            
            if (success) {
                Log.i(TAG, "Successfully forwarded port $internalPort -> $internalAddress:$internalPort")
                hasForwarding = true
                true
            } else {
                Log.e(TAG, "Failed to add port mapping")
                false
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error setting up port forwarding", e)
            false
        }
    }
    
    /**
     * Remove port forwarding when stopping the service
     */
    fun removePortForwarding(internalPort: Int): Boolean {
        if (!hasForwarding) return true
        
        return try {
            if (gatewayDevice != null) {
                val success = gatewayDevice?.deletePortMapping(
                    internalPort,
                    "UDP",
                    ""
                ) ?: false
                
                if (success) {
                    Log.i(TAG, "Removed port forwarding for $internalPort")
                    hasForwarding = false
                    true
                } else {
                    Log.w(TAG, "Failed to remove port forwarding")
                    false
                }
            } else {
                true
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error removing port forwarding", e)
            false
        }
    }
    
    /**
     * Check if we have active port forwarding
     */
    fun hasPortForwarding(): Boolean = hasForwarding
    
    /**
     * Get the external IP address from the gateway
     */
    fun getExternalIP(): String? {
        return try {
            if (gatewayDevice == null && !discoverGateway()) {
                return null
            }
            gatewayDevice?.externalIPAddress
        } catch (e: Exception) {
            Log.e(TAG, "Error getting external IP", e)
            null
        }
    }
    
    /**
     * Get the local IP address of this device
     */
    private fun getLocalIPAddress(): String {
        // Get local IP from network interfaces
        try {
            val interfaces = java.net.NetworkInterface.getNetworkInterfaces()
            while (interfaces.hasMoreElements()) {
                val intf = interfaces.nextElement()
                val addresses = intf.inetAddresses
                while (addresses.hasMoreElements()) {
                    val addr = addresses.nextElement()
                    if (!addr.isLoopbackAddress && addr is java.net.InetAddress4Address) {
                        return addr.hostAddress ?: ""
                    }
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error getting local IP", e)
        }
        return "127.0.0.1"
    }
    
    /**
     * Check if a port is already forwarded
     */
    private fun isPortAlreadyForwarded(port: Int): Boolean {
        return try {
            val mappings = mutableListOf<PortMappingEntry>()
            gatewayDevice?.listPortMappings(mappings)
            mappings.any { 
                it.externalPort == port && 
                it.protocol == "UDP" &&
                it.description.contains("AegisLink")
            }
        } catch (e: Exception) {
            false
        }
    }
    
    /**
     * Clean up resources
     */
    fun destroy() {
        if (hasForwarding) {
            removePortForwarding(49152)
        }
        upnpService = null
        gatewayDevice = null
    }
}
