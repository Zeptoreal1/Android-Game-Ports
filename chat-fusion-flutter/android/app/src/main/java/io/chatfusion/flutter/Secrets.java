package io.chatfusion.flutter;

import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import java.nio.charset.StandardCharsets;
import java.security.KeyStore;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * Secrets the app itself holds (the MCP pairing token, a Telegram bot token) are sealed with an
 * AES-GCM key that lives in the Android Keystore and never leaves it; only the ciphertext is in
 * SharedPreferences. ChatGPT's own sign-in stays in the WebView's cookie store: the app never
 * reads, copies or sends ChatGPT session tokens.
 */
final class Secrets {
    private static final String ALIAS = "chatfusion-secrets";
    private Secrets() { }

    private static SecretKey key() throws Exception {
        KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
        ks.load(null);
        if (ks.containsAlias(ALIAS)) return ((KeyStore.SecretKeyEntry) ks.getEntry(ALIAS, null)).getSecretKey();
        KeyGenerator g = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        g.init(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build());
        return g.generateKey();
    }

    static void put(SharedPreferences p, String name, String value) {
        try {
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.ENCRYPT_MODE, key());
            byte[] ct = c.doFinal(value.getBytes(StandardCharsets.UTF_8));
            p.edit().putString("sec." + name, Base64.encodeToString(c.getIV(), Base64.NO_WRAP) + ":" + Base64.encodeToString(ct, Base64.NO_WRAP))
                    .remove(name).apply();
        } catch (Exception e) {
            throw new IllegalStateException("Android Keystore is unavailable, so the secret was not saved: " + e.getMessage());
        }
    }

    /** The stored value, migrating an old plaintext preference into the Keystore on first read. */
    static String get(SharedPreferences p, String name) {
        String plain = p.getString(name, null);
        if (plain != null && !plain.isEmpty()) { put(p, name, plain); return plain; }
        String s = p.getString("sec." + name, null);
        if (s == null) return "";
        try {
            String[] parts = s.split(":", 2);
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(128, Base64.decode(parts[0], Base64.NO_WRAP)));
            return new String(c.doFinal(Base64.decode(parts[1], Base64.NO_WRAP)), StandardCharsets.UTF_8);
        } catch (Exception e) { return ""; }
    }
}
