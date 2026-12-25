package com.orbitals.share;

/** The online link (online GameShare, android/PLAN_online_gameshare.md): native library libsharelink.so, the hosts' own C files. */
final class LinkNative {
    static { System.loadLibrary("sharelink"); }
    /** Sets the given KEY=value settings (DM_NET_CODE, DM_NET_DHT_BOOT, DM_NET_FRIEND, DM_NET_QUICK, ...) and starts the link; 1 when running. */
    static native int start(String[] settings);
    /** The other app proved the room code / friend key. */
    static native boolean up();
    /** A socket (fd) speaking the share protocol to the host through the link; -1 while the link is down. */
    static native int open();
    /** This app's friend code (XXXX-XXXX-XXXX-XXXX) from its 32-byte key. */
    static native String friendCode(byte[] key);
    private LinkNative() { }
}
