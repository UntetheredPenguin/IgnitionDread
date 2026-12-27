package com.orbitals.share;

import android.app.Activity;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioTrack;
import android.media.MediaCodec;
import android.media.MediaFormat;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.TextView;

import org.json.JSONObject;

import java.nio.ByteBuffer;
import java.util.concurrent.ArrayBlockingQueue;

/** The game's picture and sound from the host, and player 2's controller: a gamepad, the on-screen controls, or both. */
public final class StreamActivity extends Activity implements ShareClient.Listener, SurfaceHolder.Callback, TouchControls.Sink, SettingsMenu.Host {
    static final String EXTRA_HOST = "host", EXTRA_PORT = "port", EXTRA_NAME = "name";

    private volatile ShareClient client;
    private SurfaceView surface;
    private FrameLayout root;
    private TouchControls touch;
    private TextView status;
    private final Handler ui = new Handler(Looper.getMainLooper());

    private volatile MediaCodec codec;
    private final long[] qT = new long[64], qW = new long[64]; private int qi; private volatile long decSum, decN, frames2; private volatile int drops, drops2;   // decode time (queued → shown) and frames dropped at a full decoder
    // A dual-screen device (the AYN Thor: display 4, its bottom screen): the other player's view (stream 1) on the second display, in a Presentation with its own decoder.
    // Its size goes to the host as VIEW for stream 1; the host crops to that shape (centre, or following the player when Pan and scan is on: SETTINGS "pan")
    private android.app.Presentation second;
    private SurfaceView surface2;
    private View cover2;   // (11 Dec) black over the bottom screen while the game shows one native picture (cutscenes, movies, menus): no partner video there
    private volatile MediaCodec codec2;
    private volatile boolean surface2Ready, gotKey2, connected;
    private volatile long lastRxMs;
    private boolean autoReturning;
    private final Runnable returnToMenu = () -> { if (!isFinishing() && !isDestroyed()) finish(); };
    private int s2w, s2h;
    private int sentW0 = -1, sentH0 = -1, sentW1 = -1, sentH1 = -1;
    private Boolean layoutSplit;
    private final Object codec2Lock = new Object();
    private volatile boolean surfaceReady, gotKey;
    private int vw = 1920, vh = 1080;
    private final Object codecLock = new Object();

    private AudioTrack audio;
    private final ArrayBlockingQueue<byte[]> audioQ = new ArrayBlockingQueue<>(24);   // 120 ms at most (UDP sends 5 ms chunks); older chunks are dropped
    private Thread audioThread;

    private final Pad.State padState = new Pad.State(), touchState = new Pad.State(), merged = new Pad.State(), lastSent = new Pad.State();
    private long lastSendMs;
    private String touchMode;   // auto, on, off
    private String layout = "auto"; private boolean nintendoLayout;   // (nintendoLayout: the button Android names A is the game's A; for the controller in use, byName)
    /** (27 Dec 2026) Controller layout. auto: a PlayStation pad's cross and an Xbox pad's A confirm; every other external pad that is not Nintendo's is shaped like Xbox's; Nintendo's and a handheld's own buttons go by place (Android names the lower one A). place / letter: for every controller */
    private void byName(InputDevice d) {
        int v = d == null ? 0 : d.getVendorId(); boolean n = layout.equals("letter") || layout.equals("auto") && (v == 0x054c || v == 0x045e || (d != null && d.isExternal() && v != 0x057e && !d.getName().toLowerCase(java.util.Locale.ROOT).matches(".*(nintendo|pro controller|joy-con).*")));
        if (n != nintendoLayout) { nintendoLayout = n; padState.buttons &= ~(Pad.A | Pad.B | Pad.X | Pad.Y); }
    }
    private float hatX, hatY;
    private long frames, lastFpsMs; private int fps; private long rttMs = -1;

    // The settings menu (Select + Start, or the corner button): player 2's field of view, saved per device and sent on connecting
    private SettingsMenu menu;
    private android.widget.ScrollView menuBox;
    private PullBar gear;
    private boolean menuOpen;
    private SharedPreferences prefs;
    private double fovDef = 1;   // the host's own default (23 Dec: 1.0 on a computer, 0.1 on an Android host): INFO "fov_default", or its value while this device has none saved
    private double fovK = 1, fovMin = -0.6, fovMax = 3;   // the host's values once it sends INFO
    private volatile int mySide = -1;   // INFO "side": my half in the game's split screen, 0 left, 1 right
    private boolean infoFs; private double infoAcross, infoGame;
    // Select and Start reach the game 150 ms late, so pressing them together opens the menu without the game seeing either: a press shorter than that still reaches it, late
    private static final long COMBO = Pad.MINUS | Pad.PLUS, HOLD_MS = 150;
    private final long[] comboDownAt = new long[2], comboTapEnd = new long[2];
    private long menuKeysHeld;   // keys pressed while the menu was open, kept from the game until released
    private float menuHatY, menuHatX, menuStickY;

    // The radio stays awake while the game is shown (23 Dec): without a lock both Android ends doze between packets and miss each other's ARP calls: the picture stood still and a new
    // connection failed ("No route to host") until something else made them send
    private android.net.wifi.WifiManager.WifiLock wifiLock;
    private void wifiAwake(boolean on) {
        try {
            if (wifiLock == null) {
                if (!on) return;
                android.net.wifi.WifiManager w = (android.net.wifi.WifiManager) getApplicationContext().getSystemService(WIFI_SERVICE); if (w == null) return;
                wifiLock = w.createWifiLock(android.os.Build.VERSION.SDK_INT >= 29 ? android.net.wifi.WifiManager.WIFI_MODE_FULL_LOW_LATENCY : android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF, "share"); wifiLock.setReferenceCounted(false);
            }
            if (on) wifiLock.acquire(); else if (wifiLock.isHeld()) wifiLock.release();
        } catch (RuntimeException e) { android.util.Log.w("share", "wifi lock: " + e); }
    }
    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b); wifiAwake(true);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON | WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM);   // (11 Dec) no IME target (see the second screen)
        SharedPreferences p = getSharedPreferences(LauncherActivity.PREFS, MODE_PRIVATE | MODE_MULTI_PROCESS);   // (10 Dec) own process (":stream"): the launcher's writes read fresh
        { android.content.Intent it = getIntent();   // the launcher's test switches (statics do not cross processes)
          noHud = it.getBooleanExtra("nohud", false); if (it.hasExtra("smooth0")) smooth0Ms = it.getIntExtra("smooth0", 0); if (it.hasExtra("smooth")) smoothMs = it.getIntExtra("smooth", 45); if (it.hasExtra("single")) forceSingle = it.getBooleanExtra("single", false); }
        prefs = p;
        if (p.contains(LauncherActivity.P_FOV)) fovK = p.getFloat(LauncherActivity.P_FOV, 1f);
        touchMode = p.getString(LauncherActivity.P_TOUCH, "auto");
        layout = LauncherActivity.layout(p); byName(null);

        root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        surface = new SurfaceView(this);
        surface.getHolder().addCallback(this);
        root.addView(surface, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT, Gravity.CENTER));
        touch = new TouchControls(this);
        touch.setSink(this);
        touch.setOpacity(p.getInt(LauncherActivity.P_OPACITY, 45) / 100f); touch.setCamSpeed(p.getInt(LauncherActivity.P_CAM, 72));
        root.addView(touch, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
        touch.setVisibility(touchMode.equals("off") || (touchMode.equals("auto") && LauncherActivity.hasGamepad()) ? View.GONE : View.VISIBLE);
        status = new TextView(this);
        status.setTextColor(0xccffffff);
        status.setTextSize(12);
        status.setShadowLayer(3, 0, 0, Color.BLACK);
        FrameLayout.LayoutParams sl = new FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP | Gravity.CENTER_HORIZONTAL);   // (25 Dec) the bottom belongs to the game's subtitles
        sl.topMargin = 8;
        root.addView(status, sl);
        status.setText("Connecting…");
        float dp = getResources().getDisplayMetrics().density;
        gear = new PullBar(this, this::openMenu); gear.stick = touch;   // at the left side, in the middle (24 Dec)
        root.addView(gear, new FrameLayout.LayoutParams((int) (PullBar.TOUCH_DP * dp), 1, Gravity.TOP | Gravity.START));
        root.addOnLayoutChangeListener((lv, l0, t0, r0, b0, ol, ot, or0, ob) -> { int h = b0 - t0; if (h <= 0 || gear.getLayoutParams().height == h / 5) return; gear.getLayoutParams().height = h / 5; gear.setTranslationY(h * 0.4f); ui.post(gear::requestLayout); });
        menu = new SettingsMenu(this, this);
        menuBox = new android.widget.ScrollView(this); menuBox.setVisibility(View.GONE);   // scrolls when the rows are taller than the screen
        FrameLayout.LayoutParams ml = new FrameLayout.LayoutParams((int) (225 * dp), FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.START | Gravity.CENTER_VERTICAL); menuBox.setBackgroundColor(0xf2070b1c);
        menuBox.addView(menu); root.addView(menuBox, ml);
        showFov(); menu.setPan(p.getBoolean(LauncherActivity.P_PAN, false));
        setContentView(root);
        root.addOnLayoutChangeListener((v, l, t, r, bt, ol, ot, or, ob) -> ui.post(this::fitSurface));
        immersive();

        host = getIntent().getStringExtra(EXTRA_HOST);
        port = getIntent().getIntExtra(EXTRA_PORT, 47800);
        client = new ShareClient(this);
        new Thread(() -> {
            try {
                String code = getIntent().getStringExtra("code");   // online GameShare: a room code (and for tests the local meeting point: --es dht <ip:port>)
                if (code != null && !code.isEmpty()) {
                    String dht = getIntent().getStringExtra("dht");
                    java.util.List<String> kv = new java.util.ArrayList<>();   // "quick" = Quick Match, "friend:<code>" = a friend, else a room code (four words)
                    String what;
                    if (code.equals("quick") || code.startsWith("quick:")) { String ch = code.length() > 6 ? code.substring(6) : "any";   // quick:<chapter id>: a host whose save has reached it
                        kv.add("DM_NET_QUICK=1"); kv.add("DM_NET_BUILD=gameshare|" + ch + ";lite|" + ch); /* (older GameShare hosts, and hosts that allow screen share) */ kv.add("DM_NET_CHAPTER=" + ch); what = "Quick Match: looking for a host" + (ch.equals("any") ? "" : " for " + ch) + "…"; }
                    else if (code.startsWith("friend:")) { kv.add("DM_NET_FRIEND=" + code.substring(7)); kv.add("DM_NET_IDFILE=" + LauncherActivity.identityFile(this).getPath()); what = "Looking for your friend " + code.substring(7) + "…"; }
                    else { kv.add("DM_NET_CODE=" + code); what = "Looking for the host with code " + code + "…"; }
                    kv.add("DM_LITE=1");   // (views plan 3: its choices message says "lite app": a host must allow screen share and draw both views)
                    if (dht != null && !dht.isEmpty()) kv.add("DM_NET_DHT_BOOT=" + dht);
                    linkUsed = true; ui.post(() -> status.setText(what));
                    client.connectLink(kv.toArray(new String[0]), "Android " + Build.MANUFACTURER + " " + Build.MODEL, 300000);
                } else
                client.connect(host, port, "Android " + Build.MANUFACTURER + " " + Build.MODEL);
                connected = true; everConnected = true; lastRxMs = System.currentTimeMillis(); sendPan(); ui.post(() -> sendView1(true));
                ui.post(() -> status.setText("Connected, waiting for the picture…"));
            } catch (Exception e) {
                ui.post(() -> fail("Could not connect to " + host + ": " + e.getMessage()));
            }
        }, "share-connect").start();
        startAudio();
        ui.postDelayed(tick, 50);
        openSecondScreen();
        startFeeders();
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(apRx, new android.content.IntentFilter("com.orbitals.share.AUTOPILOT"), RECEIVER_EXPORTED); else registerReceiver(apRx, new android.content.IntentFilter("com.orbitals.share.AUTOPILOT"));
    }

    static boolean noHud; static volatile boolean forceSingle;   // (tests: --ez single true = as on a one-screen device)
    // The views (24 Dec 2026: one rule for every device). The main screen has three pictures: 0 one player whole, 1 one player whole with the other small, 2 split screen.
    // R3: the next one; L3 (or a tap on the small picture): swaps the players. Only in play, and nothing of it changes what the host shows.
    // small: the second picture on the main screen (modes 1 and 2). bottom: a second display (AYN Thor), which shows the other player in mode 0 and is dark in 1 and 2.
    // surface2 is the one of them the second decoder draws to now
    private SurfaceView small, bottom; private int bottomW, bottomH;
    private SurfaceHolder.Callback second2(final boolean onBottom) { return new SurfaceHolder.Callback() {
        private boolean mine() { return surface2 != null && surface2 == (onBottom ? bottom : small); }
        @Override public void surfaceCreated(SurfaceHolder h) { if (mine()) surface2Ready = true; }
        @Override public void surfaceChanged(SurfaceHolder h, int f, int w, int hh) { if (onBottom && (bottomW == 0 || surface2 == bottom)) { bottomW = w; bottomH = hh; } if (mine()) { surface2Ready = true; s2w = w; s2h = hh; sendView1(false); } }
        @Override public void surfaceDestroyed(SurfaceHolder h) { if (mine()) { surface2Ready = false; stopCodec2(); } } }; }
    private int areaW() { return root.getWidth() > 0 ? root.getWidth() : getResources().getDisplayMetrics().widthPixels; }
    private int areaH() { return root.getHeight() > 0 ? root.getHeight() : getResources().getDisplayMetrics().heightPixels; }
    private int picH() { return Math.min(areaH(), areaW() * 9 / 16); }   // the 16:9 picture on this screen
    private int smallH() { return Math.round(picH() * .33f) & ~1; }   // (24 Dec: one rule for every device) a third of the picture's height, in the bottom corner on the side of the player it shows
    private int smallW() { return (smallH() * 16 / 9) & ~1; }
    private FrameLayout.LayoutParams smallPlace(boolean left) { FrameLayout.LayoutParams l = new FrameLayout.LayoutParams(smallW(), smallH(), Gravity.BOTTOM | (left ? Gravity.LEFT : Gravity.RIGHT));
        int m = Math.round(picH() * .015f), x = Math.max(0, (areaW() - picH() * 16 / 9) / 2); l.leftMargin = l.rightMargin = x + m; l.bottomMargin = (areaH() - picH()) / 2 + m; return l; }
    private void openSecondScreen() {
        android.hardware.display.DisplayManager dm = (android.hardware.display.DisplayManager) getSystemService(DISPLAY_SERVICE);
        android.view.Display d2 = null;
        for (android.view.Display d : dm.getDisplays()) if (d.getDisplayId() != android.view.Display.DEFAULT_DISPLAY && d.isValid()) { d2 = d; break; }
        small = new SurfaceView(this); small.setZOrderMediaOverlay(true); small.setVisibility(View.INVISIBLE);   // (above the large picture's surface)
        small.getHolder().addCallback(second2(false));
        root.addView(small, 1, smallPlace(false));   // (below the touch controls, status and menu)
        surface2 = small; s2w = smallW(); s2h = smallH();
        if (d2 != null && !forceSingle) try {
            // A touch on the bottom screen gives its display the input focus, and the pad's buttons go to the focused display: forward them to the stream (10 Dec:
            // the Thor kept losing its inputs until the app was restarted)
            second = new android.app.Presentation(this, d2) {
                @Override public boolean dispatchKeyEvent(KeyEvent e) { return StreamActivity.this.dispatchKeyEvent(e); }
                @Override public boolean dispatchGenericMotionEvent(MotionEvent e) { return StreamActivity.this.dispatchGenericMotionEvent(e); }
            };
            bottom = new SurfaceView(second.getContext()); surface2 = bottom; surface2Ready = false; s2w = s2h = 0;
            bottom.getHolder().addCallback(second2(true));
            FrameLayout r2 = new FrameLayout(second.getContext()); r2.setBackgroundColor(Color.BLACK);
            r2.addView(bottom, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
            cover2 = new View(second.getContext()); cover2.setBackgroundColor(Color.BLACK); cover2.setVisibility(viewLocked() ? View.VISIBLE : View.GONE);
            r2.addView(cover2, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
            second.setContentView(r2);
            android.view.Window w2 = second.getWindow();   // the whole second screen (the Thor's bottom screen reported 1240x1026 with the bars)
            if (w2 != null) {
                w2.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS | WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    | WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM);   // (11 Dec) no keyboard (IME) target: the IME target swapped between the two windows ~60/s (logcat flood); focus itself unchanged
                w2.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY | View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
                if (Build.VERSION.SDK_INT >= 30) { WindowInsetsController c2 = w2.getInsetsController(); if (c2 != null) { c2.hide(android.view.WindowInsets.Type.systemBars()); c2.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE); } }
            }
            second.show();
        } catch (Exception e) { second = null; bottom = null; cover2 = null; surface2 = small; s2w = smallW(); s2h = smallH(); }
        homeSwap = bottom == null && getIntent().getBooleanExtra("gamepad", false);   // (user) this device is the controller and the TV has my view: it starts with the other player
        wantMode = 0; wantSwap = homeSwap;
    }
    /** The menu's Reload second screen: the second display's window and decoder made again, the host asked for a key frame and the shape again. */
    @Override public void reloadSecond() {
        final int m = wantMode; final boolean sw = wantSwap;
        applyView(0, false, "reload"); stopCodec2();
        if (second != null) { try { second.dismiss(); } catch (Exception ignored) { } second = null; bottom = null; cover2 = null; bottomW = bottomH = 0; }
        if (small != null) root.removeView(small);
        small = null; surface2 = null; surface2Ready = false;
        s2w = s2h = 0; sentW0 = sentH0 = sentW1 = sentH1 = -1;
        openSecondScreen();   // its surface's size sends VIEW for stream 1 and a key frame request (sendView1)
        wantMode = m; wantSwap = sw; ui.postDelayed(() -> applyWanted("reload"), 400);
        closeMenu();
    }

    // Each stream's frames go through a small queue to a feeder thread of its own (29 Nov: the reader fed both decoders itself, so one decoder waiting for an input buffer
    // held both streams back; with a short wait instead, a Wi-Fi burst filled the decoder for a moment and frames were thrown away: "unplayable"). The reader only copies
    // and queues; the feeder waits for the decoder. Full queue (the decoder really behind): the oldest frame goes and the host is asked for a key frame
    // Per-frame timing (29 Nov: an fps average hid the stutter): each stream's frames on arrival (network) and when shown, once a second to logcat (tag share-stats):
    // count, the largest gap and gaps over 50 / 100 ms, so a hole is seen and placed (arrived late → the sender or the network; arrived on time, shown late → here)
    static final class FStat {
        long lastArr, lastShow, nArr, nShow, maxArr, maxShow, arr50, arr100, show50, show100, bytes;
        synchronized void arrived(long t, int len) { if (lastArr != 0) { long g = t - lastArr; if (g > maxArr) maxArr = g; if (g > 50_000_000L) arr50++; if (g > 100_000_000L) arr100++; } lastArr = t; nArr++; bytes += len; }
        synchronized void shown(long t) { if (lastShow != 0) { long g = t - lastShow; if (g > maxShow) maxShow = g; if (g > 50_000_000L) show50++; if (g > 100_000_000L) show100++; } lastShow = t; nShow++; }
        synchronized String take() { String r = String.format(java.util.Locale.US, "in %d (max gap %d ms, >50 %d, >100 %d, %d kbit/s) shown %d (max gap %d ms, >50 %d, >100 %d)",
                nArr, maxArr / 1000000, arr50, arr100, bytes * 8 / 1000, nShow, maxShow / 1000000, show50, show100);
            nArr = nShow = maxArr = maxShow = arr50 = arr100 = show50 = show100 = bytes = 0; return r; }
    }
    private final FStat fs0 = new FStat(), fs1 = new FStat();
    // Smooth playback (30 Nov, stall hunt): frames were shown the moment the decoder gave them, so every unevenness on the way (the host's frame times, Wi-Fi,
    // the decoder) reached the screen. Now each frame is shown at its own capture time + the smallest delay seen (capture -> decoded, the clocks' offset included)
    // + a margin (launcher --ei smooth <ms>, default 45; 0 = at once as before). A frame later than that is shown at once; the delay is re-measured every 4 s (the
    // smaller of this and the last window), so a slower network or clock drift is followed
    static volatile int smoothMs = 45;
    // (30 Nov: input latency matters most) the player's OWN view (stream 0, their inputs' result) is shown at once by default: --ei smooth0 <ms> to smooth it;
    // the OTHER player's view (stream 1, nobody's input on this device) keeps smoothMs
    static volatile int smooth0Ms = 0;
    static final class Pacer {
        private final boolean own; Pacer(boolean own) { this.own = own; }
        private long base = Long.MIN_VALUE, winMin = Long.MAX_VALUE, prevMin = Long.MAX_VALUE, winStart, latSum, latN, latMax;
        synchronized String takeLat() { String r = latN > 0 ? (latSum / latN / 1000000) + "/" + (latMax / 1000000) : "-"; latSum = latN = latMax = 0; return r; }
        synchronized long renderAt(long ptsUs) {
            long now = System.nanoTime(); int m = own ? smooth0Ms : smoothMs;
            long o = now - ptsUs * 1000;
            if (o < winMin) winMin = o;
            if (winStart == 0) winStart = now;
            if (now - winStart > 4_000_000_000L) { prevMin = winMin; winMin = o; winStart = now; }
            long b = Math.min(prevMin, winMin);
            long late = o - b; latSum += late; latN++; if (late > latMax) latMax = late;   // (stats: how much later than the quickest frame this one was decoded: queues, pacing)
            if (m <= 0) return now;
            if (base == Long.MIN_VALUE || Math.abs(b - base) > 2_000_000_000L) base = b; else base = b;
            long t = ptsUs * 1000 + base + m * 1_000_000L;
            return t < now ? now : Math.min(t, now + 250_000_000L);
        }
    }
    private final Pacer pacer0 = new Pacer(true), pacer1 = new Pacer(false);

    // Autopilot (tests): am broadcast -a com.orbitals.share.AUTOPILOT --ei on 1 → this player walks in a slow circle with the left stick (the right stick turns the camera)
    private volatile boolean autopilot; private double apAngle;
    private final android.content.BroadcastReceiver apRx = new android.content.BroadcastReceiver() {
        @Override public void onReceive(android.content.Context c, android.content.Intent i) { autopilot = i.getIntExtra("on", 0) != 0; if (!autopilot) { padState.lx = padState.ly = padState.rx = 0; } } };
    private static final class VFrame { final boolean key; final long pts; final byte[] d; VFrame(boolean k, long p, byte[] b, int o, int n) { key = k; pts = p; d = java.util.Arrays.copyOfRange(b, o, o + n); } }
    private final java.util.concurrent.ArrayBlockingQueue<VFrame> vq0 = new java.util.concurrent.ArrayBlockingQueue<>(8), vq1 = new java.util.concurrent.ArrayBlockingQueue<>(8);
    private volatile boolean feeding = true;
    private void startFeeders() {
        for (int s = 0; s < 2; s++) { final int st = s; final java.util.concurrent.ArrayBlockingQueue<VFrame> q = s == 0 ? vq0 : vq1;
            Thread t = new Thread(() -> { android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_DISPLAY); try { while (feeding) { VFrame f = q.take(); if (st == 0) decodeVideo0(f.key, f.pts, f.d, 0, f.d.length); else decodeVideo1(f.key, f.pts, f.d, 0, f.d.length); } } catch (InterruptedException ignored) { } }, "share-feed" + s);
            t.setPriority(Thread.MAX_PRIORITY); t.setDaemon(true); t.start(); }
    }
    private void enqueue(java.util.concurrent.ArrayBlockingQueue<VFrame> q, VFrame f, int st) {
        if (!q.offer(f)) { q.poll(); if (st == 0) drops++; else drops2++; q.offer(f); if (client != null) client.requestKeyFrame(); }
    }
    @Override public void onVideo(boolean key, long ptsUs, byte[] data, int off, int len) { lastRxMs = System.currentTimeMillis(); fs0.arrived(System.nanoTime(), len); if (swapped) enqueue(vq1, new VFrame(key, ptsUs, data, off, len), 1); else enqueue(vq0, new VFrame(key, ptsUs, data, off, len), 0); }
    @Override public void onVideo1(boolean key, long ptsUs, byte[] data, int off, int len) { lastRxMs = System.currentTimeMillis(); if (!gotOther) { gotOther = true; ui.post(() -> applyWanted("the other view came")); } fs1.arrived(System.nanoTime(), len); if (swapped) enqueue(vq0, new VFrame(key, ptsUs, data, off, len), 0); else enqueue(vq1, new VFrame(key, ptsUs, data, off, len), 1); }
    // L3 swap (30 Nov; plan D2/D3): on a dual-screen device your own view and the other player's trade screens. Each stream is asked for the shape of the screen it
    // now goes to (VIEW), both decoders start again on fresh key frames; your own view stays unsmoothed wherever it is. L3 does not reach the game here.
    private volatile boolean swapped;
    // (23 Dec) While the game shows its own full picture (LAYOUT 0: menus, cutscenes, movies) the view cannot be changed: that picture is large / on the top screen, nothing
    // else is shown, and the player's choice (swap, split) comes back with the two views. A host that sends no other view (an RP6: stream 0 only) has nothing to swap to
    private volatile boolean gotOther;   // a picture of stream 1 has come
    private volatile int viewMode; private int wantMode; private boolean wantSwap, homeSwap, viewChosen;   // viewMode / swapped: shown now; want*: the player's choice, kept over menus and films
    private boolean viewLocked() { return layoutSplit != null && !layoutSplit; }
    private boolean canSwitch(String why) {
        String no = viewLocked() ? "one full picture" : !gotOther ? "no other view from this host" : null;
        if (no != null) android.util.Log.i("share-view", "ignored " + why + ": " + no);
        return no == null;
    }
    private boolean inPlay() { return layoutSplit != null && layoutSplit && gotOther; }
    private void applyWanted(String why) { if (viewLocked()) applyView(0, false, why); else applyView(gotOther ? wantMode : 0, gotOther && wantSwap, why); }
    private long lastSwapMs;
    private boolean swapDebounced(String why) {
        long now = android.os.SystemClock.uptimeMillis();
        if (now - lastSwapMs < 400) {
            android.util.Log.i("share-view", "ignored rapid " + why + " (" + (now - lastSwapMs) + " ms)");
            return true;
        }
        lastSwapMs = now;
        android.util.Log.i("share-view", "view switch via " + why);
        return false;
    }
    private void sendViewIfChanged(int w, int h, int stream, boolean force) {
        if (client == null || w < 64 || h < 64) return;
        if (stream == 0) {
            if (!force && w == sentW0 && h == sentH0) return;
            sentW0 = w; sentH0 = h;
        } else {
            if (!force && w == sentW1 && h == sentH1) return;
            sentW1 = w; sentH1 = h;
        }
        client.sendView(w, h, stream, viewMode == 2);   // (26 Dec) split screen: the host puts the interface into both halves
    }
    private void applyView(int mode, boolean swap, String why) {   // (main thread)
        if (small == null) return;
        SurfaceView t = bottom != null && mode == 0 ? bottom : small;
        if (cover2 != null) cover2.setVisibility(viewLocked() || mode != 0 ? View.VISIBLE : View.GONE);   // (11 Dec) dark in menus, films and loading; (24 Dec) and while the main screen shows both
        if (mode == viewMode && swap == swapped && t == surface2) return;
        int W = root.getWidth(), H = root.getHeight(); if (W <= 0 || H <= 0) return;
        vq0.clear(); vq1.clear(); stopCodec(); stopCodec2();
        boolean shape = (mode == 2) != (viewMode == 2), mainLeft = (mySide >= 0 ? mySide == 0 : getIntent().getBooleanExtra("gamepad", false)) != swap;   // each player on the half the game gives them (INFO "side"); the main surface holds my view, or the other's when swapped
        boolean turned = swapped != swap; viewMode = mode; swapped = swap; if (turned && bothFov()) { sendFovs(true); showFov(); }
        if (shape) {   // split: the two views side by side, each half the screen
            surface.setLayoutParams(mode == 2 ? new FrameLayout.LayoutParams(W / 2, H, (mainLeft ? Gravity.START : Gravity.END) | Gravity.CENTER_VERTICAL)
                                              : new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT, Gravity.CENTER));
            small.setLayoutParams(mode == 2 ? new FrameLayout.LayoutParams(W / 2, H, (mainLeft ? Gravity.END : Gravity.START) | Gravity.CENTER_VERTICAL) : smallPlace(!mainLeft));
        } else if (mode == 1) small.setLayoutParams(smallPlace(!mainLeft));   // (swapped: the other corner)
        small.setVisibility(mode == 0 ? View.INVISIBLE : View.VISIBLE);
        surface2 = t; surface2Ready = mode != 0 || t == bottom ? t.getHolder().getSurface() != null && t.getHolder().getSurface().isValid() : false;
        // the areas' sizes from the layout itself (a SurfaceView keeps its buffer's size when its view shrinks, so its own size reads the old one)
        vw = mode == 2 ? W / 2 : W; vh = H;   // (the main decoder is made at vw x vh: the stream's new size, not the host's first)
        s2w = t == bottom ? bottomW : mode == 2 ? W / 2 : smallW(); s2h = t == bottom ? bottomH : mode == 2 ? H : smallH();
        final int w0 = vw, h0 = vh;
        ui.postDelayed(() -> { if (client != null) { if (swapped) { sendViewIfChanged(s2w, s2h, 0, true); sendViewIfChanged(w0, h0, 1, true); } else { sendViewIfChanged(w0, h0, 0, true); sendView1(true); } client.requestKeyFrame(); } }, shape ? 300 : 0);
        android.util.Log.i("share-view", "view: " + (mode == 0 ? "one player" : mode == 1 ? "one player, the other small" : "split screen") + (swap ? ", the other player large" : "") + " (" + why + ")");
        if (!viewLocked()) status.setText(mode == 2 ? "Split screen" : (swap ? "The other player's view" : "Your view") + (mode == 1 ? ", " + (swap ? "yours" : "the other player") + " small" : ""));
    }
    private void cycleView(String why) {
        if (!canSwitch(why) || swapDebounced(why)) return;
        viewChosen = true; wantMode = (wantMode + 1) % 3; if (wantMode == 0) wantSwap = homeSwap;   // (after the split screen it starts again as at first)
        applyWanted(why);
    }
    private void swapView(String why) {
        if (wantMode == 2 || !canSwitch(why) || swapDebounced(why)) return;   // (split screen: both are the same size)
        viewChosen = true; wantSwap = !wantSwap; applyWanted(why);
    }
    private long viewPrev;
    /** L3 and R3 change this device's view (controller, touch buttons and hat alike) and do not go to the host. The D-pad always does: it changes the host's screen (27 Dec 2026, BUG-080). */
    private long viewKeys(long b) {
        if (surface2 == null) return b;
        long now = b & (Pad.RS | Pad.LS), down = now & ~viewPrev; viewPrev = now;
        long mask = Pad.RS | Pad.LS;
        if ((down & Pad.RS) != 0) ui.post(() -> cycleView("R3"));
        else if ((down & Pad.LS) != 0) ui.post(() -> swapView("L3"));
        return b & ~mask;
    }
    private void sendView1(boolean force) { if (connected && client != null && s2w > 0 && s2h > 0) {
        if (swapped) { sendViewIfChanged(s2w, s2h, 0, force); sendViewIfChanged(Math.max(64, surface.getWidth()), Math.max(64, surface.getHeight()), 1, force); }
        else { int vw = s2w, vh = s2h;   // (11 Dec) pan-and-scan off (default): the partner's view 16:9, letterboxed by fitSecond (spec); on: the bottom screen's shape
            if (surface2 == bottom && !prefs.getBoolean(LauncherActivity.P_PAN, false)) {
                if (prefs.getBoolean(LauncherActivity.P_LETTERBOX2, false)) { vh = (int) ((long) s2w * 9 / 16) & ~1; if (vh > s2h) { vh = s2h; vw = (int) ((long) s2h * 16 / 9) & ~1; } }
                else { vh = s2h & ~1; vw = (int) ((long) s2h * 16 / 9) & ~1; }   // (13 Dec, BUG-035) fill (default): the 16:9 picture at the screen's height, shown 1:1 with its sides cut (was asked at the width, 1240x696, and blown up 1.55x)
            }
            sendViewIfChanged(vw, vh, 1, force); }
        if (force) client.requestKeyFrame(); } }
    private void sendPan() { if (client != null) client.sendSettings("{\"pan\":" + (prefs.getBoolean(LauncherActivity.P_PAN, false) ? 1 : 0) + (getIntent().getBooleanExtra("gamepad", false) ? ",\"gamepad\":1" + (getIntent().getBooleanExtra("tvown", false) ? ",\"tvown\":1}" : "}") : "}")); }   // (gamepad: player 1)
    @Override public void panToggle() {
        boolean v = !prefs.getBoolean(LauncherActivity.P_PAN, false);
        prefs.edit().putBoolean(LauncherActivity.P_PAN, v).apply(); sendPan(); menu.setPan(v); sendView1(true);
    }
    private void stopCodec2() {
        synchronized (codec2Lock) { MediaCodec c = codec2; codec2 = null; gotKey2 = false; if (c != null) { try { c.stop(); } catch (Exception ignored) { } c.release(); } }
    }
    private void decodeVideo1(boolean key, long ptsUs, byte[] data, int off, int len) {
        synchronized (codec2Lock) {
            if (!surface2Ready || surface2 == null) return;
            if (codec2 == null) {
                if (!key) return;
                try {
                    MediaFormat f = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, Math.max(s2w, 64), Math.max(s2h, 64));
                    if (Build.VERSION.SDK_INT >= 30) f.setInteger(MediaFormat.KEY_LOW_LATENCY, 1);
                    f.setInteger("vendor.low-latency.enable", 1); f.setInteger("vendor.qti-ext-dec-low-latency.enable", 1); f.setInteger("vendor.qti-ext-dec-picture-order.enable", 1); f.setInteger(MediaFormat.KEY_PRIORITY, 0); f.setInteger(MediaFormat.KEY_OPERATING_RATE, Short.MAX_VALUE);
                    MediaCodec c = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
                    c.configure(f, surface2.getHolder().getSurface(), null, 0); c.start(); codec2 = c;
                    Thread out = new Thread(() -> { MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
                        try { while (codec2 == c) { int i = c.dequeueOutputBuffer(info, 20000); if (i == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) { fitSecond(c.getOutputFormat()); continue; } if (i >= 0) { long rt = (swapped ? pacer0 : pacer1).renderAt(info.presentationTimeUs); c.releaseOutputBuffer(i, rt); frames2++; fs1.shown(rt); } } } catch (Exception ignored) { } }, "share-video1-out");
                    out.setPriority(Thread.MAX_PRIORITY); out.start();
                } catch (Exception e) { codec2 = null; return; }
            }
            MediaCodec c = codec2; if (c == null) return;
            if (!gotKey2 && !key) return;
            try {
                int i = c.dequeueInputBuffer(40000);   // (its own feeder thread: waiting here never holds the network reader)
                if (i < 0) { drops2++; client.requestKeyFrame(); gotKey2 = false; return; }
                ByteBuffer in = c.getInputBuffer(i);
                if (in == null || in.capacity() < len) { c.queueInputBuffer(i, 0, 0, ptsUs, 0); client.requestKeyFrame(); return; }
                in.clear(); in.put(data, off, len);
                c.queueInputBuffer(i, 0, len, ptsUs, key ? MediaCodec.BUFFER_FLAG_KEY_FRAME : 0);
                gotKey2 = true;
            } catch (Exception e) { stopCodec2(); client.requestKeyFrame(); }
        }
    }

    private void immersive() {
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController c = getWindow().getInsetsController();
            if (c != null) {
                c.hide(WindowInsets.Type.systemBars());
                c.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
            }
        } else {
            getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY | View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                    | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_LAYOUT_STABLE);
        }
    }

    @Override
    public void onWindowFocusChanged(boolean f) { super.onWindowFocusChanged(f); if (f) immersive(); }

    /** The picture at the stream's aspect, as large as fits (letterboxed). */
    // (10 Dec, dual-screen spec) the bottom screen shows the other view at its own shape, letterboxed (black bars), not cropped to fill
    private void fitSecond(MediaFormat of) {
        int w = of.getInteger(MediaFormat.KEY_WIDTH), h = of.getInteger(MediaFormat.KEY_HEIGHT);
        if (of.containsKey("crop-right") && of.containsKey("crop-left")) w = of.getInteger("crop-right") - of.getInteger("crop-left") + 1;
        if (of.containsKey("crop-bottom") && of.containsKey("crop-top")) h = of.getInteger("crop-bottom") - of.getInteger("crop-top") + 1;
        final int vw2 = w, vh2 = h; if (vw2 <= 0 || vh2 <= 0) return;
        ui.post(() -> { if (surface2 == null || surface2 != bottom || !(surface2.getParent() instanceof View)) return;
            View par = (View) surface2.getParent(); int pw = par.getWidth(), ph = par.getHeight(); if (pw == 0 || ph == 0) return;
            boolean lb = prefs.getBoolean(LauncherActivity.P_LETTERBOX2, false);   // (11 Dec) default: fill the screen (pan and scan, centred: the picture's sides cut); option: letterbox
            int sw = pw, sh = (int) ((long) pw * vh2 / vw2);
            if (lb ? sh > ph : sh < ph) { sh = ph; sw = (int) ((long) ph * vw2 / vh2); }
            FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) surface2.getLayoutParams();
            if (lp.width != sw || lp.height != sh) { lp.width = sw; lp.height = sh; lp.gravity = Gravity.CENTER; surface2.setLayoutParams(lp);
                android.util.Log.i("share", "bottom screen: " + vw2 + "x" + vh2 + " video " + (lb ? "letterboxed" : "filled (pan and scan)") + " to " + sw + "x" + sh); } });
    }
    private void fitSurface() {
        int w = root.getWidth(), h = root.getHeight();
        if (w == 0 || h == 0) return;
        int sw = w, sh = (int) ((long) w * vh / vw);
        if (sh > h) { sh = h; sw = (int) ((long) h * vw / vh); }
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) surface.getLayoutParams();
        if (lp.width != sw || lp.height != sh) { lp.width = sw; lp.height = sh; lp.gravity = Gravity.CENTER; surface.setLayoutParams(lp); }
    }

    private void fail(String msg) {
        status.setText(msg + "\nPress Back to return.");
    }

    private final Runnable tick = new Runnable() {
        @Override public void run() {
            sendPadIfNeeded(false);
            long now = System.currentTimeMillis();
            if (connected && !autoReturning && lastRxMs > 0 && now - lastRxMs >= 3000) {
                lost("stream timed out");
            }
            if (autopilot && !menuOpen) { apAngle += 0.05; padState.lx = (int) (Math.cos(apAngle) * 30000); padState.ly = (int) (Math.sin(apAngle) * 30000); padState.rx = (int) (Math.sin(apAngle * 0.37) * 12000); }
            if (now - lastFpsMs >= 1000) {
                android.util.Log.i("share-stats", "in k" + inKeys + " m" + inMoves + " held " + Long.toHexString(padState.buttons) + (inUnmapped > 0 ? " unmapped " + inUnmapped + " (last " + inLastUnmapped + ")" : "") + (menuOpen ? " menu" : "") + " | dec " + (decN > 0 ? decSum / decN / 1000000 : -1) + " ms | top " + fs0.take() + " | bottom " + fs1.take() + " | " + (client != null ? client.udpStats() : "-") + " | queues " + vq0.size() + "/" + vq1.size() + " drops " + drops + "/" + drops2 + " | late avg/max ms " + pacer0.takeLat() + " " + pacer1.takeLat() + " | audio " + audPk.getAndSet(0) + (audOpus ? " opus" : " pcm") + " " + audBytes.getAndSet(0) * 8 / 1000 + " kbit/s" + (audOpus ? " -> " + audPcm.getAndSet(0) / 4 + " frames" : ""));
                fps = (int) frames; frames = 0; lastFpsMs = now;
                inKeys = 0; inMoves = 0; inUnmapped = 0;
                if (client != null && !client.isClosed()) client.ping();
                long dms = decN > 0 ? decSum / decN / 1000000 : -1; decSum = 0; decN = 0; int f2 = (int) frames2; frames2 = 0;
                if (gotKey && (noHud || !prefs.getBoolean(LauncherActivity.P_HUD, true))) status.setText("");
                else if (gotKey) status.setText(fps + " fps" + (rttMs >= 0 ? " · " + rttMs + " ms" : "") + (dms >= 0 ? " · dec " + dms + " ms" : "") + (surface2 != null ? " · 2nd " + f2 + " fps" : "") + (drops + drops2 > 0 ? " · drops " + drops + "/" + drops2 : "") + (getIntent().getBooleanExtra("gamepad", false) ? " · player 1 (gamepad)" : " · player 2"));
            }
            ui.postDelayed(this, 50);
        }
    };

    // ---------- video ----------
    @Override public void surfaceCreated(SurfaceHolder h) { surfaceReady = true; }
    @Override public void surfaceChanged(SurfaceHolder h, int f, int w, int hh) { }
    @Override public void surfaceDestroyed(SurfaceHolder h) { surfaceReady = false; stopCodec(); }

    private void startCodec() {
        try {
            MediaFormat f = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, vw, vh);
            if (Build.VERSION.SDK_INT >= 30) f.setInteger(MediaFormat.KEY_LOW_LATENCY, 1);
            f.setInteger("vendor.low-latency.enable", 1); f.setInteger("vendor.qti-ext-dec-low-latency.enable", 1); f.setInteger("vendor.qti-ext-dec-picture-order.enable", 1);      // Qualcomm (such handhelds Unisoc ignores it)
            f.setInteger(MediaFormat.KEY_PRIORITY, 0);         // real time
            f.setInteger(MediaFormat.KEY_OPERATING_RATE, Short.MAX_VALUE);
            MediaCodec c = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC);
            c.configure(f, surface.getHolder().getSurface(), null, 0);
            c.start();
            codec = c;
            Thread out = new Thread(() -> drain(c), "share-video-out");
            out.setPriority(Thread.MAX_PRIORITY);
            out.start();
        } catch (Exception e) {
            ui.post(() -> fail("Video decoder failed: " + e.getMessage()));
        }
    }

    private void drain(MediaCodec c) {
        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        try {
            while (codec == c) {
                int i = c.dequeueOutputBuffer(info, 20000);
                if (i >= 0) { long now = System.nanoTime(); for (int k = 0; k < 64; k++) if (qT[k] == info.presentationTimeUs && qW[k] != 0) { decSum += now - qW[k]; decN++; qW[k] = 0; break; }
                              long rt = (swapped ? pacer1 : pacer0).renderAt(info.presentationTimeUs); c.releaseOutputBuffer(i, rt); frames++; fs0.shown(rt); }   // shown at its own time (Pacer)
            }
        } catch (Exception ignored) { }
    }

    private void stopCodec() {
        synchronized (codecLock) {
            MediaCodec c = codec; codec = null; gotKey = false;
            if (c != null) { try { c.stop(); } catch (Exception ignored) { } c.release(); }
        }
    }

    @Override
    public void onHello(String json) {
        lastRxMs = System.currentTimeMillis();
        try {
            JSONObject o = new JSONObject(json);
            vw = o.optInt("width", 1920); vh = o.optInt("height", 1080);
            String av = o.optString("app", ""); if (av.matches("\\d{1,4}(\\.\\d{1,4}){1,3}")) getSharedPreferences(LauncherActivity.PREFS, MODE_PRIVATE).edit().putString("host_version", av).apply();   // (the launcher says so when it is newer than this app)
        } catch (Exception ignored) { }
        ui.post(() -> { fitSurface(); sendView1(true); });
        sendPan();
        sendFovs(false);
    }

    @Override
    public void onLayout(boolean split) {
        lastRxMs = System.currentTimeMillis();
        ui.post(() -> {
            if (layoutSplit != null && layoutSplit == split) return;
            layoutSplit = split; applyWanted(split ? "play" : "one full picture");   // (11 Dec) the relayed partner video keeps coming in a cutscene: hide it here too
            sendView1(true);
            sendPan();
            sendFovs(false);
        });
    }

    // (27 Dec 2026; BUG-077) what the host wants said over the picture: 1 it is still in its menus, 2 this device is the host's own controller and somebody has joined
    private TextView noteView;
    private void showNote(int n) {
        String t = n == 1 ? "Waiting for the host to start the game" : n == 2 ? "An ExoLink player has joined you. Press Play Online to start." : null;
        if (t == null) { if (noteView != null) noteView.setVisibility(View.GONE); return; }
        if (noteView == null) { float d = getResources().getDisplayMetrics().density; noteView = new TextView(this); noteView.setTypeface(Eclipse.semi); noteView.setTextColor(Eclipse.WHITE); noteView.setTextSize(17); noteView.setPadding((int) (24 * d), (int) (12 * d), (int) (24 * d), (int) (12 * d));
            noteView.setBackgroundColor(0xe6070b1c); FrameLayout.LayoutParams l = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL); l.bottomMargin = (int) (36 * d); ((FrameLayout) status.getParent()).addView(noteView, l); }
        noteView.setText(t); noteView.setVisibility(View.VISIBLE);
    }

    // (27 Dec 2026) the host's own cards, in the middle of the main screen (the second one stays free of text); the B goes to the host as always, which closes the card on both
    private TextView noticeView; private long noticeEnd; private int noticeKind; private String noticeTitle = "", noticeText = "";
    private final Runnable noticeTick = this::drawNotice;
    @Override public void onNotice(int kind, int seconds, String title, String text) {
        lastRxMs = System.currentTimeMillis();
        ui.post(() -> { noticeKind = kind; noticeTitle = title; noticeText = text; noticeEnd = android.os.SystemClock.elapsedRealtime() + seconds * 1000L; drawNotice(); });
    }
    private void drawNotice() {
        ui.removeCallbacks(noticeTick); long left = noticeEnd - android.os.SystemClock.elapsedRealtime();
        if (noticeKind == 0 || left <= 0) { noticeKind = 0; if (noticeView != null) noticeView.setVisibility(View.GONE); return; }
        if (noticeView == null) { float d = getResources().getDisplayMetrics().density; noticeView = new TextView(this); noticeView.setTypeface(Eclipse.semi); noticeView.setTextColor(Eclipse.WHITE); noticeView.setTextSize(18); noticeView.setGravity(Gravity.CENTER);
            noticeView.setPadding((int) (32 * d), (int) (22 * d), (int) (32 * d), (int) (22 * d)); noticeView.setLineSpacing(0, 1.25f); noticeView.setMaxWidth((int) (520 * d));
            android.graphics.drawable.GradientDrawable g = new android.graphics.drawable.GradientDrawable(); g.setColor(0xf0070b1c); g.setCornerRadius(18 * d); noticeView.setBackground(g);
            root.addView(noticeView, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER)); }
        int s = (int) ((left + 999) / 1000);
        String foot = noticeKind == 2 ? String.format(java.util.Locale.US, "Waiting: %d:%02d. Hold B to stop waiting", s / 60, s % 60) : "B: OK";
        android.text.SpannableStringBuilder t = new android.text.SpannableStringBuilder(noticeTitle); t.setSpan(new android.text.style.RelativeSizeSpan(1.3f), 0, t.length(), 0);
        t.append("\n").append(noticeText).append("\n\n").append(foot);
        noticeView.setText(t); noticeView.setVisibility(View.VISIBLE); noticeView.bringToFront(); ui.postDelayed(noticeTick, 250);
    }

    // ---------- the settings menu ----------
    @Override
    public void onInfo(String json) {
        lastRxMs = System.currentTimeMillis();
        try {
            JSONObject o = new JSONObject(json);
            final int note = o.optInt("note", 0); ui.post(() -> showNote(note));
            if (o.has("note") && o.length() == 1) return;   // (only this)
            if (o.optInt("done", 0) > 0) getSharedPreferences(LauncherActivity.PREFS, MODE_PRIVATE).edit().putBoolean("bonus", true).apply();   // the credits were reached together: Quick Match may offer the bonus episode
            final double k = o.optDouble("fov", 1), mn = o.optDouble("fov_min", -0.6), mx = o.optDouble("fov_max", 3), ac = o.optDouble("across", 0), gm = o.optDouble("game_across", 0);
            mySide = o.optInt("side", mySide);
            final boolean alone = o.optInt("pads", 1) < 2;
            ui.post(() -> { boolean h = alone && small != null && bottom == null && getIntent().getBooleanExtra("gamepad", false); if (h == homeSwap) return; homeSwap = h; if (!viewChosen) { wantSwap = h; applyWanted("two controllers: " + !alone); } });   // two handhelds: the TV shows both, each starts with its own view
            final double k2 = o.optDouble("fov2", Double.NaN), ac2 = o.optDouble("across2", 0);
            final boolean fs = o.optInt("fs", 0) != 0; final double df = o.optDouble("fov_default", Double.NaN);
            ui.post(() -> { if (!Double.isNaN(df)) fovDef = df; else if (!prefs.contains(LauncherActivity.P_FOV)) fovDef = k;
                boolean had = bothFov(); fovK2 = k2; across2 = ac2; if (bothFov() && !had) sendFovs(false);
                fovK = k; fovMin = mn; fovMax = mx; infoAcross = ac; infoGame = gm; infoFs = fs; showFov(); });
        } catch (Exception ignored) { }
    }

    // (24 Dec) On two screens each screen has its own field of view, when the host lets this device set both views (INFO "fov2": it is the game's controller and nobody else looks at the
    // other view). The value stays with the screen: P_FOV the top (or only) one, P_FOV2 the bottom one; after L3 the players' views change places and take the other value
    private double fovK2 = Double.NaN, across2;
    private boolean bothFov() { return bottom != null && !Double.isNaN(fovK2); }
    private String fovText(double across, double k) { return infoFs && across > 0 ? String.format(java.util.Locale.US, "%.0f°", across) : String.format(java.util.Locale.US, "%.1f", k); }
    private String fovJson(String key) { return prefs.contains(key) ? String.format(java.util.Locale.US, "%.2f", prefs.getFloat(key, 1f)) : "null"; }
    private void sendFovs(boolean all) {   // all: also the ones with nothing saved (null: the host's default)
        if (client == null) return;
        String top = fovJson(LauncherActivity.P_FOV), bot = fovJson(LauncherActivity.P_FOV2);
        if (!bothFov()) { if (all || !top.equals("null")) client.sendSettings("{\"fov\":" + top + "}"); return; }
        if (all || !top.equals("null") || !bot.equals("null")) client.sendSettings("{\"fov\":" + (swapped ? bot : top) + ",\"fov2\":" + (swapped ? top : bot) + "}");
    }
    private void showFov() {
        boolean two = bothFov(), x = two && swapped;
        String line = fovText(x ? across2 : infoAcross, x ? fovK2 : fovK);
        menu.setFov2(two ? fovText(x ? infoAcross : across2, x ? fovK : fovK2) : null);
        String more = String.format(java.util.Locale.US, "Setting %.1f (this host's default: %.1f; 1.0 = the whole height of the split view%s). Lower values bring the view closer; higher values show more.",
                fovK, fovDef, infoGame > 0 ? String.format(java.util.Locale.US, "; the game's own view is %.0f°, setting 0", infoGame) : "");
        if (!infoFs) more += "\nApplies during play while each player has a full-screen view, but not in menus or cutscenes.";
        menu.setFov(line, more);
    }

    private void openMenu() {
        if (menuOpen) return;
        menuOpen = true;
        menuKeysHeld = padState.buttons;
        padState.clear(); touch.releaseAll(); touchState.clear(); menuHatX = 0; menuHatY = 0; menuStickX = 0; menuStickY = 0;
        sendPadIfNeeded(true);   // the game sees this player let go of everything
        menu.reset(); showFov(); showToggles();
        menuBox.setVisibility(View.VISIBLE); menuBox.bringToFront(); menuBox.setTranslationX(-menuBox.getLayoutParams().width); menuBox.animate().translationX(0).setDuration(160).start(); menuBox.scrollTo(0, 0);
        menu.requestFocus(); menuBox.post(() -> menuBox.scrollTo(0, 0));   // (the focus had scrolled it down)
        if (client != null && !client.isClosed()) { client.sendSettings("{\"info\":1}"); client.ping(); }   // fresh INFO once on menu open
    }

    @Override
    public void closeMenu() {
        if (!menuOpen) return;
        menuOpen = false;
        menuKeysHeld |= padState.buttons; padState.buttons = 0;
        menuBox.setVisibility(View.GONE);
        immersive();
    }

    @Override public void leaveGame() { finish(); }
    @Override public void quitApp() {   // the launcher under this screen goes too: nothing is left in the recent apps (the task's own finishing ends the connection as Leave does)
        finish();
        for (android.app.ActivityManager.AppTask t : ((android.app.ActivityManager) getSystemService(ACTIVITY_SERVICE)).getAppTasks()) try { t.finishAndRemoveTask(); } catch (RuntimeException e) { /* it is gone already */ }
    }

    @Override public void touchStep(int dir) {   // the menu's On-screen controls row: Auto / On / Off, saved as the launcher's choice
        String[] modes = {"auto", "on", "off"}; int i = java.util.Arrays.asList(modes).indexOf(touchMode); if (i < 0) i = 0;
        touchMode = modes[(i + dir + 3) % 3]; prefs.edit().putString(LauncherActivity.P_TOUCH, touchMode).apply();
        touch.setVisibility(touchMode.equals("off") ? View.GONE : View.VISIBLE); showToggles();
    }
    @Override public void camStep(int dir) { int v = Math.max(30, Math.min(100, prefs.getInt(LauncherActivity.P_CAM, 72) + dir * 2)); prefs.edit().putInt(LauncherActivity.P_CAM, v).apply(); touch.setCamSpeed(v); showToggles(); }
    @Override public void hudToggle() { boolean on = !prefs.getBoolean(LauncherActivity.P_HUD, true); prefs.edit().putBoolean(LauncherActivity.P_HUD, on).apply(); if (!on && gotKey) status.setText(""); showToggles(); }
    @Override public void nintendoToggle() { String[] o = {"auto", "place", "letter"}; int i = java.util.Arrays.asList(o).indexOf(layout); layout = o[(i + 1) % 3]; prefs.edit().putString(LauncherActivity.P_LAYOUT, layout).apply(); byName(null); showToggles(); }
    private void showToggles() { menu.setToggles(touchMode.equals("on") ? "On" : touchMode.equals("off") ? "Off" : "Auto", prefs.getInt(LauncherActivity.P_CAM, 72), prefs.getBoolean(LauncherActivity.P_HUD, true), layout.equals("place") ? "Nintendo" : layout.equals("letter") ? "Xbox" : "Auto"); }

    @Override
    public void fovStep(int dir) { stepFov(dir, false); }
    @Override public void fov2Step(int dir) { stepFov(dir, true); }
    private void stepFov(int dir, boolean low) {
        boolean second = bothFov() && low != swapped;   // which of the host's two values this screen shows now
        double k = Math.max(fovMin, Math.min(fovMax, Math.round(((second ? fovK2 : fovK) + dir * 0.1) * 10) / 10.0));
        if (second) fovK2 = k; else fovK = k;
        prefs.edit().putFloat(low ? LauncherActivity.P_FOV2 : LauncherActivity.P_FOV, (float) k).apply();
        sendFovs(false); showFov();
    }

    @Override
    public void fovDefault() {
        fovK = fovDef; if (bothFov()) fovK2 = fovDef;   // (the host's INFO that follows has the last word)
        prefs.edit().remove(LauncherActivity.P_FOV).remove(LauncherActivity.P_FOV2).apply();
        sendFovs(true);
        showFov();
    }

    /** A controller key while the menu is open: navigation, never the game. */
    private boolean menuKey(KeyEvent e) {
        int code = e.getKeyCode();
        long bit = buttonFor(code);
        if (code == KeyEvent.KEYCODE_BACK) bit = nintendoLayout ? Pad.B : Pad.A;
        if (e.getAction() == KeyEvent.ACTION_UP) { menuKeysHeld &= ~bit; padState.buttons &= ~bit; return true; }
        if (e.getAction() != KeyEvent.ACTION_DOWN) return true;
        if (e.getRepeatCount() > 0 && bit != Pad.LEFT && bit != Pad.RIGHT && bit != Pad.UP && bit != Pad.DOWN) return true;   // a held key repeats: only the d-pad steps again
        padState.buttons |= bit;
        if ((padState.buttons & COMBO) == COMBO && (menuKeysHeld & COMBO) == 0) { closeMenu(); return true; }
        if (bit == Pad.UP) menu.nav(SettingsMenu.UP);
        else if (bit == Pad.DOWN) menu.nav(SettingsMenu.DOWN);
        else if (bit == Pad.LEFT) menu.nav(SettingsMenu.LEFT);
        else if (bit == Pad.RIGHT) menu.nav(SettingsMenu.RIGHT);
        else if (bit == Pad.A || code == KeyEvent.KEYCODE_DPAD_CENTER || code == KeyEvent.KEYCODE_ENTER) menu.nav(SettingsMenu.OK);
        else if (bit == Pad.B) menu.nav(SettingsMenu.BACK);
        return true;
    }

    /** A hat d-pad or the left stick while the menu is open: one step per push. */
    private void menuMotion(MotionEvent e) {
        float hx = e.getAxisValue(MotionEvent.AXIS_HAT_X), hy = e.getAxisValue(MotionEvent.AXIS_HAT_Y), sy = e.getAxisValue(MotionEvent.AXIS_Y), sx = e.getAxisValue(MotionEvent.AXIS_X);
        if (hy != menuHatY) { if (hy < -0.5f) menu.nav(SettingsMenu.UP); else if (hy > 0.5f) menu.nav(SettingsMenu.DOWN); menuHatY = hy; }
        if (hx != menuHatX) { if (hx < -0.5f) menu.nav(SettingsMenu.LEFT); else if (hx > 0.5f) menu.nav(SettingsMenu.RIGHT); menuHatX = hx; }
        int ys = sy < -0.6f ? -1 : sy > 0.6f ? 1 : Math.abs(sy) < 0.3f ? 0 : (int) menuStickY;
        if (ys != (int) menuStickY) { if (ys < 0) menu.nav(SettingsMenu.UP); else if (ys > 0) menu.nav(SettingsMenu.DOWN); menuStickY = ys; }
        int xs = sx < -0.6f ? -1 : sx > 0.6f ? 1 : Math.abs(sx) < 0.3f ? 0 : menuStickX;
        if (xs != menuStickX) { if (xs < 0) menu.nav(SettingsMenu.LEFT); else if (xs > 0) menu.nav(SettingsMenu.RIGHT); menuStickX = xs; }
    }
    private int menuStickX;

    /** Select and Start as the game sees them: each from 150 ms after its press (a shorter tap still reaches it then, for 100 ms). */
    private long comboView(long held, long now) {
        long out = held & ~COMBO;
        for (int i = 0; i < 2; i++) {
            long b = i == 0 ? Pad.MINUS : Pad.PLUS;
            if (((held & b) != 0 && now - comboDownAt[i] >= HOLD_MS) || now < comboTapEnd[i]) out |= b;
        }
        return out;
    }


    private void decodeVideo0(boolean key, long ptsUs, byte[] data, int off, int len) {
        synchronized (codecLock) {
            if (!surfaceReady) return;
            if (codec == null) { if (!key) return; startCodec(); }
            MediaCodec c = codec; if (c == null) return;
            if (!gotKey && !key) return;
            try {
                int i = c.dequeueInputBuffer(40000);   // (its own feeder thread: waiting here never holds the network reader)
                if (i < 0) { drops++; client.requestKeyFrame(); gotKey = false; return; }   // decoder backed up: skip to the next key frame
                ByteBuffer in = c.getInputBuffer(i);
                if (in == null || in.capacity() < len) { c.queueInputBuffer(i, 0, 0, ptsUs, 0); client.requestKeyFrame(); return; }
                in.clear(); in.put(data, off, len);
                qT[(qi++) & 63] = ptsUs; qW[(qi - 1) & 63] = System.nanoTime();
                c.queueInputBuffer(i, 0, len, ptsUs, key ? MediaCodec.BUFFER_FLAG_KEY_FRAME : 0);
                gotKey = true;
            } catch (Exception e) {
                stopCodec();
                client.requestKeyFrame();
            }
        }
    }

    // ---------- sound ----------
    private void startAudio() {
        int min = AudioTrack.getMinBufferSize(48000, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT);
        AudioTrack.Builder b = new AudioTrack.Builder()
                .setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
                .setAudioFormat(new AudioFormat.Builder().setSampleRate(48000).setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
                .setBufferSizeInBytes(Math.max(min * 2, 48000 * 4 * 80 / 1000))   // (80 ms: 50 ms crackled with two video streams decoding, 29 Nov)
                .setTransferMode(AudioTrack.MODE_STREAM);
        if (Build.VERSION.SDK_INT >= 26) b.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY);
        audio = b.build();
        audio.play();
        audioThread = new Thread(() -> {
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_URGENT_AUDIO);   // (Java's MAX_PRIORITY means little on Android: the video feeders competed with it)
            try {
                while (!Thread.interrupted()) {
                    byte[] pcm = audioQ.take();
                    audio.write(pcm, 0, pcm.length);
                }
            } catch (InterruptedException ignored) { }
        }, "share-audio");
        audioThread.setPriority(Thread.MAX_PRIORITY);
        audioThread.start();
    }

    @Override
    public void onAudio(long ptsUs, byte[] pcm, int off, int len) {
        lastRxMs = System.currentTimeMillis();
        audOpus = false; audPk.incrementAndGet(); audBytes.addAndGet(len);
        byte[] copy = new byte[len];
        System.arraycopy(pcm, off, copy, 0, len);
        if (!audioQ.offer(copy)) { audioQ.poll(); audioQ.offer(copy); }   // behind: drop the oldest 10 ms
    }

    private volatile boolean linkUsed;
    private OpusDec opus; private boolean opusFailed; private volatile boolean audOpus;
    private final java.util.concurrent.atomic.AtomicInteger audPk = new java.util.concurrent.atomic.AtomicInteger(), audBytes = new java.util.concurrent.atomic.AtomicInteger(), audPcm = new java.util.concurrent.atomic.AtomicInteger();
    // Rumble (views plan): RUMBLE from the host, the strength of this player's motors; the device's vibrator follows it (Rumble off in the launcher: nothing)
    private android.os.Vibrator vib; private int rumbleLast = -1;
    @Override public void onRumble(int strength) {
        if (!prefs.getBoolean(LauncherActivity.P_RUMBLE, true)) return;
        int v = strength * prefs.getInt(LauncherActivity.P_RUMBLE_GAIN, 100) / 100; if (v == rumbleLast) return; rumbleLast = v;
        android.util.Log.i("share-rumble", "rumble " + strength + " -> " + v);
        if (vib == null) { android.os.VibratorManager vm = (android.os.VibratorManager) getSystemService(VIBRATOR_MANAGER_SERVICE); vib = vm != null ? vm.getDefaultVibrator() : null; }
        if (vib == null || !vib.hasVibrator()) return;
        if (v <= 0) vib.cancel(); else vib.vibrate(android.os.VibrationEffect.createOneShot(5000, Math.max(1, Math.min(255, v))));   // (held until the next change)
    }
    @Override
    public void onAudioOpus(long ptsUs, byte[] pkt, int off, int len) {   // online GameShare sound (reader thread)
        lastRxMs = System.currentTimeMillis();
        if (opus == null && !opusFailed) { try { opus = new OpusDec(); } catch (Exception e) { opusFailed = true; android.util.Log.w("share", "no Opus decoder: " + e); } }
        audOpus = true; audPk.incrementAndGet(); audBytes.addAndGet(len);
        if (opus == null) return;
        byte[] pcm = opus.decode(pkt, off, len);
        if (pcm != null) audPcm.addAndGet(pcm.length);
        if (pcm != null && !audioQ.offer(pcm)) { audioQ.poll(); audioQ.offer(pcm); }
    }

    @Override public void onPong(long rttUs) { lastRxMs = System.currentTimeMillis(); rttMs = rttUs / 1000; }

    @Override
    public void onClosed(String why) {
        ui.post(() -> lost(why));
    }

    // (23 Dec) A dropped connection (a Wi-Fi disturbance of a second or two) no longer ends the session: tried again for RECONNECT_MS, and back to the menu only when
    // that fails, when the host refuses for 3 s (its game has ended), or when a new connection is lost at once (another device took this place: two devices never fight over it)
    private static final long RECONNECT_MS = 15000;
    private volatile boolean everConnected, reconnecting;
    private String host; private int port;
    private long reconnectedMs;

    private void lost(String why) {   // on the UI thread
        if (autoReturning || reconnecting) return;
        android.util.Log.i("share", "connection lost: " + why);
        connected = false; ShareClient old = client; if (old != null) old.close();
        if (linkUsed || !everConnected || System.currentTimeMillis() - reconnectedMs < 5000) { giveUp(why); return; }
        reconnecting = true; gotKey = false; gotKey2 = false; rttMs = -1; onRumble(0); noticeKind = 0; drawNotice();
        status.setText("Connection lost, reconnecting…");
        new Thread(() -> {
            long t0 = System.currentTimeMillis(), refused = 0; String err = why;
            while (System.currentTimeMillis() - t0 < RECONNECT_MS && !isFinishing() && !isDestroyed()) {
                ShareClient c = new ShareClient(this);
                try {
                    c.connect(host, port, "Android " + Build.MANUFACTURER + " " + Build.MODEL);
                    client = c; lastRxMs = System.currentTimeMillis();
                    android.util.Log.i("share", "reconnected after " + (lastRxMs - t0) + " ms");
                    ui.post(() -> { reconnecting = false; reconnectedMs = System.currentTimeMillis(); connected = true; lastSent.clear();
                        // what onHello sends went to the old client if HELLO came first
                        sendPan(); sendView1(true); sendFovs(false);
                        c.requestKeyFrame(); sendPadIfNeeded(true); });
                    return;
                } catch (Exception e) {
                    c.close(); err = String.valueOf(e.getMessage()); long now = System.currentTimeMillis();
                    boolean no = e instanceof java.net.ConnectException && err.contains("ECONNREFUSED");
                    if (!no) refused = 0; else if (refused == 0) refused = now; else if (now - refused >= 3000) break;
                }
                try { Thread.sleep(500); } catch (InterruptedException e) { break; }
            }
            final String last = err; ui.post(() -> { reconnecting = false; giveUp(last); });
        }, "share-reconnect").start();
    }

    private void giveUp(String why) {
        if (autoReturning) return;
        autoReturning = true;
        android.util.Log.i("share", "back to the menu: " + why);
        fail("Disconnected (" + why + "). Returning to menu…");
        ui.postDelayed(returnToMenu, everConnected && !linkUsed ? 1000 : 3000);
    }

    // ---------- input ----------
    @Override
    public void onTouchState(Pad.State s) { touchState.set(s); sendPadIfNeeded(true); }

    private void sendPadIfNeeded(boolean changedOnly) {
        if (client == null || client.isClosed()) return;
        long now = System.currentTimeMillis();
        Pad.State.merge(padState, touchState, merged);
        if (menuOpen) merged.clear();
        else merged.buttons = viewKeys((comboView(padState.buttons, now) & ~menuKeysHeld) | touchState.buttons);
        boolean changed = !merged.same(lastSent);
        if (changed || (!changedOnly && (!merged.idle() || now - lastSendMs > 1000) && now - lastSendMs >= 90)) {
            lastSent.set(merged); lastSendMs = now;
            final Pad.State snap = new Pad.State(); snap.set(merged);
            client.sendPad(snap);   // queued on the client's sender thread: never blocks the UI thread, keeps the order
        }
    }

    private static boolean fromGamepad(int src) {
        return (src & InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD || (src & InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK
                || (src & InputDevice.SOURCE_DPAD) == InputDevice.SOURCE_DPAD;
    }

    /** Android's gamepad keys by position (A is the bottom face button) to the Switch's (A is the right one); the Nintendo setting keeps the labels instead. */
    private long buttonFor(int code) {
        switch (code) {
            case KeyEvent.KEYCODE_BUTTON_A: return nintendoLayout ? Pad.A : Pad.B;
            case KeyEvent.KEYCODE_BUTTON_B: return nintendoLayout ? Pad.B : Pad.A;
            case KeyEvent.KEYCODE_BUTTON_X: return nintendoLayout ? Pad.X : Pad.Y;
            case KeyEvent.KEYCODE_BUTTON_Y: return nintendoLayout ? Pad.Y : Pad.X;
            case KeyEvent.KEYCODE_BUTTON_L1: return Pad.L;
            case KeyEvent.KEYCODE_BUTTON_R1: return Pad.R;
            case KeyEvent.KEYCODE_BUTTON_L2: return Pad.ZL;
            case KeyEvent.KEYCODE_BUTTON_R2: return Pad.ZR;
            case KeyEvent.KEYCODE_BUTTON_THUMBL: return Pad.LS;
            case KeyEvent.KEYCODE_BUTTON_THUMBR: return Pad.RS;
            case KeyEvent.KEYCODE_BUTTON_START: return Pad.PLUS;
            case KeyEvent.KEYCODE_BUTTON_SELECT: return Pad.MINUS;
            case KeyEvent.KEYCODE_DPAD_UP: return Pad.UP;
            case KeyEvent.KEYCODE_DPAD_DOWN: return Pad.DOWN;
            case KeyEvent.KEYCODE_DPAD_LEFT: return Pad.LEFT;
            case KeyEvent.KEYCODE_DPAD_RIGHT: return Pad.RIGHT;
            default: return 0;
        }
    }

    // (11 Dec) input counts for the share-stats line: pad presses, stick/trigger events, keys the stream did not map (last code)
    private int inKeys, inMoves, inUnmapped, inLastUnmapped;
    @Override
    public boolean dispatchKeyEvent(KeyEvent e) {
        if (e.getAction() == KeyEvent.ACTION_DOWN && fromGamepad(e.getSource())) byName(e.getDevice());
        int code = e.getKeyCode();
        if (code == KeyEvent.KEYCODE_BACK && !fromGamepad(e.getSource())) return super.dispatchKeyEvent(e);   // the phone's Back leaves the stream
        if (code == KeyEvent.KEYCODE_BUTTON_MODE) {   // Home / guide on the pad: back to the launcher (a long press on a handheld's own key)
            if (e.getAction() == KeyEvent.ACTION_UP) finish();
            return true;
        }
        if (menuOpen) return menuKey(e);
        long bit = buttonFor(code);
        if (code == KeyEvent.KEYCODE_BACK) bit = nintendoLayout ? Pad.B : Pad.A;   // some pads send B as Back
        if (bit == 0) { if (e.getAction() == KeyEvent.ACTION_DOWN) { inUnmapped++; inLastUnmapped = code; } return super.dispatchKeyEvent(e); }
        if (e.getAction() == KeyEvent.ACTION_DOWN && e.getRepeatCount() == 0) inKeys++;
        long now = System.currentTimeMillis();
        int ci = bit == Pad.MINUS ? 0 : bit == Pad.PLUS ? 1 : -1;
        if (e.getAction() == KeyEvent.ACTION_DOWN) {
            if (ci >= 0 && (padState.buttons & bit) == 0) comboDownAt[ci] = now;
            padState.buttons |= bit;
            if ((padState.buttons & COMBO) == COMBO) { openMenu(); return true; }
        } else if (e.getAction() == KeyEvent.ACTION_UP) {
            if (ci >= 0 && (padState.buttons & bit) != 0 && now - comboDownAt[ci] < HOLD_MS) comboTapEnd[ci] = comboDownAt[ci] + HOLD_MS + 100;   // a quick tap: the game gets it late
            padState.buttons &= ~bit; menuKeysHeld &= ~bit;
        }
        gamepadUsed();
        sendPadIfNeeded(true);
        return true;
    }

    @Override
    public boolean dispatchGenericMotionEvent(MotionEvent e) {
        if (!fromGamepad(e.getSource()) || e.getAction() != MotionEvent.ACTION_MOVE) return super.dispatchGenericMotionEvent(e);
        if (menuOpen) { menuMotion(e); return true; }
        inMoves++;
        InputDevice d = e.getDevice();
        padState.lx = Pad.axis(dead(d, e, MotionEvent.AXIS_X));
        padState.ly = -Pad.axis(dead(d, e, MotionEvent.AXIS_Y));
        padState.rx = Pad.axis(dead(d, e, MotionEvent.AXIS_Z));
        padState.ry = -Pad.axis(dead(d, e, MotionEvent.AXIS_RZ));
        float lt = Math.max(e.getAxisValue(MotionEvent.AXIS_LTRIGGER), e.getAxisValue(MotionEvent.AXIS_BRAKE));
        float rt = Math.max(e.getAxisValue(MotionEvent.AXIS_RTRIGGER), e.getAxisValue(MotionEvent.AXIS_GAS));
        if (lt > 0.4f) padState.buttons |= Pad.ZL; else if (lt < 0.25f && hasAxis(d, MotionEvent.AXIS_LTRIGGER, MotionEvent.AXIS_BRAKE)) padState.buttons &= ~Pad.ZL;
        if (rt > 0.4f) padState.buttons |= Pad.ZR; else if (rt < 0.25f && hasAxis(d, MotionEvent.AXIS_RTRIGGER, MotionEvent.AXIS_GAS)) padState.buttons &= ~Pad.ZR;
        float hx = e.getAxisValue(MotionEvent.AXIS_HAT_X), hy = e.getAxisValue(MotionEvent.AXIS_HAT_Y);
        if (hx != hatX || hy != hatY) {   // a hat d-pad (keys clear their own bits)
            padState.buttons &= ~(Pad.LEFT | Pad.RIGHT | Pad.UP | Pad.DOWN);
            if (hx < -0.5f) padState.buttons |= Pad.LEFT; else if (hx > 0.5f) padState.buttons |= Pad.RIGHT;
            if (hy < -0.5f) padState.buttons |= Pad.UP; else if (hy > 0.5f) padState.buttons |= Pad.DOWN;
            hatX = hx; hatY = hy;
        }
        if (!padState.idle()) gamepadUsed();
        sendPadIfNeeded(true);
        return true;
    }

    private static boolean hasAxis(InputDevice d, int a, int b) { return d != null && (d.getMotionRange(a) != null || d.getMotionRange(b) != null); }

    private static float dead(InputDevice d, MotionEvent e, int axis) {
        float v = e.getAxisValue(axis);
        InputDevice.MotionRange r = d != null ? d.getMotionRange(axis, e.getSource()) : null;
        float flat = r != null ? Math.max(r.getFlat(), 0.06f) : 0.1f;
        return Math.abs(v) <= flat ? 0f : v;
    }

    /** Auto mode: a physical controller hides the on-screen controls; touching the screen brings them back. */
    private void gamepadUsed() {
        if (touchMode.equals("auto") && touch.getVisibility() == View.VISIBLE) ui.post(() -> { touch.releaseAll(); touch.setVisibility(View.GONE); });
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent e) {
        if (menuOpen) {   // outside the panel: close it
            if (e.getActionMasked() == MotionEvent.ACTION_DOWN && !inside(menu, e) ) { closeMenu(); return true; }
            return super.dispatchTouchEvent(e);
        }
        if (e.getActionMasked() == MotionEvent.ACTION_DOWN && inside(gear, e)) return super.dispatchTouchEvent(e);
        if (small != null && viewMode == 1 && e.getActionMasked() == MotionEvent.ACTION_DOWN && inside(small, e)) { swapView("touch"); return true; }   // (the small picture: swap)
        if (touchMode.equals("auto") && touch.getVisibility() != View.VISIBLE && e.getActionMasked() == MotionEvent.ACTION_DOWN) { touch.setVisibility(View.VISIBLE); return true; }
        return super.dispatchTouchEvent(e);
    }

    private static boolean inside(View v, MotionEvent e) {
        int[] at = new int[2]; v.getLocationOnScreen(at);
        float x = e.getRawX(), y = e.getRawY();
        return v.getVisibility() == View.VISIBLE && x >= at[0] && x < at[0] + v.getWidth() && y >= at[1] && y < at[1] + v.getHeight();
    }

    @Override
    protected void onPause() {
        super.onPause();
        padState.clear(); touch.releaseAll(); sendPadIfNeeded(true);
    }

    // (10 Dec) Leaving the stream (Home, the app switcher) ends it: before, the connection, the sound and the bottom screen's window stayed up while the app
    // was in the background, and closing it from the launcher's recent apps did not take (the window on the second display kept the app alive)
    @Override
    protected void onStop() {
        super.onStop();
        if (!isChangingConfigurations() && !isFinishing()) {
            if (second != null) { try { second.dismiss(); } catch (Exception ignored) { } second = null; bottom = null; surface2 = null; surface2Ready = false; }
            finish();
        }
    }

    @Override
    protected void onDestroy() { wifiAwake(false);
        super.onDestroy();
        ui.removeCallbacks(tick);
        ui.removeCallbacks(returnToMenu);
        if (client != null) client.close();
        feeding = false; stopCodec(); stopCodec2();
        try { unregisterReceiver(apRx); } catch (Exception ignored) { }
        if (second != null) { try { second.dismiss(); } catch (Exception ignored) { } second = null; }
        if (audioThread != null) audioThread.interrupt();
        if (opus != null) { opus.release(); opus = null; }
        if (audio != null) { try { audio.stop(); } catch (Exception ignored) { } audio.release(); }
        android.os.Process.killProcess(android.os.Process.myPid());   // (10 Dec) always: this activity's own process (":stream"), so nothing of the stream outlives it (the launcher keeps running)
    }
}
