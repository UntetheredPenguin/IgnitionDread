package com.orbitals.share;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** The connection to the host (share/PROTOCOL.md): reads HELLO / VIDEO / AUDIO / PONG, sends PAD, KEYFRAME, PING. */
final class ShareClient {
    interface Listener {
        void onHello(String json);
        void onVideo(boolean key, long ptsUs, byte[] data, int off, int len);
        void onAudio(long ptsUs, byte[] pcm, int off, int len);
        /** AUDIO_OPUS (0x07, online GameShare): one 10 ms Opus packet. */
        default void onAudioOpus(long ptsUs, byte[] pkt, int off, int len) { }
        default void onRumble(int strength) { }   // 0..255 (views plan: the lite app's rumble)
        void onPong(long rttUs);
        void onClosed(String why);
        /** INFO: the host's view of this player's settings (JSON, PROTOCOL.md); on the reader thread. */
        void onInfo(String json);
        /** LAYOUT: host switched between split (two views) and one full picture (menus/cutscenes/movies). */
        default void onLayout(boolean split) { }
        /** NOTICE (0.0.26): a card the host shows over the game. kind 0 closed, 1 a notice (B closes it on both), 2 the game waits (B held stops waiting). */
        default void onNotice(int kind, int seconds, String title, String text) { }
        /** Stream 1 (VIDEO flags bit 1): the other player's view, sent only after a VIEW for stream 1 (a dual-screen device's second screen). */
        default void onVideo1(boolean key, long ptsUs, byte[] data, int off, int len) { }
    }

    static final int T_HELLO = 0x01, T_VIDEO = 0x02, T_AUDIO = 0x03, T_PONG = 0x04, T_INFO = 0x05, T_LAYOUT = 0x06, T_AUDIO_OPUS = 0x07, T_RUMBLE = 0x08, T_NOTICE = 0x09;
    static final int C_HELLO = 0x10, C_PAD = 0x11, C_KEYFRAME = 0x12, C_PING = 0x13, C_SETTINGS = 0x14, C_VIEW = 0x15;

    private final Listener listener;
    private Socket socket;
    private OutputStream out;
    private java.io.InputStream inStream;
    private android.os.ParcelFileDescriptor linkFd;   // online GameShare: the link's socket (no TCP, no UDP)
    private volatile boolean closed;
    private final Object sendLock = new Object();
    /** Everything sent after HELLO goes through this one thread, in order: never on the caller's (Android kills an app that writes to a socket on its main thread). */
    private final ExecutorService tx = Executors.newSingleThreadExecutor(r -> { Thread t = new Thread(r, "share-send"); t.setPriority(Thread.MAX_PRIORITY); return t; });

    ShareClient(Listener l) { listener = l; }

    /** fd00::/8, IPv6's private range (Java's isSiteLocalAddress covers only the old fec0::/10). */
    private static boolean isUniqueLocal(java.net.InetAddress a) { byte[] b = a.getAddress(); return b.length == 16 && (b[0] & 0xff) == 0xfd; }

    /** Connects and starts the reader thread; throws on failure. Call off the UI thread. */
    void connect(String host, int port, String name) throws IOException {
        Socket s = new Socket();
        s.setTcpNoDelay(true);
        s.setReceiveBufferSize(4 << 20);
        s.connect(new InetSocketAddress(host, port), 4000);
        java.net.InetAddress peer = s.getInetAddress();   // local network only: the stream carries the game's picture, never over the internet
        if (!(peer.isSiteLocalAddress() || peer.isLinkLocalAddress() || peer.isLoopbackAddress() || isUniqueLocal(peer))) {
            s.close(); throw new IOException("not on the local network: " + peer.getHostAddress());
        }
        socket = s;
        out = s.getOutputStream(); inStream = s.getInputStream();
        send(C_HELLO, name.getBytes(StandardCharsets.UTF_8));
        Thread t = new Thread(this::readLoop, "share-read");
        t.setPriority(Thread.MAX_PRIORITY);
        t.start();
    }

    /** Online GameShare (android/PLAN_online_gameshare.md): through the encrypted online link to a host anywhere, found by room code / friend / Quick Match
     *  through the meeting point; settings = KEY=value (DM_NET_CODE, DM_NET_DHT_BOOT, ...). Waits up to waitMs for the host; throws on failure. Off the UI thread. */
    void connectLink(String[] settings, String name, long waitMs) throws IOException {
        if (LinkNative.start(settings) == 0) throw new IOException("the online link did not start");
        long t0 = System.currentTimeMillis(); int fd = -1;
        while (System.currentTimeMillis() - t0 < waitMs) { if (LinkNative.up() && (fd = LinkNative.open()) >= 0) break; try { Thread.sleep(250); } catch (InterruptedException e) { throw new IOException("interrupted"); } }
        if (fd < 0) throw new IOException("no host found with that code");
        linkFd = android.os.ParcelFileDescriptor.adoptFd(fd);
        inStream = new java.io.FileInputStream(linkFd.getFileDescriptor()); out = new java.io.FileOutputStream(linkFd.getFileDescriptor());
        send(C_HELLO, name.getBytes(StandardCharsets.UTF_8));
        Thread t = new Thread(this::readLoop, "share-read"); t.setPriority(Thread.MAX_PRIORITY); t.start();
    }

    private void readLoop() {
        String why = "closed";
        try {
            DataInputStream in = new DataInputStream(new java.io.BufferedInputStream(inStream, 1 << 16));
            byte[] hdr = new byte[4];
            byte[] buf = new byte[1 << 20];
            while (!closed) {
                in.readFully(hdr);
                int len = (hdr[0] & 0xff) | (hdr[1] & 0xff) << 8 | (hdr[2] & 0xff) << 16 | (hdr[3] & 0xff) << 24;
                if (len < 1 || len > (64 << 20)) throw new IOException("bad message length " + len);
                if (len > buf.length) buf = new byte[Integer.highestOneBit(len) << 1];
                in.readFully(buf, 0, len);
                int type = buf[0] & 0xff;
                switch (type) {
                    case T_HELLO: {
                        String j = new String(buf, 1, len - 1, StandardCharsets.UTF_8);
                        startUdp(j);
                        listener.onHello(j);
                        break;
                    }
                    case T_VIDEO: {
                        if (len < 10) break;
                        boolean key = (buf[1] & 1) != 0;
                        long pts = le64(buf, 2);
                        if ((buf[1] & 2) != 0) listener.onVideo1(key, pts, buf, 10, len - 10);
                        else listener.onVideo(key, pts, buf, 10, len - 10);
                        break;
                    }
                    case T_AUDIO: {
                        if (len < 9) break;
                        listener.onAudio(le64(buf, 1), buf, 9, len - 9);
                        break;
                    }
                    case T_NOTICE: { if (len < 3) break; String[] s = new String(buf, 3, len - 3, StandardCharsets.UTF_8).split("\n", 2); listener.onNotice(buf[1] & 0xff, buf[2] & 0xff, s[0], s.length > 1 ? s[1] : ""); break; }
                    case T_RUMBLE: { if (len >= 2) listener.onRumble(buf[1] & 0xff); break; }
                    case T_AUDIO_OPUS: {
                        if (len < 10) break;
                        listener.onAudioOpus(le64(buf, 1), buf, 9, len - 9);
                        break;
                    }
                    case T_PONG: {
                        if (len < 9) break;
                        long rtt = System.nanoTime() / 1000 - le64(buf, 1);
                        UdpLink u = udp; if (u != null) u.rttMs = Math.max(1, rtt / 1000);
                        listener.onPong(rtt);
                        break;
                    }
                    case T_INFO:
                        listener.onInfo(new String(buf, 1, len - 1, StandardCharsets.UTF_8));
                        break;
                    case T_LAYOUT:
                        if (len >= 2) listener.onLayout(buf[1] != 0);
                        break;
                    default:
                        break;
                }
            }
        } catch (IOException e) {
            why = e.getMessage() != null ? e.getMessage() : e.toString();
        }
        boolean wasClosed = closed;
        close();
        if (!wasClosed) listener.onClosed(why);
    }

    /** UDP media (PROTOCOL.md): off with the launcher's --ez udp false (everything stays on TCP). */
    static volatile boolean udpEnabled = true;
    private volatile UdpLink udp;
    private void startUdp(String helloJson) {
        if (!udpEnabled || udp != null || linkFd != null) return;
        java.util.regex.Matcher pm = java.util.regex.Pattern.compile("\"udp\":(\\d+)").matcher(helloJson), tm = java.util.regex.Pattern.compile("\"udp_token\":(\\d+)").matcher(helloJson);
        if (!pm.find() || !tm.find()) return;   // an older host: TCP only
        try { udp = new UdpLink(socket.getInetAddress(), Integer.parseInt(pm.group(1)), (int) Long.parseLong(tm.group(1)), listener, this::requestKeyFrame); }
        catch (Exception e) { android.util.Log.w("share", "udp: " + e); }
    }
    /** The UDP link's counters since the last call ("tcp" while there is none). */
    String udpStats() { UdpLink u = udp; return u != null ? u.takeStats() : "tcp"; }

    private static long le64(byte[] b, int o) {
        long v = 0;
        for (int i = 7; i >= 0; i--) v = v << 8 | (b[o + i] & 0xffL);
        return v;
    }

    private void send(int type, byte[] payload) throws IOException {
        ByteBuffer bb = ByteBuffer.allocate(5 + payload.length).order(ByteOrder.LITTLE_ENDIAN);
        bb.putInt(1 + payload.length).put((byte) type).put(payload);
        synchronized (sendLock) {
            if (out == null) throw new IOException("not connected");
            out.write(bb.array());
            out.flush();
        }
    }

    private final ByteBuffer padBuf = ByteBuffer.allocate(24).order(ByteOrder.LITTLE_ENDIAN);

    /** Sends on the sender thread; errors close the connection (the reader reports it). */
    private void sendAsync(int type, byte[] payload) {
        if (closed) return;
        try { tx.execute(() -> { if (closed) return; try { send(type, payload); } catch (IOException e) { closeQuietly(); } }); }
        catch (java.util.concurrent.RejectedExecutionException ignored) { }   // closed meanwhile
    }

    /** Player 2's controller state. Safe from any thread, never blocks; states reach the host in the order sent. */
    void sendPad(Pad.State s) {
        if (closed) return;
        byte[] p;
        synchronized (padBuf) {
            padBuf.clear();
            padBuf.putLong(s.buttons).putInt(s.lx).putInt(s.ly).putInt(s.rx).putInt(s.ry);
            p = padBuf.array().clone();
        }
        sendAsync(C_PAD, p);
    }

    /** SETTINGS: UTF-8 JSON such as {"fov":1.2} ({"fov":null}: the host's default). */
    void sendSettings(String json) { sendAsync(C_SETTINGS, json.getBytes(StandardCharsets.UTF_8)); }

    void requestKeyFrame() { sendAsync(C_KEYFRAME, new byte[0]); }

    /** VIEW: the area a stream is shown in (u16 w, h, u8 stream, u8 flags: bit 0 = both are shown side by side); the host sends that shape. Stream 1 asks for the other player's view; 0 x 0 stops it. */
    void sendView(int w, int h, int stream, boolean split) {
        ByteBuffer b = ByteBuffer.allocate(6).order(ByteOrder.LITTLE_ENDIAN);
        b.putShort((short) w).putShort((short) h).put((byte) stream).put((byte) (split ? 1 : 0));
        sendAsync(C_VIEW, b.array());
    }

    void ping() {
        ByteBuffer b = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN);
        b.putLong(System.nanoTime() / 1000);
        sendAsync(C_PING, b.array());
    }

    private void closeQuietly() { try { if (socket != null) socket.close(); if (linkFd != null) linkFd.close(); } catch (IOException ignored) { } }

    void close() {
        closed = true;
        UdpLink u = udp; udp = null; if (u != null) u.close();
        tx.shutdownNow();
        new Thread(this::closeQuietly, "share-close").start();   // not on the caller's thread either
    }

    boolean isClosed() { return closed; }
}
