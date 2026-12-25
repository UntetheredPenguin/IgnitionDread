package com.orbitals.share;

import android.app.Activity;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageInfo;
import android.content.pm.PackageInstaller;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import android.util.Base64;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.KeyFactory;
import java.security.MessageDigest;
import java.security.spec.X509EncodedKeySpec;
import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import org.json.JSONObject;

/** The update button: asks the project's release page for a newer ExoLink, only when it is pressed. update.json is signed and checked before it is read; the app file must have the size and
 *  checksum named there, opens only with the key of an ExoLink that was made with a game file (assets/update.txt), and must be this app, signed like this one. Android's installer does the rest. */
final class Updater {
    interface Say { void say(String title, String text); }
    private static final String BASE = "https://github.com/UntetheredPenguin/IgnitionDread/releases", MAGIC = "EXOU1\n", TARGET = "exolink-android", DONE = "com.orbitals.share.UPDATE";
    private static final String PUBLIC = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEXR7i+rM8IJ04OQ9LnAjIcokyFu5wX6WFKTDJyIgsEdAaqdVCcx686voi8whMueoHF+ryBiATC3VAiCiAwhGIgw==";
    private static final String BAD = "The update could not be verified and was not installed.", NET = "The release page could not be reached. Please check your internet connection and try again.";
    private static final class Stop extends Exception { Stop(String s) { super(s); } }
    private static volatile boolean busy;

    /** assets/update.txt: the key of the update files; in test builds also base=<address> and pub=<key>. A copy built from the source alone has none and shows no button */
    private static String conf(Context c, String name) {
        try (InputStream in = c.getAssets().open("update.txt")) {
            for (String l : new String(all(in, 4096), StandardCharsets.UTF_8).split("\n")) if (l.startsWith(name + "=")) return l.substring(name.length() + 1).trim();
        } catch (Exception e) { /* not in this copy */ }
        return null;
    }
    static boolean available(Context c) { return conf(c, "key") != null; }
    static String version(Context c) { try { return c.getPackageManager().getPackageInfo(c.getPackageName(), 0).versionName; } catch (PackageManager.NameNotFoundException e) { return "0"; } }

    /** Looks for a newer version. found gets {version, notes}; otherwise say tells the result */
    static void check(Activity a, Say say, java.util.function.Consumer<String[]> found) {
        run(a, say, () -> { JSONObject j = info(a); String v = j.getString("version"), n = j.optString("notes");
            a.runOnUiThread(() -> { if (newer(v, version(a))) found.accept(new String[]{v, n}); else say.say("Up to date", "You have the latest version, " + version(a) + "."); }); });
    }

    static void install(Activity a, Say say) {
        if (!a.getPackageManager().canRequestPackageInstalls()) {
            say.say("One permission first", "Android asks once whether ExoLink may install updates. Allow it on the next page, come back and press Update again.");
            a.getWindow().getDecorView().postDelayed(() -> { try { a.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + a.getPackageName()))); }
                catch (Exception e) { say.say("Permission", "Please allow ExoLink to install apps in Android's settings, then press Update again."); } }, 2500);
            return;
        }
        run(a, say, () -> {
            a.runOnUiThread(() -> say.say("Downloading", "The update is being downloaded."));
            JSONObject j = info(a); String v = j.getString("version"); JSONObject fs = j.optJSONObject("files"), f = fs == null ? null : fs.optJSONObject(TARGET);
            if (!newer(v, version(a))) throw new Stop("You have the latest version.");
            if (j.optInt("format") != 1 || f == null) throw new Stop("This version cannot be installed from here. Please download it from the release page.");
            String name = f.optString("name"); int size = f.optInt("size");
            if (!name.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,99}") || size < 1 || size > 100 << 20) throw new Stop(BAD);
            byte[] b = get(a, "/download/v" + v + "/" + name, size), apk;
            StringBuilder hex = new StringBuilder(); for (byte x : MessageDigest.getInstance("SHA-256").digest(b)) hex.append(String.format("%02x", x));
            if (b.length != size || !hex.toString().equalsIgnoreCase(f.optString("sha256"))) throw new Stop(BAD);
            try { apk = open(b, conf(a, "key")); } catch (Exception e) { throw new Stop(BAD); }
            File file = new File(a.getCacheDir(), "update.apk");
            try {
                try (OutputStream o = new FileOutputStream(file)) { o.write(apk); }
                same(a, file); hand(a, say, apk);
            } finally { if (!file.delete()) file.deleteOnExit(); }
        });
    }

    private interface Job { void go() throws Exception; }
    private static void run(Activity a, Say say, Job j) {
        if (busy) return; busy = true;
        new Thread(() -> { String t = null;
            try { j.go(); } catch (Stop e) { t = e.getMessage(); } catch (IOException e) { t = NET; } catch (Exception e) { t = BAD; } finally { busy = false; }
            final String s = t; if (s != null) a.runOnUiThread(() -> { if (!a.isDestroyed()) say.say("Update", s); }); }, "update").start();
    }

    private static JSONObject info(Context c) throws Exception {
        byte[] b = get(c, "/latest/download/update.json", 64 << 10), s = get(c, "/latest/download/update.json.sig", 1024);
        String pub = conf(c, "pub"); boolean ok;
        try { java.security.Signature g = java.security.Signature.getInstance("SHA256withECDSA");
            g.initVerify(KeyFactory.getInstance("EC").generatePublic(new X509EncodedKeySpec(Base64.decode(pub != null ? pub : PUBLIC, Base64.DEFAULT)))); g.update(b);
            ok = g.verify(Base64.decode(new String(s, StandardCharsets.US_ASCII).trim(), Base64.DEFAULT)); } catch (Exception e) { ok = false; }
        if (!ok) throw new Stop(BAD);
        JSONObject j = new JSONObject(new String(b, StandardCharsets.UTF_8)); if (!j.getString("version").matches("\\d{1,4}(\\.\\d{1,4}){1,3}")) throw new Stop(BAD);
        return j;
    }

    static boolean newer(String a, String b) {
        String[] x = a.split("\\."), y = b.split("\\.");
        for (int i = 0; i < Math.max(x.length, y.length); i++) { int p = num(x, i), q = num(y, i); if (p != q) return p > q; }
        return false;
    }
    private static int num(String[] x, int i) { try { return i < x.length ? Integer.parseInt(x[i]) : 0; } catch (NumberFormatException e) { return 0; } }

    private static byte[] open(byte[] b, String key) throws Exception {
        byte[] m = MAGIC.getBytes(StandardCharsets.US_ASCII), k = new byte[32]; if (key.length() != 64 || b.length < m.length + 28 || !Arrays.equals(Arrays.copyOf(b, m.length), m)) throw new Stop(BAD);
        for (int i = 0; i < 32; i++) k[i] = (byte) Integer.parseInt(key.substring(2 * i, 2 * i + 2), 16);
        Cipher c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.DECRYPT_MODE, new SecretKeySpec(k, "AES"), new GCMParameterSpec(128, b, m.length, 12)); c.updateAAD((MAGIC + TARGET).getBytes(StandardCharsets.US_ASCII));
        return c.doFinal(b, m.length + 12, b.length - m.length - 12);
    }

    @SuppressWarnings("deprecation")
    private static Signature[] signers(PackageManager pm, File f, String pkg) throws Exception {
        if (Build.VERSION.SDK_INT >= 28) { PackageInfo p = f != null ? pm.getPackageArchiveInfo(f.getPath(), PackageManager.GET_SIGNING_CERTIFICATES) : pm.getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES);
            return p == null || !p.packageName.equals(pkg) || p.signingInfo == null ? null : p.signingInfo.getApkContentsSigners(); }
        PackageInfo p = f != null ? pm.getPackageArchiveInfo(f.getPath(), PackageManager.GET_SIGNATURES) : pm.getPackageInfo(pkg, PackageManager.GET_SIGNATURES);
        return p == null || !p.packageName.equals(pkg) ? null : p.signatures;
    }
    private static void same(Context c, File f) throws Exception {
        Signature[] a = signers(c.getPackageManager(), f, c.getPackageName()), b = signers(c.getPackageManager(), null, c.getPackageName());
        if (a == null || b == null || a.length == 0) throw new Stop(BAD);
        if (!Arrays.equals(a, b)) throw new Stop("This ExoLink was made with a different key, so Android does not accept the update. Please uninstall it once and install the new version.");
    }

    private static void hand(Activity a, Say say, byte[] apk) throws Exception {
        PackageInstaller in = a.getPackageManager().getPackageInstaller(); PackageInstaller.SessionParams p = new PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL);
        p.setAppPackageName(a.getPackageName()); p.setSize(apk.length); int id = in.createSession(p);
        BroadcastReceiver r = new BroadcastReceiver() { @Override public void onReceive(Context c, Intent i) {
            int st = i.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE);
            if (st == PackageInstaller.STATUS_PENDING_USER_ACTION) { Intent ask = i.getParcelableExtra(Intent.EXTRA_INTENT); if (ask != null) try { a.startActivity(ask); return; } catch (Exception e) { /* below */ } }
            try { a.getApplicationContext().unregisterReceiver(this); } catch (IllegalArgumentException e) { /* already gone */ }
            if (st != PackageInstaller.STATUS_SUCCESS && !a.isDestroyed()) say.say("Update", st == PackageInstaller.STATUS_FAILURE_ABORTED ? "The update was cancelled." : st == PackageInstaller.STATUS_FAILURE_STORAGE ? "There is not enough free storage for the update." : "Android could not install the update."); } };
        if (Build.VERSION.SDK_INT >= 33) a.getApplicationContext().registerReceiver(r, new IntentFilter(DONE), Context.RECEIVER_NOT_EXPORTED); else a.getApplicationContext().registerReceiver(r, new IntentFilter(DONE));
        try (PackageInstaller.Session s = in.openSession(id)) {
            try (OutputStream o = s.openWrite("exolink", 0, apk.length)) { o.write(apk); s.fsync(o); }
            int fl = PendingIntent.FLAG_UPDATE_CURRENT | (Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0);   // (the installer adds its answer)
            s.commit(PendingIntent.getBroadcast(a, id, new Intent(DONE).setPackage(a.getPackageName()), fl).getIntentSender());
        } catch (Exception e) { in.abandonSession(id); throw e; }
        a.runOnUiThread(() -> say.say("Update", "Android now asks whether you want to install the update. Your settings and friends are kept."));
    }

    private static byte[] get(Context c, String path, int limit) throws Exception {
        String base = conf(c, "base"); URL u = new URL((base != null ? base : BASE) + path); String scheme = u.getProtocol();
        for (int hop = 0; hop < 6; hop++) {
            if (!u.getProtocol().equals(scheme)) throw new Stop(BAD);   // (never from https to http)
            HttpURLConnection h = (HttpURLConnection) u.openConnection(); h.setConnectTimeout(15000); h.setReadTimeout(15000); h.setInstanceFollowRedirects(false); h.setRequestProperty("User-Agent", "ExoLink");
            try { int s = h.getResponseCode();
                if (s >= 301 && s <= 308 && s != 304 && h.getHeaderField("Location") != null) { u = new URL(u, h.getHeaderField("Location")); continue; }
                if (s != 200) throw new IOException("answer " + s);
                try (InputStream in = h.getInputStream()) { return all(in, limit); }
            } finally { h.disconnect(); }
        }
        throw new IOException("too many redirects");
    }
    private static byte[] all(InputStream in, int limit) throws Exception {
        ByteArrayOutputStream o = new ByteArrayOutputStream(); byte[] b = new byte[16384]; int n;
        while ((n = in.read(b)) > 0) { o.write(b, 0, n); if (o.size() > limit) throw new Stop(BAD); }
        return o.toByteArray();
    }
}
