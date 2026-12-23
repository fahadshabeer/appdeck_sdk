package com.invosplit.appdeck_sdk;

import android.content.Context;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import java.io.File;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.cert.Certificate;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.PKCS8EncodedKeySpec;
import java.security.spec.X509EncodedKeySpec;
import java.util.HashMap;
import java.util.Map;

/**
 * The key pair of this installation. The private half is made inside Android's Keystore and can't be read out, not even by the app.
 * A few phones have a broken Keystore; those keep a key in the app's own private folder instead.
 */
final class InstallKey {
    private static final String STORE = "AndroidKeyStore";
    private static final String ALIAS = "appdeck_install_key";
    private static final String FILE = "appdeck_key";

    private final Context context;
    private PrivateKey secret;
    private ECPublicKey open;
    private boolean hardware;

    InstallKey(Context context) {
        this.context = context;
    }

    /** The public half. `reset` starts over; `software` skips the Keystore. */
    synchronized Map<String, Object> read(boolean reset, boolean software) throws Exception {
        if (reset) forget();
        if (secret == null && !loadSaved() && !(!software && makeInKeystore())) makeInFile();
        Map<String, Object> out = new HashMap<>();
        out.put("x", fixed(open.getW().getAffineX()));
        out.put("y", fixed(open.getW().getAffineY()));
        out.put("hardware", hardware);
        return out;
    }

    /** The signature in DER form, over the SHA-256 of the data. */
    synchronized byte[] sign(byte[] data) throws Exception {
        if (secret == null) read(false, false);
        Signature s = Signature.getInstance("SHA256withECDSA");
        s.initSign(secret);
        s.update(data);
        return s.sign();
    }

    private void forget() {
        secret = null;
        open = null;
        //noinspection ResultOfMethodCallIgnored
        file().delete();
        try {
            store().deleteEntry(ALIAS);
        } catch (Exception ignored) {
            // A Keystore that can't even delete is replaced by the file.
        }
    }

    private boolean loadSaved() {
        try {
            if (file().exists()) {
                String[] parts = new String(Files.read(file()), StandardCharsets.UTF_8).split("\n");
                KeyFactory f = KeyFactory.getInstance("EC");
                secret = f.generatePrivate(new PKCS8EncodedKeySpec(Base64.decode(parts[0], Base64.NO_WRAP)));
                open = (ECPublicKey) f.generatePublic(new X509EncodedKeySpec(Base64.decode(parts[1], Base64.NO_WRAP)));
                hardware = false;
                return true;
            }
            KeyStore store = store();
            Certificate c = store.getCertificate(ALIAS);
            PrivateKey k = (PrivateKey) store.getKey(ALIAS, null);
            if (c == null || k == null) return false;
            secret = k;
            open = (ECPublicKey) c.getPublicKey();
            hardware = true;
            return true;
        } catch (Exception e) {
            secret = null;
            return false;
        }
    }

    private boolean makeInKeystore() {
        try {
            KeyPairGenerator g = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, STORE);
            g.initialize(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN)
                    .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1"))
                    .setDigests(KeyProperties.DIGEST_SHA256)
                    .build());
            KeyPair pair = g.generateKeyPair();
            secret = pair.getPrivate();
            open = (ECPublicKey) pair.getPublic();
            hardware = true;
            sign(new byte[] {1});
            return true;
        } catch (Exception e) {
            forget();
            return false;
        }
    }

    private void makeInFile() throws Exception {
        KeyPairGenerator g = KeyPairGenerator.getInstance("EC");
        g.initialize(new ECGenParameterSpec("secp256r1"));
        KeyPair pair = g.generateKeyPair();
        String text = Base64.encodeToString(pair.getPrivate().getEncoded(), Base64.NO_WRAP) + "\n" + Base64.encodeToString(pair.getPublic().getEncoded(), Base64.NO_WRAP);
        Files.write(file(), text.getBytes(StandardCharsets.UTF_8));
        secret = pair.getPrivate();
        open = (ECPublicKey) pair.getPublic();
        hardware = false;
    }

    /** Never part of a backup, so a copied phone always gets its own key. */
    private File file() {
        return new File(context.getNoBackupFilesDir(), FILE);
    }

    private static KeyStore store() throws Exception {
        KeyStore s = KeyStore.getInstance(STORE);
        s.load(null);
        return s;
    }

    /** A coordinate is always 32 bytes, with zeros in front when the number is small. */
    private static byte[] fixed(BigInteger n) {
        byte[] raw = n.toByteArray();
        byte[] out = new byte[32];
        int length = Math.min(raw.length, 32);
        System.arraycopy(raw, raw.length - length, out, 32 - length, length);
        return out;
    }
}
