package qa.com.elements.customer;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;

import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.Arrays;
import java.util.Base64;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** One token for authenticated revocation after process death. Serial worker only. */
final class BoothTokenStore {
    private static final String PROVIDER = "AndroidKeyStore";
    private static final String ALIAS = "elements.booth.fcm.v1";
    private static final String CIPHER = "AES/GCM/NoPadding";
    private static final int IV_SIZE = 12;

    private BoothTokenStore() {}

    private static SharedPreferences storage(Context context) {
        return context.getSharedPreferences("booth_token_v1", Context.MODE_PRIVATE);
    }

    private static KeyStore store() throws Exception {
        KeyStore store = KeyStore.getInstance(PROVIDER);
        store.load(null);
        return store;
    }

    private static SecretKey encryptionKey() throws Exception {
        SecretKey key = (SecretKey) store().getKey(ALIAS, null);
        if (key != null) return key;
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER);
        generator.init(new KeyGenParameterSpec.Builder(ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setKeySize(256)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build());
        return generator.generateKey();
    }

    private static boolean validScope(String scope) {
        return scope != null && scope.matches("[A-Za-z0-9_-]{43}");
    }

    private static boolean validToken(String token) {
        return token != null && token.matches("[A-Za-z0-9_:-]{32,1024}");
    }

    static boolean save(Context context, String scope, String token) {
        if (!validScope(scope) || !validToken(token)) return false;
        byte[] plain = token.getBytes(StandardCharsets.US_ASCII);
        try {
            Cipher cipher = Cipher.getInstance(CIPHER);
            cipher.init(Cipher.ENCRYPT_MODE, encryptionKey());
            cipher.updateAAD(scope.getBytes(StandardCharsets.US_ASCII));
            byte[] iv = cipher.getIV();
            if (iv == null || iv.length != IV_SIZE) return false;
            byte[] encrypted = cipher.doFinal(plain);
            byte[] record = Arrays.copyOf(iv, IV_SIZE + encrypted.length);
            System.arraycopy(encrypted, 0, record, IV_SIZE, encrypted.length);
            // Commit before the worker sends a binding that it may need to revoke.
            return storage(context).edit().putString("sealed", Base64.getEncoder().encodeToString(record)).commit();
        } catch (Exception unavailable) {
            return false;
        } finally {
            Arrays.fill(plain, (byte) 0);
        }
    }

    static String read(Context context, String scope) {
        if (!validScope(scope)) return "";
        byte[] plain = null;
        try {
            String value = storage(context).getString("sealed", "");
            if (value == null || value.isEmpty() || value.length() > 1404) return "";
            byte[] record = Base64.getDecoder().decode(value);
            if (record.length < IV_SIZE + 16 + 32 || record.length > IV_SIZE + 16 + 1024) return "";
            SecretKey key = (SecretKey) store().getKey(ALIAS, null);
            if (key == null) return "";
            Cipher cipher = Cipher.getInstance(CIPHER);
            cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, record, 0, IV_SIZE));
            cipher.updateAAD(scope.getBytes(StandardCharsets.US_ASCII));
            plain = cipher.doFinal(record, IV_SIZE, record.length - IV_SIZE);
            String token = new String(plain, StandardCharsets.US_ASCII);
            return validToken(token) ? token : "";
        } catch (Exception unavailableOrWrongScope) {
            return "";
        } finally {
            if (plain != null) Arrays.fill(plain, (byte) 0);
        }
    }

    static void clear(Context context) {
        // Attempt both erasures even if one storage provider is unavailable.
        try { store().deleteEntry(ALIAS); } catch (Exception ignored) {}
        try { storage(context).edit().clear().apply(); } catch (RuntimeException ignored) {}
    }
}
