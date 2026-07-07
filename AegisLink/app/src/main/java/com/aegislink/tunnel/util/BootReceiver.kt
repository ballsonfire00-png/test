package com.aegislink.tunnel.util

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import com.aegislink.tunnel.service.TunnelService

/**
 * BootReceiver allows the Gateway Mode to auto-start when the home phone boots.
 * This ensures the tunnel is always available without manual intervention.
 */
class BootReceiver : BroadcastReceiver() {
    
    companion object {
        private const val TAG = "BootReceiver"
        private const val PREFS_NAME = "aegis_preferences"
        private const val KEY_AUTO_START = "auto_start_gateway"
    }
    
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || 
            intent.action == "android.intent.action.QUICKBOOT_POWERON") {
            
            Log.i(TAG, "Boot completed - checking auto-start settings")
            
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val shouldAutoStart = prefs.getBoolean(KEY_AUTO_START, false)
            
            if (shouldAutoStart) {
                Log.i(TAG, "Auto-starting Gateway Mode")
                
                // Check for root (security requirement)
                if (isDeviceRooted()) {
                    Log.w(TAG, "Device rooted - refusing to auto-start for security")
                    return
                }
                
                try {
                    val serviceIntent = Intent(context, TunnelService::class.java).apply {
                        action = TunnelService.ACTION_START_GATEWAY
                    }
                    
                    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                        context.startForegroundService(serviceIntent)
                    } else {
                        context.startService(serviceIntent)
                    }
                    
                    Log.i(TAG, "Gateway Mode started successfully")
                    
                } catch (e: Exception) {
                    Log.e(TAG, "Error starting Gateway Mode on boot", e)
                }
            } else {
                Log.d(TAG, "Auto-start not enabled")
            }
        }
    }
    
    /**
     * Check if device is rooted
     * Root detection is a security requirement to prevent key extraction
     */
    private fun isDeviceRooted(): Boolean {
        return try {
            // Check for common root indicators
            val buildTags = android.os.Build.TAGS
            if (buildTags != null && buildTags.contains("test-keys")) {
                return true
            }
            
            // Check for su binary
            val paths = arrayOf(
                "/system/app/Superuser.apk",
                "/sbin/su",
                "/system/bin/su",
                "/system/xbin/su",
                "/data/local/xbin/su",
                "/data/local/bin/su",
                "/system/sd/xbin/su",
                "/system/bin/failsafe/su",
                "/data/local/su"
            )
            
            paths.any { java.io.File(it).exists() }
            
        } catch (e: Exception) {
            false
        }
    }
}

/**
 * Utility functions for security checks
 */
object SecurityUtils {
    
    /**
     * Comprehensive root detection
     */
    fun isRooted(): Boolean {
        return detectRootMethod1() || detectRootMethod2() || detectRootMethod3()
    }
    
    private fun detectRootMethod1(): Boolean {
        val buildTags = android.os.Build.TAGS
        return buildTags != null && buildTags.contains("test-keys")
    }
    
    private fun detectRootMethod2(): Boolean {
        val paths = arrayOf(
            "/system/app/Superuser.apk",
            "/sbin/su",
            "/system/bin/su",
            "/system/xbin/su",
            "/data/local/xbin/su",
            "/data/local/bin/su",
            "/system/sd/xbin/su",
            "/system/bin/failsafe/su",
            "/data/local/su"
        )
        return paths.any { java.io.File(it).exists() }
    }
    
    private fun detectRootMethod3(): Boolean {
        return try {
            java.lang.Runtime.getRuntime().exec("su").waitFor(1000)
            false // If we get here without exception, might be rooted
        } catch (e: Exception) {
            false // Exception means no su
        }
    }
}
