package com.orbitals.share;

import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.SocketTimeoutException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Iterator;
import java.util.Map;

/**
 * UDP media transport (share/PROTOCOL.md "UDP media", 29 Nov 2026). The host sends video in <= 1200-byte packets with a sequence number and sound in 5 ms packets on
 * the same port number as TCP; the TCP connection keeps control. Measured reason: on one TCP connection a lost Wi-Fi packet waited for the 230 ms retransmission
 * timeout and froze both screens and the sound together. Here a gap in the sequence numbers is re-requested at once (NACK, up to three times); a frame still
 * incomplete when a newer frame has waited GIVE_UP_MS is skipped and a key frame asked for (the decoder never sees a broken frame).
 */
final class UdpLink {
    private static final int MAGIC = 0xD5, HDR = 24;
    private static final long GIVE_UP_MS = 120, MISS_DROP_MS = 400;

    private final ShareClient.Listener listener;
    private final Runnable tcpKeyRequest;
    private final int token;
    private final DatagramSocket ds;
    private volatile boolean closed;
    private volatile boolean acked;
    volatile long rttMs = 20;

    // stats since the last report / log line
    private int stPk, stLost, stSkip, stNack, stRec, stDup;
    private int logPk, logLost, logSkip, logNack, logRec, logFrames;
    private final Object statLock = new Object();

    private static final class Asm { final int count; final byte[][] parts; int got, bytes; final long pts; final boolean key; final long t0; Asm(int c, long p, boolean k, long t) { count = c; parts = new byte[c][]; pts = p; key = k; t0 = t; } }
    private static final class Miss { long t; int tries; final long born; Miss(long now) { t = now; born = now; } }
    private final HashMap<Long, Asm>[] asm;
    private final long[] next = {-1, -1}, maxFid = {-1, -1}, blocked = new long[2];   // blocked: since when a newer frame waits behind next (0: none)
    private final HashMap<Long, Miss> missing = new HashMap<>();
    private long highest = -1;

    @SuppressWarnings("unchecked")
    UdpLink(InetAddress host, int port, int token, ShareClient.Listener l, Runnable tcpKeyRequest) throws java.io.IOException {
        this.listener = l; this.token = token; this.tcpKeyRequest = tcpKeyRequest;
        asm = new HashMap[]{new HashMap<Long, Asm>(), new HashMap<Long, Asm>()};
        ds = new DatagramSocket();
        ds.setReceiveBufferSize(4 << 20);
        ds.setTrafficClass(0xb8);   // DSCP EF: Wi-Fi's voice/video queue where honoured (WMM)
        ds.connect(new InetSocketAddress(host, port));
        ds.setSoTimeout(4);
        Thread t = new Thread(this::loop, "share-udp");
        t.setPriority(Thread.MAX_PRIORITY);
        t.start();
    }

    void close() { closed = true; ds.close(); }

    /** One line for the app's share-stats log (since the last call). */
    String takeStats() {
        synchronized (statLock) {
            String s = (acked ? "udp" : "udp(not answered)") + " " + logPk + " pk, nack " + logNack + ", recovered " + logRec + ", lost " + logLost + ", skipped " + logSkip + " frames";
            logPk = logLost = logSkip = logNack = logRec = logFrames = 0; return s;
        }
    }

    private void loop() {
        android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_DISPLAY);
        byte[] buf = new byte[2048];
        DatagramPacket p = new DatagramPacket(buf, buf.length);
        long lastHello = 0, lastReport = System.nanoTime() / 1000000;
        while (!closed) {
            long now = System.nanoTime() / 1000000;
            if (now - lastHello >= (acked ? 1000 : 200)) { lastHello = now; sendSimple('H'); }
            try {
                p.setLength(buf.length);
                ds.receive(p);
                now = System.nanoTime() / 1000000;
                handle(buf, p.getLength(), now);
            } catch (SocketTimeoutException ignored) {
            } catch (java.io.IOException e) {
                if (closed) break;
                try { Thread.sleep(5); } catch (InterruptedException ie) { break; }
            }
            now = System.nanoTime() / 1000000;
            housekeeping(now);
            if (now - lastReport >= 250) { lastReport = now; report(); }
        }
    }

    private static int le16(byte[] b, int o) { return (b[o] & 0xff) | (b[o + 1] & 0xff) << 8; }
    private static long le32(byte[] b, int o) { return (b[o] & 0xffL) | (b[o + 1] & 0xffL) << 8 | (b[o + 2] & 0xffL) << 16 | (b[o + 3] & 0xffL) << 24; }
    private static long le64(byte[] b, int o) { long v = 0; for (int i = 7; i >= 0; i--) v = v << 8 | (b[o + i] & 0xffL); return v; }

    private void handle(byte[] b, int n, long now) {
        if (n < 4 || (b[0] & 0xff) != MAGIC) return;
        int type = b[1] & 0xff;
        if (type == 'h') { acked = true; return; }
        if (type == 'A') { if (n > 12) listener.onAudio(le64(b, 4), b, 12, n - 12); return; }
        if (type != 'V' || n < HDR) return;
        int flags = b[2] & 0xff; int st = (flags & 2) != 0 ? 1 : 0; boolean key = (flags & 1) != 0;
        long seq = le32(b, 4), fid = le32(b, 8); int idx = le16(b, 12), count = le16(b, 14); long pts = le64(b, 16);
        synchronized (statLock) { stPk++; logPk++; }
        // sequence gaps → NACK at once
        if (highest < 0) highest = seq;
        else if (seq > highest) {
            if (seq > highest + 1) {
                long from = Math.max(highest + 1, seq - 512);
                ArrayList<Long> ask = new ArrayList<>();
                for (long s = from; s < seq; s++) { missing.put(s, new Miss(now)); ask.add(s); }
                sendNack(ask);
            }
            highest = seq;
        } else if (missing.remove(seq) != null) { synchronized (statLock) { stRec++; logRec++; } }
        else if (highest - seq > 100000) { highest = seq; missing.clear(); }   // the host restarted its counter
        // assemble
        if (count < 1 || idx >= count) return;
        if (next[st] >= 0 && fid < next[st]) return;   // already delivered or skipped
        HashMap<Long, Asm> m = asm[st];
        Asm a = m.get(fid);
        if (a == null) { a = new Asm(count, pts, key, now); m.put(fid, a); }
        if (fid > maxFid[st]) maxFid[st] = fid;
        if (next[st] >= 0 && fid > next[st] && blocked[st] == 0) blocked[st] = now;
        if (a.count != count || a.parts[idx] != null) { synchronized (statLock) { stDup++; } return; }
        byte[] part = new byte[n - HDR]; System.arraycopy(b, HDR, part, 0, n - HDR);
        a.parts[idx] = part; a.got++; a.bytes += part.length;
        deliver(st);
    }

    private void deliver(int st) {
        HashMap<Long, Asm> m = asm[st];
        if (next[st] < 0) {   // waiting for a key frame: the oldest complete one
            long best = -1;
            for (Map.Entry<Long, Asm> e : m.entrySet()) { Asm a = e.getValue(); if (a.key && a.got == a.count && (best < 0 || e.getKey() < best)) best = e.getKey(); }
            if (best < 0) return;
            Iterator<Map.Entry<Long, Asm>> it = m.entrySet().iterator();
            while (it.hasNext()) if (it.next().getKey() < best) it.remove();
            next[st] = best;
        }
        for (;;) {
            Asm a = m.get(next[st]);
            if (a == null || a.got != a.count) return;
            m.remove(next[st]); next[st]++; blocked[st] = maxFid[st] >= next[st] ? System.nanoTime() / 1000000 : 0;
            byte[] f = new byte[a.bytes]; int o = 0;
            for (byte[] part : a.parts) { System.arraycopy(part, 0, f, o, part.length); o += part.length; }
            if (st == 0) listener.onVideo(a.key, a.pts, f, 0, f.length); else listener.onVideo1(a.key, a.pts, f, 0, f.length);
            synchronized (statLock) { logFrames++; }
        }
    }

    private void housekeeping(long now) {
        // re-ask for what is still missing (up to three times, about once a round trip)
        long retry = Math.max(15, rttMs * 3 / 2);
        ArrayList<Long> ask = null;
        Iterator<Map.Entry<Long, Miss>> it = missing.entrySet().iterator();
        while (it.hasNext()) {
            Map.Entry<Long, Miss> e = it.next(); Miss ms = e.getValue();
            if (now - ms.born > MISS_DROP_MS) { it.remove(); synchronized (statLock) { stLost++; logLost++; } continue; }
            if (ms.tries < 3 && now - ms.t >= retry) { ms.tries++; ms.t = now; if (ask == null) ask = new ArrayList<>(); ask.add(e.getKey()); }
        }
        if (ask != null) sendNack(ask);
        // a frame that cannot be completed in time: skip to the next key frame
        for (int st = 0; st < 2; st++) {
            if (next[st] < 0 || maxFid[st] <= next[st] - 1) continue;
            Asm a = asm[st].get(next[st]);
            if (a != null && a.got == a.count) continue;
            if (blocked[st] != 0 && now - blocked[st] > GIVE_UP_MS || a != null && now - a.t0 > GIVE_UP_MS * 3) {
                synchronized (statLock) { stSkip++; logSkip++; }
                next[st] = -1; blocked[st] = 0;
                sendSimple('K'); if (tcpKeyRequest != null) tcpKeyRequest.run();
                deliver(st);
            }
            // old leftovers (a key frame that never completed while waiting)
            if (asm[st].size() > 90) { Iterator<Map.Entry<Long, Asm>> i2 = asm[st].entrySet().iterator(); while (i2.hasNext()) if (now - i2.next().getValue().t0 > 1000) i2.remove(); }
        }
        // waiting for a key frame for long (the request lost): ask again
        for (int st = 0; st < 2; st++) if (next[st] < 0 && maxFid[st] >= 0 && now - lastKeyAsk > 300) { lastKeyAsk = now; sendSimple('K'); }
    }
    private long lastKeyAsk;

    private void sendSimple(int type) {
        byte[] b = {(byte) MAGIC, (byte) type, 0, 0, (byte) token, (byte) (token >> 8), (byte) (token >> 16), (byte) (token >> 24)};
        try { ds.send(new DatagramPacket(b, b.length)); } catch (Exception ignored) { }
    }

    private void sendNack(ArrayList<Long> seqs) {
        for (int base = 0; base < seqs.size(); base += 256) {
            int n = Math.min(256, seqs.size() - base);
            byte[] b = new byte[8 + n * 4];
            b[0] = (byte) MAGIC; b[1] = 'N'; b[2] = (byte) n; b[3] = (byte) (n >> 8);
            b[4] = (byte) token; b[5] = (byte) (token >> 8); b[6] = (byte) (token >> 16); b[7] = (byte) (token >> 24);
            for (int i = 0; i < n; i++) { long s = seqs.get(base + i); int o = 8 + i * 4; b[o] = (byte) s; b[o + 1] = (byte) (s >> 8); b[o + 2] = (byte) (s >> 16); b[o + 3] = (byte) (s >> 24); }
            try { ds.send(new DatagramPacket(b, b.length)); } catch (Exception ignored) { }
            synchronized (statLock) { stNack += n; logNack += n; }
        }
    }

    private void report() {
        int[] v;
        synchronized (statLock) { v = new int[]{stPk, stLost, stSkip, stNack, stRec}; stPk = stLost = stSkip = stNack = stRec = stDup = 0; }
        byte[] b = new byte[28];
        b[0] = (byte) MAGIC; b[1] = 'R';
        b[4] = (byte) token; b[5] = (byte) (token >> 8); b[6] = (byte) (token >> 16); b[7] = (byte) (token >> 24);
        for (int i = 0; i < 5; i++) { int o = 8 + i * 4; b[o] = (byte) v[i]; b[o + 1] = (byte) (v[i] >> 8); b[o + 2] = (byte) (v[i] >> 16); b[o + 3] = (byte) (v[i] >> 24); }
        try { ds.send(new DatagramPacket(b, b.length)); } catch (Exception ignored) { }
    }
}
