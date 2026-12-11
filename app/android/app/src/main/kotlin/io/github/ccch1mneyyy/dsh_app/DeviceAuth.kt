package io.github.ccch1mneyyy.dsh_app

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

/**
 * Device identity for the server's device login.
 *
 * [serial] is the hardware serial (Build.getSerial, targetSdk 28, granted by
 * `appops set <pkg> READ_DEVICE_IDENTIFIERS allow`). The server allowlists
 * serials, so an unknown pad cannot register.
 *
 * [attest] creates a fresh EC P-256 key inside AndroidKeyStore with the
 * server's one-time challenge, and returns its public key and certificate
 * chain. The chain's leaf carries the Key Attestation extension, which proves
 * the key lives in TEE/StrongBox and that the device is running locked,
 * verified boot. A pad that was rooted to fake its serial fails those checks.
 */
object DeviceAuth {
    private const val KEYSTORE = "AndroidKeyStore"

    /** Domain separation for the proof-of-possession signature. */
    private val SIGN_DOMAIN = "deepone-device-v1:".toByteArray(Charsets.UTF_8)

    fun serial(): String? {
        try {
            val value = Build.getSerial()
            if (!value.isNullOrEmpty() && value != Build.UNKNOWN) return value
        } catch (_: SecurityException) {
            // READ_DEVICE_IDENTIFIERS not granted.
        } catch (_: Throwable) {
        }
        // Some ROMs still expose ro.serialno to targetSdk 28 apps.
        try {
            val systemProperties = Class.forName("android.os.SystemProperties")
            val get = systemProperties.getMethod("get", String::class.java)
            val value = get.invoke(null, "ro.serialno") as? String
            if (!value.isNullOrEmpty()) return value
        } catch (_: Throwable) {
        }
        return null
    }

    fun hasKey(alias: String): Boolean {
        val keyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        return keyStore.containsAlias(alias)
    }

    /**
     * Signs a server nonce with an existing key (factory pre-bound or from an
     * earlier activation). Returns null when the alias is gone.
     */
    fun sign(alias: String, challengeBase64: String): Map<String, Any>? {
        val keyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        if (!keyStore.containsAlias(alias)) return null
        val challenge = Base64.decode(challengeBase64, Base64.NO_WRAP)
        val privateKey = keyStore.getKey(alias, null) as? PrivateKey ?: return null
        val signer = Signature.getInstance("SHA256withECDSA")
        signer.initSign(privateKey)
        signer.update(SIGN_DOMAIN)
        signer.update(challenge)
        val signature = Base64.encodeToString(signer.sign(), Base64.NO_WRAP)
        val leaf = keyStore.getCertificateChain(alias)?.firstOrNull()?.publicKey ?: return null
        return mapOf(
            "signature" to signature,
            "publicKey" to Base64.encodeToString(leaf.encoded, Base64.NO_WRAP),
        )
    }

    fun attest(alias: String, challengeBase64: String): Map<String, Any> {
        val challenge = Base64.decode(challengeBase64, Base64.NO_WRAP)
        require(challenge.isNotEmpty()) { "empty attestation challenge" }

        val keyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        // A key's attestation challenge is fixed at generation time, so a new
        // nonce always needs a new key.
        if (keyStore.containsAlias(alias)) keyStore.deleteEntry(alias)

        val generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, KEYSTORE)
        try {
            generator.initialize(buildSpec(alias, challenge, strongBox = true))
            generator.generateKeyPair()
        } catch (strongBoxError: Throwable) {
            // StrongBox is best effort; TEE still satisfies the server.
            if (keyStore.containsAlias(alias)) keyStore.deleteEntry(alias)
            generator.initialize(buildSpec(alias, challenge, strongBox = false))
            generator.generateKeyPair()
        }

        val chain = keyStore.getCertificateChain(alias) ?: error("no certificate chain")
        val leaf = chain.firstOrNull()?.publicKey ?: error("no leaf certificate")
        val privateKey = keyStore.getKey(alias, null) as? PrivateKey ?: error("no private key")
        val publicKey = Base64.encodeToString(leaf.encoded, Base64.NO_WRAP)
        val encodedChain = chain.map { Base64.encodeToString(it.encoded, Base64.NO_WRAP) }

        // Proof of possession: the server only registers callers that can sign
        // with the attested key, so a leaked certificate chain is not enough.
        val signer = Signature.getInstance("SHA256withECDSA")
        signer.initSign(privateKey)
        signer.update(SIGN_DOMAIN)
        signer.update(challenge)
        val signature = Base64.encodeToString(signer.sign(), Base64.NO_WRAP)

        return mapOf(
            "publicKey" to publicKey,
            "chain" to encodedChain,
            "signature" to signature,
        )
    }

    private fun buildSpec(alias: String, challenge: ByteArray, strongBox: Boolean): KeyGenParameterSpec {
        val builder = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setAttestationChallenge(challenge)
            .setUserAuthenticationRequired(false)
            .setInvalidatedByBiometricEnrollment(false)
        if (strongBox && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            builder.setIsStrongBoxBacked(true)
        }
        return builder.build()
    }
}
