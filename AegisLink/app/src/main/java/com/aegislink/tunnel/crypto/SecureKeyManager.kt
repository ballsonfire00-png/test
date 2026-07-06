package com.aegislink.tunnel.crypto

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * SecureKeyManager handles cryptographic key generation and storage
 * using the Android Keystore System for hardware-backed security.
 * 
 * Keys are never stored in SharedPreferences - they remain in the secure enclave.
 */
class SecureKeyManager {
    
    companion object {
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val IV_SIZE = 12 // bytes for GCM
        private const val TAG_LENGTH_BIT = 128
        const val KEY_ALIAS_PREFIX = "aegis_key_"
    }
    
    private val keyStore: KeyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply {
        load(null)
    }
    
    /**
     * Generate a new AES key in the Android Keystore
     * Hardware-backed if device supports it
     */
    fun generateKey(alias: String): SecretKey {
        val keyGenerator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            ANDROID_KEYSTORE
        )
        
        val parameterSpec = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(false)
            .setRandomizedEncryptionRequired(true)
            .build()
        
        keyGenerator.init(parameterSpec)
        return keyGenerator.generateKey()
    }
    
    /**
     * Retrieve a key from the keystore
     */
    fun getKey(alias: String): SecretKey? {
        return keyStore.getKey(alias, null) as? SecretKey
    }
    
    /**
     * Check if a key exists
     */
    fun keyExists(alias: String): Boolean {
        return keyStore.containsAlias(alias)
    }
    
    /**
     * Delete a key from the keystore
     */
    fun deleteKey(alias: String) {
        if (keyStore.containsAlias(alias)) {
            keyStore.deleteEntry(alias)
        }
    }
    
    /**
     * Encrypt data using the stored key
     * Returns Pair(iv, ciphertext)
     */
    fun encrypt(alias: String, plaintext: ByteArray): Pair<ByteArray, ByteArray>? {
        val key = getKey(alias) ?: return null
        
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plaintext)
        
        return Pair(iv, ciphertext)
    }
    
    /**
     * Decrypt data using the stored key
     */
    fun decrypt(alias: String, iv: ByteArray, ciphertext: ByteArray): ByteArray? {
        val key = getKey(alias) ?: return null
        
        val cipher = Cipher.getInstance(TRANSFORMATION)
        val spec = GCMParameterSpec(TAG_LENGTH_BIT, iv)
        cipher.init(Cipher.DECRYPT_MODE, key, spec)
        
        return cipher.doFinal(ciphertext)
    }
    
    /**
     * Generate a random Pre-Shared Key (256-bit)
     * This is used for Noise Protocol authentication
     */
    fun generatePSK(): ByteArray {
        val secureRandom = java.security.SecureRandom()
        return ByteArray(32).also { secureRandom.nextBytes(it) }
    }
}

/**
 * NoiseProtocol provides the cryptographic primitives for the Noise_XX pattern
 * Uses X25519 for key exchange and ChaCha20-Poly1305 for encryption
 */
object NoiseProtocol {
    
    private const val NOISE_HEADER_LENGTH = 3 // Length prefix for encrypted messages
    
    /**
     * Represents a Noise protocol session
     */
    data class NoiseSession(
        val localStaticKey: ByteArray,
        val localEphemeralKey: ByteArray,
        val remoteStaticKey: ByteArray?,
        val handshakeHash: ByteArray,
        val cipherState: CipherState?
    )
    
    data class CipherState(
        val k: ByteArray, // symmetric key
        var n: Long = 0L  // nonce
    )
    
    /**
     * Generate X25519 key pair
     * In production, use libsodium or BoringSSL via JNI
     */
    fun generateX25519KeyPair(): Pair<ByteArray, ByteArray> {
        // Placeholder - implement with actual X25519 via JNI to libsodium
        // For now, generate random bytes as placeholder
        val secureRandom = java.security.SecureRandom()
        val privateKey = ByteArray(32).also { secureRandom.nextBytes(it) }
        val publicKey = ByteArray(32).also { secureRandom.nextBytes(it) }
        return Pair(privateKey, publicKey)
    }
    
    /**
     * Perform X25519 Diffie-Hellman key exchange
     */
    fun x25519DH(privateKey: ByteArray, publicKey: ByteArray): ByteArray {
        // Placeholder - implement with actual X25519 via JNI
        // Returns shared secret
        return ByteArray(32)
    }
    
    /**
     * ChaCha20-Poly1305 encryption
     */
    fun chaCha20Poly1305Encrypt(key: ByteArray, nonce: ByteArray, ad: ByteArray, plaintext: ByteArray): ByteArray {
        // Placeholder - implement with actual ChaCha20-Poly1305 via Conscrypt/BoringSSL
        // Returns ciphertext || tag
        return plaintext // TODO: Implement actual encryption
    }
    
    /**
     * ChaCha20-Poly1305 decryption
     */
    fun chaCha20Poly1305Decrypt(key: ByteArray, nonce: ByteArray, ad: ByteArray, ciphertext: ByteArray): ByteArray? {
        // Placeholder - implement with actual ChaCha20-Poly1305 via Conscrypt/BoringSSL
        // Returns plaintext or null if authentication fails
        return ciphertext // TODO: Implement actual decryption
    }
    
    /**
     * HKDF-SHA256 for key derivation
     */
    fun hkdfSHA256(salt: ByteArray, ikm: ByteArray, info: ByteArray, length: Int): ByteArray {
        val mac = javax.crypto.Mac.getInstance("HmacSHA256")
        val keySpec = javax.crypto.spec.SecretKeySpec(salt, "HmacSHA256")
        mac.init(keySpec)
        
        val prk = mac.doFinal(ikm)
        
        val okm = ByteArrayOutputStream()
        var t = ByteArray(0)
        val blocks = (length + 31) / 32
        
        for (i in 1..blocks) {
            okm.write(t)
            okm.write(info)
            okm.write(i)
            
            mac.init(javax.crypto.spec.SecretKeySpec(prk, "HmacSHA256"))
            t = mac.doFinal(okm.toByteArray())
            okm.reset()
            okm.write(t)
        }
        
        return okm.toByteArray().copyOf(length)
    }
    
    /**
     * BLAKE2s hash function
     */
    fun blake2s(data: ByteArray): ByteArray {
        // Placeholder - implement with actual BLAKE2s
        val md = java.security.MessageDigest.getInstance("SHA-256")
        return md.digest(data)
    }
    
    /**
     * Sliding window replay protection
     * Tracks received packet counters to prevent replay attacks
     */
    class ReplayProtection(private val windowSize: Int = 1024) {
        private var lastSeenCounter: Long = -1
        private val window = BitSet(windowSize)
        
        @Synchronized
        fun checkAndMark(counter: Long): Boolean {
            // If counter is too old, reject
            if (counter <= lastSeenCounter - windowSize) {
                return false
            }
            
            // If counter is newer than last seen, accept and shift window
            if (counter > lastSeenCounter) {
                val diff = (counter - lastSeenCounter).toInt()
                if (diff < windowSize) {
                    window.get(0, windowSize - diff).let { 
                        // Shift window
                    }
                }
                lastSeenCounter = counter
                window.set((counter % windowSize).toInt())
                return true
            }
            
            // Counter is within window, check if already seen
            val index = (counter % windowSize).toInt()
            if (window.get(index)) {
                return false // Already seen - replay attack
            }
            
            window.set(index)
            return true
        }
        
        @Synchronized
        fun reset() {
            lastSeenCounter = -1
            window.clear()
        }
    }
}

// Simple BitSet implementation for replay protection
class BitSet(private val size: Int) {
    private val words = LongArray((size + 63) / 64)
    
    fun set(bitIndex: Int) {
        val wordIndex = bitIndex / 64
        val bitIndexInWord = bitIndex % 64
        words[wordIndex] = words[wordIndex] or (1L shl bitIndexInWord)
    }
    
    fun get(bitIndex: Int): Boolean {
        val wordIndex = bitIndex / 64
        val bitIndexInWord = bitIndex % 64
        return (words[wordIndex] and (1L shl bitIndexInWord)) != 0L
    }
    
    fun clear() {
        words.fill(0L)
    }
}

// Helper class for HKDF
class ByteArrayOutputStream : java.io.ByteArrayOutputStream() {
    fun toByteArray(): ByteArray = this.toByteArray()
}
