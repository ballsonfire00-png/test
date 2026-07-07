/**
 * AegisLink Noise Protocol Implementation
 * 
 * This file provides the native implementation of the Noise Protocol Framework
 * using X25519 for key exchange and ChaCha20-Poly1305 for encryption.
 * 
 * Uses OpenSSL/BoringSSL for cryptographic primitives.
 */

#include <jni.h>
#include <string>
#include <cstring>
#include <cstdlib>
#include <cstdint>

// Include OpenSSL headers for cryptographic operations
#include <openssl/evp.h>
#include <openssl/x25519.h>
#include <openssl/chacha.h>
#include <openssl/poly1305.h>
#include <openssl/hkdf.h>
#include <openssl/blake2.h>
#include <openssl/rand.h>

extern "C" {

/**
 * Generate X25519 key pair
 * Returns: jbyteArray containing [privateKey (32 bytes), publicKey (32 bytes)]
 */
JNIEXPORT jbyteArray JNICALL
Java_com_aegislink_tunnel_crypto_NoiseProtocol_generateX25519KeyPairNative(
    JNIEnv* env, jobject thiz) {
    
    // Allocate 64 bytes: 32 private + 32 public
    jbyteArray result = env->NewByteArray(64);
    if (result == nullptr) return nullptr;
    
    uint8_t private_key[32];
    uint8_t public_key[32];
    
    // Generate random private key
    if (RAND_bytes(private_key, 32) != 1) {
        return nullptr;
    }
    
    // Clamp private key for X25519
    private_key[0] &= 248;
    private_key[31] &= 127;
    private_key[31] |= 64;
    
    // Compute public key: public_key = base_point * private_key
    if (X25519(public_key, private_key, X25519_base_point()) != 1) {
        return nullptr;
    }
    
    // Copy keys to result array
    jbyte keys[64];
    memcpy(keys, private_key, 32);
    memcpy(keys + 32, public_key, 32);
    
    env->SetByteArrayRegion(result, 0, 64, keys);
    return result;
}

/**
 * Perform X25519 Diffie-Hellman key exchange
 * @param privateKey Local private key (32 bytes)
 * @param publicKey Remote public key (32 bytes)
 * @return Shared secret (32 bytes)
 */
JNIEXPORT jbyteArray JNICALL
Java_com_aegislink_tunnel_crypto_NoiseProtocol_x25519DHNative(
    JNIEnv* env, jobject thiz,
    jbyteArray privateKey, jbyteArray publicKey) {
    
    jbyteArray result = env->NewByteArray(32);
    if (result == nullptr) return nullptr;
    
    jbyte* priv = env->GetByteArrayElements(privateKey, nullptr);
    jbyte* pub = env->GetByteArrayElements(publicKey, nullptr);
    
    if (priv == nullptr || pub == nullptr) {
        if (priv) env->ReleaseByteArrayElements(privateKey, priv, JNI_ABORT);
        if (pub) env->ReleaseByteArrayElements(publicKey, pub, JNI_ABORT);
        return nullptr;
    }
    
    // Perform X25519 key exchange
    uint8_t shared_secret[32];
    if (X25519(shared_secret, reinterpret_cast<uint8_t*>(priv), 
               reinterpret_cast<uint8_t*>(pub)) != 1) {
        env->ReleaseByteArrayElements(privateKey, priv, JNI_ABORT);
        env->ReleaseByteArrayElements(publicKey, pub, JNI_ABORT);
        env->DeleteLocalRef(result);
        return nullptr;
    }
    
    env->ReleaseByteArrayElements(privateKey, priv, JNI_ABORT);
    env->ReleaseByteArrayElements(publicKey, pub, JNI_ABORT);
    
    env->SetByteArrayRegion(result, 0, 32, reinterpret_cast<jbyte*>(shared_secret));
    return result;
}

/**
 * ChaCha20-Poly1305 encryption
 * @param key Encryption key (32 bytes)
 * @param nonce Nonce (12 bytes)
 * @param ad Additional data (authenticated but not encrypted)
 * @param plaintext Data to encrypt
 * @return Ciphertext with Poly1305 tag appended
 */
JNIEXPORT jbyteArray JNICALL
Java_com_aegislink_tunnel_crypto_NoiseProtocol_chaCha20Poly1305EncryptNative(
    JNIEnv* env, jobject thiz,
    jbyteArray key, jbyteArray nonce, jbyteArray ad, jbyteArray plaintext) {
    
    jsize plainLen = env->GetArrayLength(plaintext);
    jsize adLen = env->GetArrayLength(ad);
    
    // Output: ciphertext (same length as plaintext) + 16 byte tag
    jsize outputLen = plainLen + 16;
    jbyteArray result = env->NewByteArray(outputLen);
    if (result == nullptr) return nullptr;
    
    jbyte* keyPtr = env->GetByteArrayElements(key, nullptr);
    jbyte* noncePtr = env->GetByteArrayElements(nonce, nullptr);
    jbyte* adPtr = env->GetByteArrayElements(ad, nullptr);
    jbyte* plain = env->GetByteArrayElements(plaintext, nullptr);
    
    if (keyPtr == nullptr || noncePtr == nullptr || plain == nullptr) {
        if (keyPtr) env->ReleaseByteArrayElements(key, keyPtr, JNI_ABORT);
        if (noncePtr) env->ReleaseByteArrayElements(nonce, noncePtr, JNI_ABORT);
        if (adPtr) env->ReleaseByteArrayElements(ad, adPtr, JNI_ABORT);
        if (plain) env->ReleaseByteArrayElements(plaintext, plain, JNI_ABORT);
        env->DeleteLocalRef(result);
        return nullptr;
    }
    
    // Encrypt using ChaCha20
    uint8_t* ciphertext = new uint8_t[plainLen];
    CRYPTO_chacha_20(ciphertext, reinterpret_cast<uint8_t*>(plain), plainLen,
                     reinterpret_cast<uint8_t*>(keyPtr),
                     reinterpret_cast<uint8_t*>(noncePtr), 0);
    
    // Compute Poly1305 tag over AD || ciphertext
    uint8_t poly1305_key[32];
    memset(poly1305_key, 0, 32);
    CRYPTO_chacha_20(poly1305_key, poly1305_key, 32,
                     reinterpret_cast<uint8_t*>(keyPtr),
                     reinterpret_cast<uint8_t*>(noncePtr), 0);
    
    poly1305_state state;
    CRYPTO_poly1305_init(&state, poly1305_key);
    
    // Add AD length padding if AD is present
    if (adLen > 0) {
        CRYPTO_poly1305_update(&state, reinterpret_cast<uint8_t*>(adPtr), adLen);
        // Pad to 16-byte boundary
        size_t pad_len = (16 - (adLen % 16)) % 16;
        uint8_t padding[16] = {0};
        CRYPTO_poly1305_update(&state, padding, pad_len);
    }
    
    // Add ciphertext
    CRYPTO_poly1305_update(&state, ciphertext, plainLen);
    // Pad to 16-byte boundary
    size_t cipher_pad_len = (16 - (plainLen % 16)) % 16;
    uint8_t cipher_padding[16] = {0};
    CRYPTO_poly1305_update(&state, cipher_padding, cipher_pad_len);
    
    // Add lengths
    uint64_t ad_len_bytes = static_cast<uint64_t>(adLen);
    uint64_t cipher_len_bytes = static_cast<uint64_t>(plainLen);
    CRYPTO_poly1305_update(&state, reinterpret_cast<uint8_t*>(&ad_len_bytes), 8);
    CRYPTO_poly1305_update(&state, reinterpret_cast<uint8_t*>(&cipher_len_bytes), 8);
    
    uint8_t tag[16];
    CRYPTO_poly1305_finish(&state, tag);
    
    // Copy ciphertext and tag to result
    env->SetByteArrayRegion(result, 0, plainLen, reinterpret_cast<jbyte*>(ciphertext));
    env->SetByteArrayRegion(result, plainLen, 16, reinterpret_cast<jbyte*>(tag));
    
    delete[] ciphertext;
    env->ReleaseByteArrayElements(key, keyPtr, JNI_ABORT);
    env->ReleaseByteArrayElements(nonce, noncePtr, JNI_ABORT);
    env->ReleaseByteArrayElements(ad, adPtr, JNI_ABORT);
    env->ReleaseByteArrayElements(plaintext, plain, JNI_ABORT);
    
    return result;
}

/**
 * ChaCha20-Poly1305 decryption
 * @param key Decryption key (32 bytes)
 * @param nonce Nonce (12 bytes)
 * @param ad Additional data
 * @param ciphertext Ciphertext with tag appended
 * @return Plaintext if authentication succeeds, null otherwise
 */
JNIEXPORT jbyteArray JNICALL
Java_com_aegislink_tunnel_crypto_NoiseProtocol_chaCha20Poly1305DecryptNative(
    JNIEnv* env, jobject thiz,
    jbyteArray key, jbyteArray nonce, jbyteArray ad, jbyteArray ciphertext) {
    
    jsize cipherLen = env->GetArrayLength(ciphertext);
    if (cipherLen < 16) return nullptr; // Need at least a tag
    
    jsize plainLen = cipherLen - 16;
    jbyteArray result = env->NewByteArray(plainLen);
    if (result == nullptr) return nullptr;
    
    jbyte* keyPtr = env->GetByteArrayElements(key, nullptr);
    jbyte* noncePtr = env->GetByteArrayElements(nonce, nullptr);
    jbyte* adPtr = env->GetByteArrayElements(ad, nullptr);
    jbyte* cipherWithTag = env->GetByteArrayElements(ciphertext, nullptr);
    
    if (keyPtr == nullptr || noncePtr == nullptr || cipherWithTag == nullptr) {
        if (keyPtr) env->ReleaseByteArrayElements(key, keyPtr, JNI_ABORT);
        if (noncePtr) env->ReleaseByteArrayElements(nonce, noncePtr, JNI_ABORT);
        if (adPtr) env->ReleaseByteArrayElements(ad, adPtr, JNI_ABORT);
        if (cipherWithTag) env->ReleaseByteArrayElements(ciphertext, cipherWithTag, JNI_ABORT);
        env->DeleteLocalRef(result);
        return nullptr;
    }
    
    jsize adLen = env->GetArrayLength(ad);
    
    // Extract ciphertext and tag
    uint8_t* ciphertext_only = new uint8_t[plainLen];
    memcpy(ciphertext_only, cipherWithTag, plainLen);
    
    uint8_t provided_tag[16];
    memcpy(provided_tag, cipherWithTag + plainLen, 16);
    
    // Compute expected Poly1305 tag
    uint8_t poly1305_key[32];
    memset(poly1305_key, 0, 32);
    CRYPTO_chacha_20(poly1305_key, poly1305_key, 32,
                     reinterpret_cast<uint8_t*>(keyPtr),
                     reinterpret_cast<uint8_t*>(noncePtr), 0);
    
    poly1305_state state;
    CRYPTO_poly1305_init(&state, poly1305_key);
    
    // Add AD
    if (adLen > 0) {
        CRYPTO_poly1305_update(&state, reinterpret_cast<uint8_t*>(adPtr), adLen);
        size_t pad_len = (16 - (adLen % 16)) % 16;
        uint8_t padding[16] = {0};
        CRYPTO_poly1305_update(&state, padding, pad_len);
    }
    
    // Add ciphertext
    CRYPTO_poly1305_update(&state, ciphertext_only, plainLen);
    size_t cipher_pad_len = (16 - (plainLen % 16)) % 16;
    uint8_t cipher_padding[16] = {0};
    CRYPTO_poly1305_update(&state, cipher_padding, cipher_pad_len);
    
    // Add lengths
    uint64_t ad_len_bytes = static_cast<uint64_t>(adLen);
    uint64_t cipher_len_bytes = static_cast<uint64_t>(plainLen);
    CRYPTO_poly1305_update(&state, reinterpret_cast<uint8_t*>(&ad_len_bytes), 8);
    CRYPTO_poly1305_update(&state, reinterpret_cast<uint8_t*>(&cipher_len_bytes), 8);
    
    uint8_t computed_tag[16];
    CRYPTO_poly1305_finish(&state, computed_tag);
    
    // Verify tag in constant time
    if (CRYPTO_memcmp(computed_tag, provided_tag, 16) != 0) {
        // Authentication failed
        delete[] ciphertext_only;
        env->ReleaseByteArrayElements(key, keyPtr, JNI_ABORT);
        env->ReleaseByteArrayElements(nonce, noncePtr, JNI_ABORT);
        env->ReleaseByteArrayElements(ad, adPtr, JNI_ABORT);
        env->ReleaseByteArrayElements(ciphertext, cipherWithTag, JNI_ABORT);
        env->DeleteLocalRef(result);
        return nullptr;
    }
    
    // Decrypt using ChaCha20
    uint8_t* plaintext = new uint8_t[plainLen];
    CRYPTO_chacha_20(plaintext, ciphertext_only, plainLen,
                     reinterpret_cast<uint8_t*>(keyPtr),
                     reinterpret_cast<uint8_t*>(noncePtr), 0);
    
    env->SetByteArrayRegion(result, 0, plainLen, reinterpret_cast<jbyte*>(plaintext));
    
    delete[] ciphertext_only;
    delete[] plaintext;
    env->ReleaseByteArrayElements(key, keyPtr, JNI_ABORT);
    env->ReleaseByteArrayElements(nonce, noncePtr, JNI_ABORT);
    env->ReleaseByteArrayElements(ad, adPtr, JNI_ABORT);
    env->ReleaseByteArrayElements(ciphertext, cipherWithTag, JNI_ABORT);
    
    return result;
}

/**
 * HKDF-SHA256 key derivation
 * @param salt Salt value
 * @param ikm Input key material
 * @param info Context/application-specific info
 * @param length Desired output length
 * @return Derived key
 */
JNIEXPORT jbyteArray JNICALL
Java_com_aegislink_tunnel_crypto_NoiseProtocol_hkdfSHA256Native(
    JNIEnv* env, jobject thiz,
    jbyteArray salt, jbyteArray ikm, jbyteArray info, jint length) {
    
    jbyteArray result = env->NewByteArray(length);
    if (result == nullptr) return nullptr;
    
    jbyte* saltPtr = env->GetByteArrayElements(salt, nullptr);
    jbyte* ikmPtr = env->GetByteArrayElements(ikm, nullptr);
    jbyte* infoPtr = env->GetByteArrayElements(info, nullptr);
    
    if (saltPtr == nullptr || ikmPtr == nullptr || infoPtr == nullptr) {
        if (saltPtr) env->ReleaseByteArrayElements(salt, saltPtr, JNI_ABORT);
        if (ikmPtr) env->ReleaseByteArrayElements(ikm, ikmPtr, JNI_ABORT);
        if (infoPtr) env->ReleaseByteArrayElements(info, infoPtr, JNI_ABORT);
        env->DeleteLocalRef(result);
        return nullptr;
    }
    
    jsize saltLen = env->GetArrayLength(salt);
    jsize ikmLen = env->GetArrayLength(ikm);
    jsize infoLen = env->GetArrayLength(info);
    
    uint8_t* output = new uint8_t[length];
    
    // Use OpenSSL's HKDF implementation
    int ret = HKDF(output, length, EVP_sha256(),
                   reinterpret_cast<uint8_t*>(ikmPtr), ikmLen,
                   reinterpret_cast<uint8_t*>(saltPtr), saltLen,
                   reinterpret_cast<uint8_t*>(infoPtr), infoLen);
    
    env->ReleaseByteArrayElements(salt, saltPtr, JNI_ABORT);
    env->ReleaseByteArrayElements(ikm, ikmPtr, JNI_ABORT);
    env->ReleaseByteArrayElements(info, infoPtr, JNI_ABORT);
    
    if (ret != 1) {
        delete[] output;
        env->DeleteLocalRef(result);
        return nullptr;
    }
    
    env->SetByteArrayRegion(result, 0, length, reinterpret_cast<jbyte*>(output));
    delete[] output;
    
    return result;
}

/**
 * BLAKE2s hash function (256-bit output)
 * @param data Input data
 * @return Hash digest (32 bytes)
 */
JNIEXPORT jbyteArray JNICALL
Java_com_aegislink_tunnel_crypto_NoiseProtocol_blake2sNative(
    JNIEnv* env, jobject thiz, jbyteArray data) {
    
    jbyteArray result = env->NewByteArray(32);
    if (result == nullptr) return nullptr;
    
    jbyte* dataPtr = env->GetByteArrayElements(data, nullptr);
    if (dataPtr == nullptr) {
        env->DeleteLocalRef(result);
        return nullptr;
    }
    
    jsize dataLen = env->GetArrayLength(data);
    
    uint8_t hash[32];
    
    // Use OpenSSL's BLAKE2s implementation
    if (EVP_Digest(dataPtr, dataLen, hash, nullptr, EVP_blake2s256(), nullptr) != 1) {
        env->ReleaseByteArrayElements(data, dataPtr, JNI_ABORT);
        env->DeleteLocalRef(result);
        return nullptr;
    }
    
    env->ReleaseByteArrayElements(data, dataPtr, JNI_ABORT);
    env->SetByteArrayRegion(result, 0, 32, reinterpret_cast<jbyte*>(hash));
    
    return result;
}

/**
 * Initialize the cryptographic library
 * Should be called once at application startup
 */
JNIEXPORT jint JNICALL
Java_com_aegislink_tunnel_crypto_NoiseProtocol_initCryptoNative(
    JNIEnv* env, jobject thiz) {
    
    // OpenSSL is automatically initialized when loaded
    // No explicit initialization needed for BoringSSL/Conscrypt
    
    return 0; // Success
}

} // extern "C"
