package com.orbitals.share;

import android.media.MediaCodec;
import android.media.MediaFormat;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** AUDIO_OPUS (0x07, online GameShare, PROTOCOL.md): one 10 ms Opus packet (48 kHz stereo) -> s16 PCM, with the system's Opus decoder (MediaCodec). */
final class OpusDec {
    private MediaCodec codec;
    private final MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
    private long pts;

    OpusDec() throws Exception {
        MediaFormat f = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, 48000, 2);
        ByteBuffer head = ByteBuffer.allocate(19).order(ByteOrder.LITTLE_ENDIAN);   // OpusHead: version 1, 2 channels, pre-skip 312 (the host encoder's), 48 kHz, gain 0, mapping 0
        head.put("OpusHead".getBytes("US-ASCII")).put((byte) 1).put((byte) 2).putShort((short) 312).putInt(48000).putShort((short) 0).put((byte) 0); head.flip();
        f.setByteBuffer("csd-0", head);
        f.setByteBuffer("csd-1", (ByteBuffer) ByteBuffer.allocate(8).order(ByteOrder.nativeOrder()).putLong(312L * 1000000000L / 48000).rewind());
        f.setByteBuffer("csd-2", (ByteBuffer) ByteBuffer.allocate(8).order(ByteOrder.nativeOrder()).putLong(80000000L).rewind());
        codec = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS);
        codec.configure(f, null, null, 0);
        codec.start();
    }

    /** One packet in; the PCM out so far (null when none yet). On the reader thread. */
    byte[] decode(byte[] b, int off, int len) {
        try {
            int ii = codec.dequeueInputBuffer(5000);
            if (ii >= 0) { ByteBuffer in = codec.getInputBuffer(ii); in.clear(); in.put(b, off, len); codec.queueInputBuffer(ii, 0, len, pts, 0); pts += 10000; }
            byte[] out = null;
            for (int t = 0; t < 2; t++) {
                int oi = codec.dequeueOutputBuffer(info, t == 0 ? 3000 : 0);
                if (oi < 0) { if (out != null) break; continue; }
                if (info.size > 0) { ByteBuffer o = codec.getOutputBuffer(oi); byte[] p = new byte[info.size]; o.position(info.offset); o.get(p);
                    if (out == null) out = p; else { byte[] m = new byte[out.length + p.length]; System.arraycopy(out, 0, m, 0, out.length); System.arraycopy(p, 0, m, out.length, p.length); out = m; } }
                codec.releaseOutputBuffer(oi, false);
            }
            return out;
        } catch (Exception e) { return null; }
    }

    void release() { try { codec.stop(); codec.release(); } catch (Exception ignored) { } codec = null; }
}
