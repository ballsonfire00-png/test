package com.aegislink.tunnel.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.view.View
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.lifecycle.lifecycleScope
import com.aegislink.tunnel.R
import com.aegislink.tunnel.databinding.ActivityMainBinding
import com.aegislink.tunnel.service.TunnelService
import com.aegislink.tunnel.util.SecurityUtils
import kotlinx.coroutines.launch

/**
 * MainActivity provides the user interface for AegisLink.
 * Users can select Gateway Mode (home phone) or Client Mode (travel phone),
 * configure settings, and manage the tunnel connection.
 */
class MainActivity : AppCompatActivity() {
    
    private lateinit var binding: ActivityMainBinding
    private var tunnelService: TunnelService? = null
    private var isBound = false
    
    // Permission request launcher
    private val permissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { permissions ->
        val allGranted = permissions.all { it.value }
        if (allGranted) {
            proceedWithAction()
        } else {
            showToast("Permissions required for AegisLink to function")
        }
    }
    
    // VPN permission launcher
    private val vpnPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        if (result.resultCode == RESULT_OK) {
            startTunnel()
        } else {
            showToast("VPN permission required")
        }
    }
    
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        binding = ActivityMainBinding.inflate(layoutInflater)
        setContentView(binding.root)
        
        setupUI()
        checkPermissions()
    }
    
    override fun onStart() {
        super.onStart()
        // Bind to service
        Intent(this, TunnelService::class.java).also { intent ->
            bindService(intent, serviceConnection, Context.BIND_AUTO_CREATE)
        }
    }
    
    override fun onStop() {
        super.onStop()
        if (isBound) {
            unbindService(serviceConnection)
            isBound = false
        }
    }
    
    private val serviceConnection = object : android.content.ServiceConnection {
        override fun onServiceConnected(name: android.content.ComponentName?, service: android.os.IBinder?) {
            val binder = service as TunnelService.LocalBinder
            tunnelService = binder.getService()
            isBound = true
            updateUI()
        }
        
        override fun onServiceDisconnected(name: android.content.ComponentName?) {
            tunnelService = null
            isBound = false
        }
    }
    
    private fun setupUI() {
        // Mode selection
        binding.radioGroupMode.setOnCheckedChangeListener { _, checkedId ->
            when (checkedId) {
                R.id.radioButtonGateway -> {
                    updateModeUI(true)
                }
                R.id.radioButtonClient -> {
                    updateModeUI(false)
                }
            }
        }
        
        // Connect/Disconnect button
        binding.buttonConnect.setOnClickListener {
            if (tunnelService?.isTunnelRunning() == true) {
                stopTunnel()
            } else {
                startTunnel()
            }
        }
        
        // QR Code button (for Client mode - generate keys)
        binding.buttonQRCode.setOnClickListener {
            showQRCodeDialog()
        }
        
        // Battery optimization prompt
        binding.buttonBatteryOptimization.setOnClickListener {
            requestBatteryOptimizationExemption()
        }
    }
    
    private fun updateModeUI(isGateway: Boolean) {
        if (isGateway) {
            binding.layoutClientConfig.visibility = View.GONE
            binding.layoutGatewayInfo.visibility = View.VISIBLE
            
            // Check for root
            if (SecurityUtils.isRooted()) {
                binding.textRootWarning.visibility = View.VISIBLE
                binding.buttonConnect.isEnabled = false
            } else {
                binding.textRootWarning.visibility = View.GONE
                binding.buttonConnect.isEnabled = true
            }
        } else {
            binding.layoutClientConfig.visibility = View.VISIBLE
            binding.layoutGatewayInfo.visibility = View.GONE
            binding.buttonConnect.isEnabled = true
        }
    }
    
    private fun checkPermissions() {
        val requiredPermissions = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            arrayOf(
                Manifest.permission.POST_NOTIFICATIONS,
                Manifest.permission.CAMERA
            )
        } else {
            arrayOf(
                Manifest.permission.CAMERA
            )
        }
        
        val missingPermissions = requiredPermissions.filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        
        if (missingPermissions.isNotEmpty()) {
            permissionLauncher.launch(missingPermissions.toTypedArray())
        }
    }
    
    private fun proceedWithAction() {
        // Continue with selected action
    }
    
    private fun startTunnel() {
        val isGateway = binding.radioButtonGateway.isChecked
        
        if (!isGateway) {
            // Client mode needs VPN permission
            val vpnIntent = VpnService.prepare(this)
            if (vpnIntent != null) {
                vpnPermissionLauncher.launch(vpnIntent)
                return
            }
        }
        
        // Check battery optimization
        if (!isBatteryOptimizationDisabled()) {
            showBatteryOptimizationPrompt()
        }
        
        lifecycleScope.launch {
            try {
                val serviceIntent = Intent(this@MainActivity, TunnelService::class.java).apply {
                    action = if (isGateway) {
                        TunnelService.ACTION_START_GATEWAY
                    } else {
                        TunnelService.ACTION_START_CLIENT
                    }
                    
                    // Add client config if needed
                    if (!isGateway) {
                        putExtra("gateway_ip", binding.editTextHomeIP.text.toString())
                        putExtra("gateway_port", binding.editTextPort.text.toString().toIntOrNull() ?: 49152)
                    }
                }
                
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(serviceIntent)
                } else {
                    startService(serviceIntent)
                }
                
                updateUI()
                
            } catch (e: Exception) {
                showToast("Error starting tunnel: ${e.message}")
            }
        }
    }
    
    private fun stopTunnel() {
        lifecycleScope.launch {
            try {
                val serviceIntent = Intent(this@MainActivity, TunnelService::class.java).apply {
                    action = TunnelService.ACTION_STOP
                }
                startService(serviceIntent)
                updateUI()
            } catch (e: Exception) {
                showToast("Error stopping tunnel: ${e.message}")
            }
        }
    }
    
    private fun updateUI() {
        val isRunning = tunnelService?.isTunnelRunning() == false
        
        binding.buttonConnect.text = if (isRunning) {
            getString(R.string.connect)
        } else {
            getString(R.string.disconnect)
        }
        
        binding.textStatus.text = if (isRunning) {
            getString(R.string.status_disconnected)
        } else {
            getString(R.string.status_connected)
        }
    }
    
    private fun showQRCodeDialog() {
        // Generate PSK and display QR code
        AlertDialog.Builder(this)
            .setTitle(R.string.generate_qr)
            .setMessage("QR code generation will be implemented with ZXing library")
            .setPositiveButton("OK", null)
            .show()
    }
    
    private fun isBatteryOptimizationDisabled(): Boolean {
        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        return powerManager.isIgnoringBatteryOptimizations(packageName)
    }
    
    private fun showBatteryOptimizationPrompt() {
        AlertDialog.Builder(this)
            .setTitle("Battery Optimization")
            .setMessage(R.string.battery_optimization_prompt)
            .setPositiveButton("Disable") { _, _ ->
                requestBatteryOptimizationExemption()
            }
            .setNegativeButton("Later", null)
            .show()
    }
    
    private fun requestBatteryOptimizationExemption() {
        val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
            data = android.net.Uri.parse("package:$packageName")
        }
        try {
            startActivity(intent)
        } catch (e: Exception) {
            // May not be available on all devices
        }
    }
    
    private fun showToast(message: String) {
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
    }
}
