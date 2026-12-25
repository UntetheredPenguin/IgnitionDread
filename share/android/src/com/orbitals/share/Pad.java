package com.orbitals.share;

/** Switch button bits and stick range, as share/PROTOCOL.md (nxnative dm_input.h). */
final class Pad {
    static final long A = 1L << 0, B = 1L << 1, X = 1L << 2, Y = 1L << 3;
    static final long LS = 1L << 4, RS = 1L << 5, L = 1L << 6, R = 1L << 7;
    static final long ZL = 1L << 8, ZR = 1L << 9, PLUS = 1L << 10, MINUS = 1L << 11;
    static final long LEFT = 1L << 12, UP = 1L << 13, RIGHT = 1L << 14, DOWN = 1L << 15;
    static final int STICK_MAX = 32767;

    /** One controller's state: buttons and sticks (up and right positive). */
    static final class State {
        long buttons;
        int lx, ly, rx, ry;

        void clear() { buttons = 0; lx = ly = rx = ry = 0; }

        void set(State o) { buttons = o.buttons; lx = o.lx; ly = o.ly; rx = o.rx; ry = o.ry; }

        boolean same(State o) { return buttons == o.buttons && lx == o.lx && ly == o.ly && rx == o.rx && ry == o.ry; }

        boolean idle() { return buttons == 0 && Math.abs(lx) < 2000 && Math.abs(ly) < 2000 && Math.abs(rx) < 2000 && Math.abs(ry) < 2000; }

        /** Both sources at once: buttons together, each stick from whichever is pushed further. */
        static void merge(State a, State b, State out) {
            out.buttons = a.buttons | b.buttons;
            boolean ua = (long) a.lx * a.lx + (long) a.ly * a.ly >= (long) b.lx * b.lx + (long) b.ly * b.ly;
            out.lx = ua ? a.lx : b.lx; out.ly = ua ? a.ly : b.ly;
            boolean ra = (long) a.rx * a.rx + (long) a.ry * a.ry >= (long) b.rx * b.rx + (long) b.ry * b.ry;
            out.rx = ra ? a.rx : b.rx; out.ry = ra ? a.ry : b.ry;
        }
    }

    static int axis(float v) {
        if (v > 1f) v = 1f; if (v < -1f) v = -1f;
        return Math.round(v * STICK_MAX);
    }

    private Pad() {}
}
