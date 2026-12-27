package com.orbitals.share;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.net.nsd.NsdManager;
import android.net.nsd.NsdServiceInfo;
import android.net.wifi.WifiManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.view.Gravity;
import android.view.InputDevice;
import android.view.View;
import android.view.ViewGroup;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InterfaceAddress;
import java.net.NetworkInterface;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.Collections;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Picks the host (found on the network by Bonjour, or typed) and the controls: on-screen controls Auto (hidden while a controller is in use) / On / Off (for handhelds
 * with their own controls, such as the Android handhelds), their opacity, and the button layout. Works with a gamepad alone: every control takes focus.
 */
public final class LauncherActivity extends Activity {
    static final String PREFS = "share", P_TOUCH = "touch", P_NINTENDO = "nintendo", P_LAYOUT = "pad_layout", P_OPACITY = "opacity", P_CAM = "cam_speed", P_LAST = "last_host", P_FOV = "fov", P_FOV2 = "fov2", P_PAN = "pan", P_OVERLAY = "overlay", P_LETTERBOX2 = "letterbox2", P_RUMBLE = "rumble", P_RUMBLE_GAIN = "rumble_gain", P_HUD = "hud";
    private static final String SERVICE = "_dmshare._tcp";

    private SharedPreferences prefs;
    private NsdManager nsd;
    private NsdManager.DiscoveryListener discovery;
    private WifiManager.MulticastLock mcast;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final Map<String, String[]> nsdFound = new LinkedHashMap<>();   // name -> {host, port, online}
    private final Map<String, String[]> udpFound = new LinkedHashMap<>();   // host:port -> {name, host, port, online, lastSeenMs}
    private final ArrayDeque<NsdServiceInfo> toResolve = new ArrayDeque<>();
    private boolean resolving;
    private volatile boolean udpDiscoverRunning;
    private volatile DatagramSocket udpDiscoverSock;
    private Thread udpDiscoverThread;
    private EditText address;

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        prefs = getSharedPreferences(PREFS, MODE_PRIVATE | MODE_MULTI_PROCESS);   // (10 Dec) the stream runs in its own process (":stream") and writes these too
        // (local tests) am start -n com.orbitals.share/.LauncherActivity --es host <ip> [--ei port N] [--ez pan true|false]: straight to the stream
        String af = getIntent().getStringExtra("addfriend");   // (tests: --es addfriend Name=CODE)
        if (af != null && af.contains("=")) { String c = normaliseFriend(af.substring(af.indexOf('=') + 1)); if (c != null) try { org.json.JSONArray a = friends(prefs);
            a.put(new org.json.JSONObject().put("name", af.substring(0, af.indexOf('='))).put("code", c)); prefs.edit().putString(P_FRIENDS, a.toString()).apply(); } catch (org.json.JSONException e) { } }
        String ih = getIntent().getStringExtra("host"); if ((ih == null || ih.isEmpty()) && getIntent().hasExtra("code")) ih = "link";   // (tests: --es code <room code> [--es dht <ip:port>]: online GameShare)
        if (getIntent().hasExtra("dht")) prefs.edit().putString(P_DHT, getIntent().getStringExtra("dht") == null ? "" : getIntent().getStringExtra("dht")).apply();   // (tests: the local meeting point; --es dht "" clears it)
        if (ih != null && !ih.isEmpty()) {
            if (getIntent().hasExtra("smooth0")) StreamActivity.smooth0Ms = getIntent().getIntExtra("smooth0", 0);
            if (getIntent().hasExtra("smooth")) StreamActivity.smoothMs = getIntent().getIntExtra("smooth", 45);   // (tests: ms of smoothing, 0 = off)
            if (getIntent().hasExtra("single")) StreamActivity.forceSingle = getIntent().getBooleanExtra("single", false);   // (tests: as on a one-screen device)
            if (getIntent().hasExtra("overlay")) prefs.edit().putBoolean(P_OVERLAY, getIntent().getBooleanExtra("overlay", true)).apply();
            if (getIntent().hasExtra("udp")) ShareClient.udpEnabled = getIntent().getBooleanExtra("udp", true);   // (tests: --ez udp false = TCP only)
            if (getIntent().hasExtra("pan")) prefs.edit().putBoolean(P_PAN, getIntent().getBooleanExtra("pan", false)).apply();
            start(ih, getIntent().getIntExtra("port", 47800), ih);
        }
        nsd = (NsdManager) getSystemService(Context.NSD_SERVICE);
        Eclipse.load(this);
        android.util.DisplayMetrics dm = getResources().getDisplayMetrics(); dp = dm.density;
        u = Math.max(.8f, Math.min(1.35f, Math.min(dm.widthPixels / dp / 854f, dm.heightPixels / dp / 450f)));
        android.widget.FrameLayout root = new android.widget.FrameLayout(this);
        sky = new Eclipse.Sky(this); root.addView(sky, new ViewGroup.LayoutParams(-1, -1));
        content = new android.widget.FrameLayout(this); root.addView(content, new ViewGroup.LayoutParams(-1, -1));
        content.setOnApplyWindowInsetsListener((v, in) -> { v.setPadding(in.getSystemWindowInsetLeft(), in.getSystemWindowInsetTop(), in.getSystemWindowInsetRight(), in.getSystemWindowInsetBottom()); return in; });
        root.addOnLayoutChangeListener((v, l, t, r, b2, l0, t0, r0, b0) -> { boolean room = b2 - t - content.getPaddingBottom() > dm.heightPixels * .7f; for (String g : new String[]{"keys", "quit"}) { View k = content.findViewWithTag(g); if (k != null) k.setVisibility(room ? View.VISIBLE : View.INVISIBLE); } });   // (out of the way of the on-screen keyboard)
        setContentView(root);
        fake = getIntent().getIntExtra("fake", 0);   // (tests: --es page home|address|online|options|as|own [--ei tab N] [--ei fake N] = N made-up devices, for pictures)
        String pg = getIntent().getStringExtra("page"); if (pg != null && !pg.equals("home")) { chosen = new String[]{"Living room Mac", "192.0.2.1", "47800", "0"}; show(pg, getIntent().getIntExtra("tab", 0)); } else show("home", 0);
    }

    // ---------- the pages (Eclipse.java: the look of the Mac and iPhone launchers). Everything works with a controller alone: up / down choose, left / right change, A, B, L1 / R1 ----------
    private float dp, u; private int fake; private Eclipse.Sky sky; private android.widget.FrameLayout content;
    private String page = "home", searchNote; private int tab; private String[] tabs = {}, chosen;   // chosen: name, host, port, online
    private View picked; private Object pickedTag; private LinearLayout side;
    private int px(float v) { return Math.round(v * dp * u); }
    private interface Step { String go(int d); }   // 0: the value now; -1 / 1: the one before / after

    private TextView txt(String s, float size, Typeface f, int color) { TextView t = new TextView(this); t.setText(s); t.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, size * dp * u); t.setTypeface(f); t.setTextColor(color); t.setIncludeFontPadding(false); return t; }
    private void pick(View v) {
        if (picked == v) return;
        if (picked != null) { picked.setSelected(false); if (!(picked instanceof EditText)) picked.setFocusableInTouchMode(false); }
        picked = v; pickedTag = v == null ? null : v.getTag();
        // the marked row also holds the focus after a touch: otherwise Android uses up the first press of a controller to give the focus to something
        if (v != null) { v.setSelected(true); v.setFocusableInTouchMode(true); v.requestFocus(); }
        if (v != null && side != null && v.getTag(R_ABOUT) instanceof String[]) about((String[]) v.getTag(R_ABOUT));
    }
    private static final int R_ABOUT = 0x7f7f0001;
    private void about(String[] a) {
        side.removeAllViews(); TextView h = txt(a[0].toUpperCase(), 19, Eclipse.label, Eclipse.WHITE); side.addView(h);
        TextView t = txt(a[1], 15, Eclipse.text, Eclipse.TEXT); t.setLineSpacing(0, 1.18f); t.setPadding(0, px(8), 0, 0); side.addView(t);
    }
    private <T extends View> T focusable(T v, Object tag) { v.setTag(tag); v.setFocusable(true); v.setClickable(true); v.setDefaultFocusHighlightEnabled(false); v.setOnFocusChangeListener((w, on) -> { if (on) pick(w); }); return v; }
    private void first(View v) { pick(v); v.post(() -> { if (picked == v) v.requestFocus(); }); }

    private void show(String p, int t) {
        android.view.inputmethod.InputMethodManager im = (android.view.inputmethod.InputMethodManager) getSystemService(INPUT_METHOD_SERVICE); if (im != null) im.hideSoftInputFromWindow(content.getWindowToken(), 0);
        page = p; tab = t; tabs = new String[0]; side = null; picked = null; content.removeAllViews(); boolean h = p.equals("home");
        if (h) sky.place(.822f, .285f, .195f, 255); else sky.place(.93f, .93f, .22f, 72);
        switch (p) { case "address": pageAddress(); break; case "online": pageOnline(); break; case "options": pageOptions(); break; case "as": case "own": pageJoin(p.equals("own")); break; default: pageHome(); }
        // (27 Dec) the same place on every page, one tap; a controller reaches it with down / right like any row
        TextView q = txt("Quit", 17, Eclipse.label, Eclipse.WHITE); q.setPadding(px(22), px(8), px(22), px(8)); q.setBackground(new Eclipse.Slant(this, Eclipse.ROW, Eclipse.SEL, false)); q.setOnClickListener(w -> quitApp());
        android.widget.FrameLayout.LayoutParams ql = new android.widget.FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.END); ql.setMargins(0, 0, px(26), px(8)); content.addView(focusable(q, "quit"), ql);
    }

    private View item(String name, String sub, String tag, boolean compact, View.OnClickListener go) {
        LinearLayout l = new LinearLayout(this); l.setOrientation(LinearLayout.VERTICAL); l.setPadding(px(26), px(compact ? 5 : 7), px(16), px(compact ? 5 : 8));
        l.addView(txt(name, compact ? 19 : 22, Eclipse.label, Eclipse.WHITE)); if (sub != null && !compact) l.addView(txt(sub, 14, Eclipse.text, Eclipse.DIM));
        l.setBackground(new Eclipse.Slant(this, 0, 0xbf1b2c66, false)); l.setOnClickListener(go); return focusable(l, tag);
    }
    private Map<String, String[]> devices() {
        Map<String, String[]> merged = new LinkedHashMap<>();   // host:port -> {name, host, port, online}
        for (Map.Entry<String, String[]> e : nsdFound.entrySet()) { String[] v = e.getValue(); merged.put(v[0] + ":" + v[1], new String[]{e.getKey(), v[0], v[1], v.length > 2 ? v[2] : "0"}); }
        for (Map.Entry<String, String[]> e : udpFound.entrySet()) { String[] v = e.getValue(); merged.putIfAbsent(e.getKey(), new String[]{v[0], v[1], v[2], v[3]}); }
        if (fake > 0) { merged.clear(); String[] n = {"Living room Mac", "Sam's Mac", "Retroid Pocket 6", "iPhone", "Office Mac"}; for (int i = 0; i < fake; i++) merged.put("192.0.2." + i, new String[]{n[i % 5], "192.0.2." + i, "47800", i == 1 ? "1" : "0"}); }
        return merged;
    }
    private String shown = "";   // the devices on the page now: it is drawn again only when they change
    private static String key(Map<String, String[]> m) { StringBuilder b = new StringBuilder(); for (String[] v : m.values()) b.append(String.join("|", v)).append('\n'); return b.toString(); }
    private void render() { if (page.equals("home") && !key(devices()).equals(shown)) { Object keep = pickedTag; show("home", 0); View v = keep == null ? null : content.findViewWithTag(keep); if (v != null && !(shown.length() > 0 && "address".equals(keep))) first(v); } }

    private void pageHome() {
        Map<String, String[]> all = devices(); shown = key(all); boolean many = all.size() > 1;
        LinearLayout row = new LinearLayout(this); row.setPadding(px(34), 0, px(26), 0); content.addView(row, new ViewGroup.LayoutParams(-1, -1));
        LinearLayout menu = new LinearLayout(this); menu.setOrientation(LinearLayout.VERTICAL); menu.setPadding(0, px(12), 0, px(12));
        ScrollView sc = new ScrollView(this); sc.setVerticalScrollBarEnabled(false); sc.setFillViewport(true); LinearLayout mid = new LinearLayout(this); mid.setGravity(Gravity.CENTER_VERTICAL); mid.addView(menu, new LinearLayout.LayoutParams(-1, -2)); sc.addView(mid);
        row.addView(sc, new LinearLayout.LayoutParams(px(352), -1));
        TextView found = txt((all.isEmpty() ? "Looking for games…" : "Found in your home").toUpperCase(), 15, Eclipse.label, Eclipse.HEAD); found.setPadding(px(26), 0, 0, px(5)); menu.addView(found);
        LinearLayout.LayoutParams gap = new LinearLayout.LayoutParams(-1, -2); gap.bottomMargin = px(many ? 5 : 7);
        View top = null;
        java.util.Set<String> names = new java.util.HashSet<>(), twice = new java.util.HashSet<>(); for (String[] d : all.values()) if (!names.add(d[0])) twice.add(d[0]);
        for (String[] d : all.values()) {
            boolean on = "1".equals(d[3]); String nm = d[0].startsWith("Orbitals on ") ? d[0].substring(12) : d[0];
            // blue "At home": a game on this network (player 1 or 2); green "Online": a game in an online session (this device becomes the controller of its own player)
            View v = item(nm, (on ? "Online game: you control its own player" : "Play here as player 1 or 2") + (twice.contains(d[0]) ? " · " + d[1] : ""), "dev:" + d[1] + ":" + d[2], false, w -> { chosen = d; show(on ? "own" : "as", 0); });
            v.setBackground(new Eclipse.Slant(this, Eclipse.ROW, Eclipse.SEL, false)); TextView n = (TextView) ((LinearLayout) v).getChildAt(0); ((LinearLayout) v).removeView(n);
            LinearLayout l = new LinearLayout(this); l.setGravity(Gravity.CENTER_VERTICAL); n.setSingleLine(true); n.setEllipsize(android.text.TextUtils.TruncateAt.END); n.setMaxWidth(px(208)); l.addView(n, new LinearLayout.LayoutParams(-2, -2));
            TextView g = txt(on ? "Online" : "At home", 12.5f, Eclipse.semi, 0xffffffff); g.setPadding(px(12), px(2), px(12), px(2)); int c = on ? Eclipse.NET : Eclipse.HOME; g.setBackground(new Eclipse.Slant(this, c, c, false)); LinearLayout.LayoutParams gp = new LinearLayout.LayoutParams(-2, -2); gp.leftMargin = px(12); l.addView(g, gp);
            ((LinearLayout) v).addView(l, 0); v.setContentDescription(nm + ", " + g.getText()); menu.addView(v, gap); if (top == null) top = v;
        }
        if (all.isEmpty()) { TextView t = txt(searchNote != null ? searchNote : "Start Orbitals on the other device first, with \"Play with a phone or handheld\" switched on. Both devices must be on the same Wi-Fi network.", 15, Eclipse.text, Eclipse.TEXT); t.setLineSpacing(0, 1.15f); t.setPadding(px(26), 0, px(10), px(8)); menu.addView(t); }
        View a = item("Type a Local Address", "If your device is not listed", "address", many, w -> show("address", 0)); menu.addView(a, gap); if (top == null) top = a;
        menu.addView(item("Over the Internet", "Friends, room codes or Quick Match", "online", many, w -> show("online", 0)), gap);
        menu.addView(item("Options", "Controls, picture, updates and help", "options", many, w -> show("options", 0)), gap);

        LinearLayout hero = new LinearLayout(this); hero.setOrientation(LinearLayout.VERTICAL); hero.setGravity(Gravity.BOTTOM); hero.setPadding(px(22), 0, 0, px(62)); row.addView(hero, new LinearLayout.LayoutParams(0, -1, 1));
        TextView name = txt("Orbitals ExoLink", 40, Eclipse.logo, Eclipse.WHITE); name.setSingleLine(true); name.setAutoSizeTextTypeUniformWithConfiguration(px(20), px(40), 2, android.util.TypedValue.COMPLEX_UNIT_PX); hero.addView(name, new LinearLayout.LayoutParams(-1, px(50)));
        String ver = ""; try { ver = " · v" + getPackageManager().getPackageInfo(getPackageName(), 0).versionName; } catch (Exception e) { /* its own package is always there */ }
        TextView v = txt("IgnitionDread" + ver, 15.5f, Eclipse.semi, Eclipse.HEAD); v.setPadding(0, px(6), 0, px(24)); hero.addView(v);
        String hv = prefs.getString("host_version", ""); if (hv.matches("\\d{1,4}(\\.\\d{1,4}){1,3}") && Updater.newer(hv, Updater.version(this))) { TextView nv = txt("The other device has a newer version, " + hv + ". See Options, Update.", 13.5f, Eclipse.semi, Eclipse.HEAD); nv.setPadding(0, 0, 0, px(14)); hero.addView(nv); }   // (27 Dec) named by the last host; nobody else is asked
        LinearLayout chips = new LinearLayout(this); hero.addView(chips); chips.addView(chip("Wi-Fi", all.isEmpty() ? "Searching" : all.size() + " found", Eclipse.BLUE)); chips.addView(chip("Controller", hasGamepad() ? "Connected" : "None: touch", Eclipse.RED));
        if (hasGamepad()) keys("A  Choose      B  Quit");
        first(top);
    }
    private void keys(String s) { TextView k = txt(s, 13.5f, Eclipse.semi, Eclipse.DIM); android.widget.FrameLayout.LayoutParams lp = new android.widget.FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.END); lp.setMargins(0, 0, px(124), px(16)); k.setTag("keys"); content.addView(k, lp); }
    private View chip(String a, String b, int color) {
        LinearLayout l = new LinearLayout(this), t = new LinearLayout(this); t.setOrientation(LinearLayout.VERTICAL); View bar = new View(this); bar.setBackgroundColor(color); l.addView(bar, new LinearLayout.LayoutParams(px(3), -1)); t.setPadding(px(11), 0, px(30), 0);
        t.addView(txt(a, 13.5f, Eclipse.text, Eclipse.DIM)); t.addView(txt(b, 18, Eclipse.label, Eclipse.WHITE)); l.addView(t); return l;
    }

    /** Title, tabs, a list on the left (returned) and the chosen row's text on the right */
    private LinearLayout frame(String title, String[] about, String... tb) {
        tabs = tb; LinearLayout all = new LinearLayout(this); all.setOrientation(LinearLayout.VERTICAL); all.setPadding(px(34), px(12), px(34), 0); content.addView(all, new ViewGroup.LayoutParams(-1, -1));
        LinearLayout hd = new LinearLayout(this); hd.setGravity(Gravity.CENTER_VERTICAL); all.addView(hd, new LinearLayout.LayoutParams(-1, px(46)));
        TextView back = txt("‹  Back", 16, Eclipse.semi, Eclipse.DIM); back.setGravity(Gravity.CENTER_VERTICAL); back.setPadding(px(4), 0, px(16), 0); back.setClickable(true); back.setOnClickListener(w -> show("home", 0)); hd.addView(back, new LinearLayout.LayoutParams(-2, -1));
        TextView h = txt(title.toUpperCase(), 23, Eclipse.label, 0xffffffff); h.setSingleLine(true); h.setEllipsize(android.text.TextUtils.TruncateAt.END); h.setMaxWidth(px(tb.length > 0 ? 300 : 520)); h.setPadding(px(22), px(6), px(22), px(6)); h.setBackground(new Eclipse.Slant(this, Eclipse.RED, Eclipse.RED, false)); hd.addView(h);
        hd.addView(new View(this), new LinearLayout.LayoutParams(0, 1, 1));
        for (int i = 0; i < tb.length; i++) {
            final int n = i; TextView t = txt(tb[i].toUpperCase(), 16, Eclipse.label, i == tab ? 0xffffffff : Eclipse.DIM); t.setGravity(Gravity.CENTER); t.setPadding(px(11), 0, px(11), 0); t.setClickable(true); t.setOnClickListener(w -> show(page, n));
            if (i == tab) { android.graphics.drawable.LayerDrawable ld = new android.graphics.drawable.LayerDrawable(new Drawable[]{new Eclipse.Line(true)}); ld.setLayerGravity(0, Gravity.BOTTOM | Gravity.FILL_HORIZONTAL); ld.setLayerHeight(0, px(3)); t.setBackground(ld); }
            hd.addView(t, new LinearLayout.LayoutParams(-2, -1));
        }
        View rule = new View(this); rule.setBackground(new Eclipse.Line(false)); LinearLayout.LayoutParams rp = new LinearLayout.LayoutParams(-1, Math.max(1, px(1))); rp.topMargin = px(5); all.addView(rule, rp);
        LinearLayout two = new LinearLayout(this); all.addView(two, new LinearLayout.LayoutParams(-1, 0, 1));
        LinearLayout list = new LinearLayout(this); list.setOrientation(LinearLayout.VERTICAL); list.setPadding(0, px(12), 0, px(20)); ScrollView sc = new ScrollView(this); sc.setVerticalScrollBarEnabled(false); sc.addView(list); two.addView(sc, new LinearLayout.LayoutParams(0, -1, 1));
        LinearLayout r = new LinearLayout(this); LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(px(250), -2); lp.leftMargin = px(22); lp.topMargin = px(12); two.addView(r, lp);
        View bar = new View(this); bar.setBackgroundColor(Eclipse.BLUE); r.addView(bar, new LinearLayout.LayoutParams(px(4), -1)); side = new LinearLayout(this); side.setOrientation(LinearLayout.VERTICAL); side.setPadding(px(18), px(3), 0, px(3)); r.addView(side, new LinearLayout.LayoutParams(0, -2, 1));
        if (about != null) about(about);
        if (hasGamepad()) keys(tb.length > 0 ? "A  Choose      B  Back      L1 R1  Pages" : "A  Choose      B  Back");
        return list;
    }
    private void add(LinearLayout l, View v) { LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(-1, -2); p.bottomMargin = px(7); l.addView(v, p); }
    private void head(LinearLayout l, String s) { TextView t = txt(s.toUpperCase(), 16, Eclipse.label, Eclipse.HEAD); t.setPadding(px(2), px(4), 0, px(6)); l.addView(t); }
    private LinearLayout bare(String name, String[] about) {
        LinearLayout r = new LinearLayout(this); r.setGravity(Gravity.CENTER_VERTICAL); r.setMinimumHeight(px(46)); r.setPadding(px(24), 0, px(12), 0); r.setBackground(new Eclipse.Slant(this, Eclipse.ROW, Eclipse.SEL, true));
        if (name != null) r.addView(txt(name, 16, Eclipse.semi, Eclipse.WHITE), new LinearLayout.LayoutParams(0, -2, 1)); if (about != null) r.setTag(R_ABOUT, about); return r;
    }
    private View row(LinearLayout l, String name, String about, String button, View.OnClickListener go) {
        LinearLayout r = bare(name, about == null ? null : new String[]{name, about}); if (button != null) { TextView b = txt(button, 17, Eclipse.label, Eclipse.HEAD); b.setPadding(px(12), px(10), px(10), px(10)); r.addView(b); }
        focusable(r, name); r.setOnClickListener(w -> { pick(w); go.onClick(w); }); add(l, r); return r;
    }
    private View option(LinearLayout l, String name, String about, Step st) {
        LinearLayout r = bare(name, new String[]{name, about}); TextView a = txt("‹", 24, Eclipse.semi, Eclipse.HEAD), v = txt(st.go(0), 16, Eclipse.semi, Eclipse.HEAD), b = txt("›", 24, Eclipse.semi, Eclipse.HEAD);
        for (TextView t : new TextView[]{a, b}) { t.setGravity(Gravity.CENTER); r.addView(t, new LinearLayout.LayoutParams(px(38), px(46))); if (t == a) { v.setGravity(Gravity.CENTER); v.setMinWidth(px(76)); r.addView(v); } }
        java.util.function.IntConsumer go = d -> { v.setText(st.go(d)); r.setContentDescription(name + ", " + v.getText()); }; go.accept(0);
        a.setOnClickListener(w -> { pick(r); go.accept(-1); }); b.setOnClickListener(w -> { pick(r); go.accept(1); });
        focusable(r, name); r.setOnClickListener(w -> { if (picked == w) go.accept(1); else pick(w); });
        r.setOnKeyListener((w, k, e) -> { int d = k == android.view.KeyEvent.KEYCODE_DPAD_LEFT ? -1 : k == android.view.KeyEvent.KEYCODE_DPAD_RIGHT ? 1 : 0; if (d == 0) return false; if (e.getAction() == android.view.KeyEvent.ACTION_DOWN) go.accept(d); return true; });
        add(l, r); return r;
    }
    private View big(LinearLayout l, String name, View.OnClickListener go) {
        TextView b = txt(name.toUpperCase(), 19, Eclipse.label, 0xffffffff); b.setGravity(Gravity.CENTER); b.setPadding(px(28), px(11), px(28), px(11)); b.setBackground(new Eclipse.Slant(this, Eclipse.RED, 0xffff6673, false)); focusable(b, "go"); b.setOnClickListener(go);
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(-2, -2); p.gravity = Gravity.END; p.topMargin = px(4); l.addView(b, p); return b;
    }
    private EditText box(LinearLayout parent, String hint, String text, float weight, boolean code) {
        EditText e = new EditText(this); e.setHint(hint); e.setText(text); e.setTextColor(Eclipse.WHITE); e.setHintTextColor(Eclipse.DIM); e.setSingleLine(true); e.setTypeface(code ? Typeface.create(Typeface.MONOSPACE, Typeface.BOLD) : Eclipse.semi); e.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, (code ? 19 : 17) * dp * u);
        e.setInputType(InputType.TYPE_CLASS_TEXT | (code ? InputType.TYPE_TEXT_VARIATION_URI : InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS)); e.setPadding(px(24), px(11), px(20), px(11)); e.setBackground(new Eclipse.Slant(this, Eclipse.ROW, Eclipse.SEL, true)); e.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_DONE | android.view.inputmethod.EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        // the keyboard comes by A or a tap, not by itself when a controller moves over the field
        e.setShowSoftInputOnFocus(false); Runnable kb = () -> { android.view.inputmethod.InputMethodManager im = (android.view.inputmethod.InputMethodManager) getSystemService(INPUT_METHOD_SERVICE); e.requestFocus(); if (im != null) im.showSoftInput(e, 0); };
        e.setOnTouchListener((w, m) -> { if (m.getAction() == android.view.MotionEvent.ACTION_UP) w.post(kb); return false; });
        e.setOnKeyListener((w, k, ev) -> { if (k != android.view.KeyEvent.KEYCODE_BUTTON_A && k != android.view.KeyEvent.KEYCODE_DPAD_CENTER) return false; if (ev.getAction() == android.view.KeyEvent.ACTION_UP) kb.run(); return true; });
        e.setOnFocusChangeListener((w, on) -> { if (on) pick(w); }); LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(weight > 0 ? 0 : -1, -2, weight); if (weight > 0) p.rightMargin = px(6); else p.bottomMargin = px(7); parent.addView(e, p); return e;
    }
    private void say(String title, String text) { about(new String[]{title, text}); }

    private void pageAddress() {
        LinearLayout l = frame("Type a Local Address", new String[]{"Address", "Both devices must be on the same Wi-Fi network, not a guest network.\n\nOn a Mac, you can find the address in System Settings, under Wi-Fi, Details."}); head(l, "Address of the other device");
        address = box(l, "192.168.1.20", prefs.getString(P_LAST, ""), 0, true); address.setOnEditorActionListener((v, id, e) -> { connectTyped(); return true; }); View b = big(l, "Connect", w -> connectTyped()); first(address.getText().length() > 0 ? b : address);
    }
    private void pageJoin(boolean own) {
        String[] d = chosen; String nm = d[0].startsWith("Orbitals on ") ? d[0].substring(12) : d[0]; int port = Integer.parseInt(d[2]);
        LinearLayout l = frame(nm, null); head(l, own ? "This game is online" : "Play as");
        if (own) first(row(l, "Play its own player", "That device is already in an online game with someone elsewhere. You take control of its own player, and this handheld becomes its controller and second screen.\n\nThe online partner keeps their own player, so you cannot choose between player 1 and player 2.", "Join", w -> goOnline(d[1], port, d[0])));
        else { first(row(l, "Player 1", "This device is your main controller and second screen.", "Join", w -> go(d[1], port, d[0], true))); row(l, "Player 2", "You join as the second player.", "Join", w -> go(d[1], port, d[0], false)); }
    }
    static String layout(android.content.SharedPreferences p) { String v = p.getString(P_LAYOUT, p.getBoolean(P_NINTENDO, false) ? "letter" : "auto"); return v.equals("place") || v.equals("letter") ? v : "auto"; }   // (an older "swap" stays "letter")
    private String updateTo;   // the newer version that was found
    private void pageOptions() {
        final boolean up = Updater.available(this);   // without the updater there is no Update tab (27 Dec 2026: a tab of its own, not under Help)
        LinearLayout l = up ? frame("Options", null, "Controls", "Picture", "Update", "Help") : frame("Options", null, "Controls", "Picture", "Help"); View f;
        if (tab == 0) {
            String[][] modes = {{"auto", "Automatic"}, {"on", "Always"}, {"off", "Never"}};
            f = option(l, "On-screen buttons", "Automatic hides them while you use a controller. Choose Never on handhelds with built-in buttons.", d -> { int i = 0; for (int k = 0; k < 3; k++) if (modes[k][0].equals(prefs.getString(P_TOUCH, "auto"))) i = k; i = (i + d + 3) % 3; if (d != 0) prefs.edit().putString(P_TOUCH, modes[i][0]).apply(); return modes[i][1]; });
            option(l, "Button visibility", "Higher values make the buttons easier to see, but they cover more of the picture.", percent(P_OPACITY, 45, 10, 100)); option(l, "Controller layout", "Automatic: the cross confirms and the circle cancels on a PlayStation controller, A confirms and B cancels on an Xbox controller. Nintendo controllers and built-in buttons go by place: the right button confirms. Choose another layout if the buttons are the wrong way round.", d -> {
                String[] o = {"auto", "place", "letter"}; int i = java.util.Arrays.asList(o).indexOf(layout(prefs)); i = (i + d + 3) % 3; if (d != 0) prefs.edit().putString(P_LAYOUT, o[i]).apply(); return new String[]{"Automatic", "Nintendo layout", "Xbox layout"}[i]; });
            option(l, "Vibration", "Lets the game vibrate this device.", onOff(P_RUMBLE, true)); option(l, "Vibration strength", "100 % is the game's original strength.", percent(P_RUMBLE_GAIN, 100, 0, 100));
        } else if (tab == 1) {
            f = option(l, "Second screen: whole picture", "For devices with two screens. When on, the complete picture is shown with black bars. When off, it fills the screen and the sides are cut off.", onOff(P_LETTERBOX2, false));
            option(l, "Follow the other player", "If the other player's picture does not fit the screen, their character is kept in view instead of the centre of the picture.", onOff(P_PAN, false));
            option(l, "Frame rate and delay", "Shows the frame rate and the delay in milliseconds during play. Useful for bug reports.", onOff(P_HUD, true));
        } else if (tab == (up ? 3 : 2)) f = row(l, "Generate a bug report", "Creates a text with your device model, these options and the app's most recent messages. Addresses and codes are removed. You can read all of it first, and nothing is sent unless you share it.", "Make", w -> ProblemReport.show(this, prefs));
        else f = row(l, updateTo == null ? "Check for updates" : "Update to version " + updateTo, "You have version " + Updater.version(this) + ". ExoLink contacts GitHub only when you press this. Your settings and friends are kept.", updateTo == null ? "Check" : "Update", w -> {
            if (updateTo != null) { Updater.install(this, this::say); return; }
            say("Check for updates", "Looking for a newer version…");
            Updater.check(this, this::say, v -> { updateTo = v[0]; if (page.equals("options") && tab == 2) { show("options", 2); View b = content.findViewWithTag("Update to version " + v[0]); if (b != null) { pick(b); b.requestFocus(); } }
                say("Version " + v[0] + " is available", v[1].isEmpty() ? "Press Update to install it." : v[1]); }); });
        first(f);
    }
    private Step onOff(String key, boolean def) { return d -> { boolean on = prefs.getBoolean(key, def); if (d != 0) { on = !on; prefs.edit().putBoolean(key, on).apply(); } return on ? "On" : "Off"; }; }
    private Step percent(String key, int def, int min, int max) { return d -> { int v = prefs.getInt(key, def); if (d != 0) { v = Math.max(min, Math.min(max, (d > 0 ? v / 5 + 1 : (v + 4) / 5 - 1) * 5)); prefs.edit().putInt(key, v).apply(); } return v + " %"; }; }

    @Override public boolean dispatchKeyEvent(android.view.KeyEvent e) {
        int d = e.getKeyCode() == android.view.KeyEvent.KEYCODE_BUTTON_L1 ? -1 : e.getKeyCode() == android.view.KeyEvent.KEYCODE_BUTTON_R1 ? 1 : 0;
        if (d != 0 && tabs.length > 0) { if (e.getAction() == android.view.KeyEvent.ACTION_DOWN && e.getRepeatCount() == 0) show(page, Math.max(0, Math.min(tabs.length - 1, tab + d))); return true; }
        return super.dispatchKeyEvent(e);
    }

    private void searchFailed(String t) { searchNote = t; if (page.equals("home") && devices().isEmpty()) show("home", 0); }

    static boolean hasGamepad() {
        for (int id : InputDevice.getDeviceIds()) {
            InputDevice d = InputDevice.getDevice(id);
            if (d == null || d.isVirtual()) continue;
            int s = d.getSources();
            if ((s & InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD || (s & InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK) return true;
        }
        return false;
    }

    // ---------- online GameShare (android/PLAN_online_gameshare.md): the Mac's launcher turns on "Online GameShare" with a room code, friends or Quick Match ----------
    static final String P_ROOM = "room", P_FRIEND = "friend", P_DHT = "dht", P_FRIENDS = "friends";   // friends: JSON [{"name","code"}] (the iOS lite keeps the same shape)
    static org.json.JSONArray friends(SharedPreferences p) {
        org.json.JSONArray a; try { a = new org.json.JSONArray(p.getString(P_FRIENDS, "[]")); } catch (org.json.JSONException e) { a = new org.json.JSONArray(); }
        String old = p.getString(P_FRIEND, "");   // the single friend code of before: kept as the first friend
        if (a.length() == 0 && !old.isEmpty()) { try { a.put(new org.json.JSONObject().put("name", old).put("code", old)); p.edit().putString(P_FRIENDS, a.toString()).apply(); } catch (org.json.JSONException e) { } }
        return a;
    }
    // Quick Match by chapter: matched with a host whose save has reached it (the Mac launcher's list, same ids; provisional order)
    private static final String[][] ALL_CHAPTERS = {{"any", "Any chapter"}, {"SettlementInterior", "Chapter 1: The Settlement"}, {"FirstArrival", "Chapter 2: Asteroid Fields"}, {"MusicHulk", "Chapter 3: Deep Matter Caves, rhythm"},
            {"ColourHulk", "Chapter 4: Deep Matter Caves, lasers"}, {"GravityHulk", "Chapter 5: Deep Matter Caves, core"}, {"PumpHulk", "Chapter 6: Frozen Depths"}, {"CargoShip", "Chapter 7: The Drone Carrier"},
            {"ShipGraveyard", "Chapter 8: The Ship Graveyard"}, {"FactoryTrench", "Chapter 9: The Forge"}, {"SecretGardens", "Chapter 10: Secret Gardens"}, {"TogenBossFight", "Chapter 11: One Mind Machine"}, {"HangOut", "???"}};   // the last: the bonus episode, only after the credits were reached with somebody (INFO "done")
    private void pageOnline() {
        String[][] about = {{"Room code", "The other player shares their game with you.\n\nIn their launcher, under Play Online, they switch on \"Share my picture online\" and give you a code of four words."},
            {"Friends", "Add each other's friend codes once. After that, you no longer need a room code."}, {"Quick Match", "Finds someone who is sharing a game at this chapter."}};
        LinearLayout l = frame("Over the Internet", about[tab], "Room code", "Friends", "Quick Match");
        if (tab == 0) {
            head(l, "The other player's room code"); EditText room = box(l, "four-words-like-this", prefs.getString(P_ROOM, ""), 0, true);
            View b = big(l, "Join", v -> { String c = room.getText().toString().trim().toLowerCase().replaceAll("[\\s-]+", "-"); if (c.split("-").length < 4) { say("Four words", "The room code has four words, for example kato-mire-subo-lane."); return; } prefs.edit().putString(P_ROOM, c).apply(); startLink(c); });
            first(room.getText().length() > 0 ? b : room);
        } else if (tab == 1) {
            org.json.JSONArray fs = friends(prefs); View f = null; if (fs.length() > 0) head(l, "Play with");
            for (int i = 0; i < fs.length(); i++) {
                org.json.JSONObject o = fs.optJSONObject(i); if (o == null) continue; final String code = o.optString("code"), name = o.optString("name", code); final int idx = i;
                LinearLayout r = bare(name, null); TextView rm = txt("Remove", 16, Eclipse.label, Eclipse.DIM), pl = txt("Play", 17, Eclipse.label, Eclipse.HEAD);
                rm.setPadding(px(12), px(12), px(12), px(12)); pl.setPadding(px(12), px(12), px(10), px(12)); r.addView(rm); r.addView(pl); focusable(r, "friend" + i); r.setOnClickListener(v -> { prefs.edit().putString(P_FRIEND, code).apply(); startLink("friend:" + code); });
                focusable(rm, "remove" + i); rm.setOnFocusChangeListener((v, on) -> { rm.setTextColor(on ? 0xffffffff : Eclipse.DIM); if (on) pick(r); }); rm.setOnClickListener(v -> { org.json.JSONArray a = friends(prefs); a.remove(idx); prefs.edit().putString(P_FRIENDS, a.toString()).remove(P_FRIEND).apply(); show("online", 1); });
                add(l, r); if (f == null) f = r;
            }
            head(l, "Add a friend"); LinearLayout two = new LinearLayout(this); add(l, two); EditText fn = box(two, "name", "", 1, false), fr = box(two, "friend code", "", 2, false);
            View ad = row(l, "Add this friend", null, "Add", v -> { String c = normaliseFriend(fr.getText().toString()); if (c == null) { say("Friend code", "A friend code has 16 letters and numbers: XXXX-XXXX-XXXX-XXXX."); return; }
                String nm = fn.getText().toString().trim(); org.json.JSONArray a = friends(prefs); for (int i = 0; i < a.length(); i++) if (c.equals(a.optJSONObject(i).optString("code"))) { a.remove(i); break; }   // re-adding renames
                try { a.put(new org.json.JSONObject().put("name", nm.isEmpty() ? c : nm).put("code", c)); } catch (org.json.JSONException e) { return; }
                prefs.edit().putString(P_FRIENDS, a.toString()).apply(); show("online", 1); say("Friend added", (nm.isEmpty() ? c : nm) + " has been added."); });
            String mine; try { mine = LinkNative.friendCode(readKey(identityFile(this))); } catch (Throwable t) { mine = "(not available)"; }
            final String my = mine; head(l, "Your friend code"); row(l, my, null, "Copy", v -> { android.content.ClipboardManager cm = (android.content.ClipboardManager) getSystemService(CLIPBOARD_SERVICE); if (cm != null) cm.setPrimaryClip(android.content.ClipData.newPlainText("friend code", my)); say("Copied", "Send this code to your friend."); });
            first(f != null ? f : ad); if (f == null) about(about[1]);
        } else {
            final String[][] CHAPTERS = prefs.getBoolean("bonus", false) ? ALL_CHAPTERS : java.util.Arrays.copyOf(ALL_CHAPTERS, ALL_CHAPTERS.length - 1);
            head(l, "Chapter"); LinearLayout[] x = {l}; int[] n = {0}; for (int i = 0; i < CHAPTERS.length; i++) if (CHAPTERS[i][0].equals(prefs.getString("chapter", "SettlementInterior"))) n[0] = i;
            option(x[0], "Play at", about[2][1], d -> { n[0] = (n[0] + d + CHAPTERS.length) % CHAPTERS.length; if (d != 0) prefs.edit().putString("chapter", CHAPTERS[n[0]][0]).apply(); return CHAPTERS[n[0]][1]; });
            first(big(l, "Quick Match", v -> startLink("quick:" + CHAPTERS[n[0]][0]))); about(about[2]);
        }
    }
    private Intent fwd(Intent i) {   // (10 Dec) the test switches to the stream's own process: its statics are not this process's
        if (getIntent().hasExtra("single")) i.putExtra("single", getIntent().getBooleanExtra("single", false));
        if (getIntent().getBooleanExtra("nohud", false)) i.putExtra("nohud", true);   // (pictures: --ez nohud true hides the statistics line for this start only)
        if (getIntent().hasExtra("smooth0")) i.putExtra("smooth0", getIntent().getIntExtra("smooth0", 0));
        if (getIntent().hasExtra("smooth")) i.putExtra("smooth", getIntent().getIntExtra("smooth", 45));
        return i;
    }
    private void startLink(String code) {
        Intent i = new Intent(this, StreamActivity.class);
        i.putExtra(StreamActivity.EXTRA_HOST, "link").putExtra(StreamActivity.EXTRA_PORT, 0).putExtra(StreamActivity.EXTRA_NAME, "online").putExtra("code", code);
        String dht = prefs.getString(P_DHT, ""); if (!dht.isEmpty()) i.putExtra("dht", dht);   // (tests: the local meeting point, set by --es dht)
        startActivity(fwd(i));
    }
    static String normaliseFriend(String s) {   // as the Mac launcher's Friends.normalise: 16 characters, dashes / spaces ignored, I/L = 1, O = 0
        StringBuilder c = new StringBuilder(); String al = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
        for (char ch : s.toUpperCase().toCharArray()) { if (ch == '-' || ch == ' ') continue; char x = ch == 'I' || ch == 'L' ? '1' : ch == 'O' ? '0' : ch; if (al.indexOf(x) < 0) return null; c.append(x); }
        if (c.length() != 16) return null;
        return c.substring(0, 4) + "-" + c.substring(4, 8) + "-" + c.substring(8, 12) + "-" + c.substring(12);
    }
    /** This app's friend key (32 random bytes, app-private storage), made on first use. */
    static java.io.File identityFile(Context ctx) throws java.io.IOException {
        java.io.File f = new java.io.File(ctx.getFilesDir(), "online-identity.key");
        if (!f.exists() || f.length() != 32) { byte[] k = new byte[32]; new java.security.SecureRandom().nextBytes(k); try (java.io.FileOutputStream o = new java.io.FileOutputStream(f)) { o.write(k); } }
        return f;
    }
    private static byte[] readKey(java.io.File f) throws java.io.IOException { byte[] k = new byte[32]; try (java.io.FileInputStream in = new java.io.FileInputStream(f)) { if (in.read(k) != 32) throw new java.io.IOException("short key"); } return k; }

    private void connectTyped() {
        String a = address.getText().toString().trim();
        if (a.isEmpty()) return;
        int port = 47800;
        int c = a.lastIndexOf(':');
        if (c > 0 && a.indexOf(':') == c) { try { port = Integer.parseInt(a.substring(c + 1)); } catch (NumberFormatException ignored) { } a = a.substring(0, c); }
        prefs.edit().putString(P_LAST, address.getText().toString().trim()).apply();
        start(a, port, a);
    }

    // (views plan 6) A computer on the local network: Player 1 (this device is its main controller and second screen, like a Wii U GamePad; the computer must allow
    // it: "Allow local device to connect and act as dual screen controller") or Player 2. Tests: --ez gamepad true|false skips the question
    private void start(String host, int port, String name) {
        if (getIntent().getBooleanExtra("tvown", false)) { goOnline(host, port, name); return; }   // (tests: as a green entry)
        if (getIntent().hasExtra("gamepad")) { go(host, port, name, getIntent().getBooleanExtra("gamepad", false)); return; }
chosen = new String[]{name, host, String.valueOf(port), "0"}; show("as", 0);
    }
    private void goOnline(String host, int port, String name) {   // green: the main player of a game in an online session; the TV shows that game's own view, this device the partner's
        Intent i = new Intent(this, StreamActivity.class); i.putExtra("gamepad", true).putExtra("tvown", true);
        i.putExtra(StreamActivity.EXTRA_HOST, host).putExtra(StreamActivity.EXTRA_PORT, port).putExtra(StreamActivity.EXTRA_NAME, name); startActivity(fwd(i));
    }
    private void go(String host, int port, String name, boolean gamepad) {
        Intent i = new Intent(this, StreamActivity.class);
        i.putExtra("gamepad", gamepad);
        i.putExtra(StreamActivity.EXTRA_HOST, host).putExtra(StreamActivity.EXTRA_PORT, port).putExtra(StreamActivity.EXTRA_NAME, name);
        if (getIntent().hasExtra("code")) i.putExtra("code", getIntent().getStringExtra("code")).putExtra("dht", getIntent().getStringExtra("dht"));   // (online GameShare tests)
        startActivity(fwd(i));
    }

    // ---------- discovery ----------
    @Override
    protected void onResume() {
        super.onResume();
        prefs = getSharedPreferences(PREFS, MODE_PRIVATE | MODE_MULTI_PROCESS);   // (10 Dec) re-read what the stream's process wrote (field of view, touch mode, ...)
        WifiManager w = (WifiManager) getApplicationContext().getSystemService(Context.WIFI_SERVICE);
        if (w != null) { mcast = w.createMulticastLock("share"); mcast.setReferenceCounted(false); mcast.acquire(); }
        discovery = new NsdManager.DiscoveryListener() {
            @Override public void onStartDiscoveryFailed(String t, int e) { ui.post(() -> searchFailed("Network search failed (" + e + "). Please connect using an address.")); }
            @Override public void onStopDiscoveryFailed(String t, int e) { }
            @Override public void onDiscoveryStarted(String t) { }
            @Override public void onDiscoveryStopped(String t) { }
            @Override public void onServiceFound(NsdServiceInfo s) { ui.post(() -> { toResolve.add(s); resolveNext(); }); }
            @Override public void onServiceLost(NsdServiceInfo s) { ui.post(() -> { nsdFound.remove(s.getServiceName()); render(); }); }
        };
        try { nsd.discoverServices(SERVICE, NsdManager.PROTOCOL_DNS_SD, discovery); } catch (Exception e) { searchFailed("Network search is unavailable. Please connect using an address."); }
        startUdpDiscovery();
    }

    private void startUdpDiscovery() {
        stopUdpDiscovery();
        udpDiscoverRunning = true;
        udpDiscoverThread = new Thread(() -> {
            DatagramSocket sock = null;
            try {
                sock = new DatagramSocket();
                sock.setBroadcast(true);
                sock.setSoTimeout(350);
                udpDiscoverSock = sock;
                long lastProbe = 0;
                byte[] rx = new byte[256];
                while (udpDiscoverRunning) {
                    long now = System.currentTimeMillis();
                    if (now - lastProbe >= 2500) {
                        lastProbe = now;
                        sendUdpProbes(sock);
                        final long cutoff = now - 7500;
                        ui.post(() -> {
                            boolean changed = false;
                            for (Iterator<Map.Entry<String, String[]>> it = udpFound.entrySet().iterator(); it.hasNext(); ) {
                                long seen = Long.parseLong(it.next().getValue()[4]);
                                if (seen < cutoff) { it.remove(); changed = true; }
                            }
                            if (changed) render();
                        });
                    }
                    try {
                        DatagramPacket pkt = new DatagramPacket(rx, rx.length);
                        sock.receive(pkt);
                        int len = pkt.getLength();
                        if (len >= 10 && rx[0] == (byte) 0xD5 && rx[1] == (byte) '!') {
                            int nameLen = rx[3] & 0xFF;
                            if (10 + nameLen <= len) {
                                String online = rx[2] != 0 ? "1" : "0";
                                int port = ((rx[8] & 0xFF) << 8) | (rx[9] & 0xFF);
                                String name = new String(rx, 10, nameLen, StandardCharsets.UTF_8);
                                String host = pkt.getAddress().getHostAddress();
                                String key = host + ":" + port;
                                String[] row = new String[]{name, host, String.valueOf(port), online, String.valueOf(System.currentTimeMillis())};
                                ui.post(() -> { udpFound.put(key, row); render(); });
                            }
                        }
                    } catch (java.net.SocketTimeoutException ignored) {
                    } catch (Exception ignored) {
                        if (!udpDiscoverRunning) break;
                    }
                }
            } catch (Exception ignored) {
            } finally {
                if (sock != null) try { sock.close(); } catch (Exception ignored) { }
                if (udpDiscoverSock == sock) udpDiscoverSock = null;
            }
        }, "udp-discover");
        udpDiscoverThread.setDaemon(true);
        udpDiscoverThread.start();
    }

    private void sendUdpProbes(DatagramSocket sock) {
        int r = (int) (System.nanoTime() ^ System.currentTimeMillis());
        byte[] probe = new byte[]{(byte) 0xD5, (byte) '?', 0, 0, (byte) r, (byte) (r >> 8), (byte) (r >> 16), (byte) (r >> 24)};
        try { sock.send(new DatagramPacket(probe, probe.length, InetAddress.getByName("255.255.255.255"), 47800)); } catch (Exception ignored) { }
        try {
            for (NetworkInterface nif : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!nif.isUp() || nif.isLoopback()) continue;
                for (InterfaceAddress ia : nif.getInterfaceAddresses()) {
                    InetAddress addr = ia.getAddress();
                    if (!(addr instanceof Inet4Address)) continue;
                    InetAddress bcast = ia.getBroadcast();
                    if (bcast != null) {
                        try { sock.send(new DatagramPacket(probe, probe.length, bcast, 47800)); } catch (Exception ignored) { }
                    }
                    if (ia.getNetworkPrefixLength() >= 24) {
                        byte[] raw = addr.getAddress();
                        int self = raw[3] & 0xFF;
                        for (int i = 1; i <= 254; i++) {
                            if (i == self) continue;
                            raw[3] = (byte) i;
                            try { sock.send(new DatagramPacket(probe, probe.length, InetAddress.getByAddress(raw), 47800)); } catch (Exception ignored) { }
                        }
                    }
                }
            }
        } catch (Exception ignored) { }
        String last = prefs.getString(P_LAST, "").trim();
        if (!last.isEmpty()) {
            int port = 47800, c = last.lastIndexOf(':');
            String h = last;
            if (c > 0 && last.indexOf(':') == c) {
                try { port = Integer.parseInt(last.substring(c + 1)); h = last.substring(0, c); } catch (NumberFormatException ignored) { }
            }
            try { sock.send(new DatagramPacket(probe, probe.length, InetAddress.getByName(h), port)); } catch (Exception ignored) { }
        }
    }

    private void stopUdpDiscovery() {
        udpDiscoverRunning = false;
        DatagramSocket s = udpDiscoverSock;
        udpDiscoverSock = null;
        if (s != null) try { s.close(); } catch (Exception ignored) { }
        Thread t = udpDiscoverThread;
        udpDiscoverThread = null;
        if (t != null) t.interrupt();
    }

    @SuppressWarnings("deprecation")
    private void resolveNext() {
        if (resolving || toResolve.isEmpty()) return;
        resolving = true;
        NsdServiceInfo s = toResolve.poll();
        nsd.resolveService(s, new NsdManager.ResolveListener() {   // one at a time (the API's own limit before Android 14)
            @Override public void onResolveFailed(NsdServiceInfo i, int e) { ui.post(() -> { resolving = false; resolveNext(); }); }
            @Override public void onServiceResolved(NsdServiceInfo i) {
                String host = i.getHost() != null ? i.getHost().getHostAddress() : null;
                ui.post(() -> {
                    resolving = false;
                    if (host != null) { java.util.Map<String, byte[]> a = i.getAttributes(); byte[] on = a != null ? a.get("online") : null;   // (views plan 6: TXT online=1, a game in an online session)
                        nsdFound.put(i.getServiceName(), new String[]{host, String.valueOf(i.getPort()), on != null && on.length > 0 && on[0] == '1' ? "1" : "0"}); render(); }
                    resolveNext();
                });
            }
        });
    }

    @Override
    protected void onPause() {
        super.onPause();
        stopUdpDiscovery();
        try { nsd.stopServiceDiscovery(discovery); } catch (Exception ignored) { }
        if (mcast != null) mcast.release();
        toResolve.clear(); resolving = false;
    }
    // (22 Dec) Back / B on this screen and the Quit button close the app completely: the task leaves recent apps and the process ends
    // (the stream runs in its own ":stream" process, which already ends with its activity)
    private void quitApp() { finishAndRemoveTask(); new Handler(Looper.getMainLooper()).postDelayed(() -> android.os.Process.killProcess(android.os.Process.myPid()), 300); }
    @Override public void onBackPressed() { if (page.equals("home")) quitApp(); else show("home", 0); }
}
