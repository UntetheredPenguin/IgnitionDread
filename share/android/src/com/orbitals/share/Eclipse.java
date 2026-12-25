package com.orbitals.share;

import android.content.Context;
import android.graphics.BlurMaskFilter;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.view.View;

/** The look of our launchers (24 Dec, our design; as the Mac's PCStyleUI.swift and the iPhone's EclipseLauncher.swift): black space, a planet in eclipse, slanted rows.
 *  Fonts: Barlow and Unbounded (SIL Open Font License, assets/fonts). */
final class Eclipse {
    static final int BLUE = 0xff2f86ff, RED = 0xffff3345, HEAD = 0xff82bdff, WHITE = 0xffeef1ff, DIM = 0xff9fadd2, TEXT = 0xffcbd5f3, INK = 0xff04060f, ROW = 0xcc111b3a, SEL = 0xff1b2c66, RIM = 0xff3a519c, NET = 0xff25935a, HOME = 0xff2f6fe0;
    static Typeface label, text, semi, logo;

    static void load(Context c) {
        if (label != null) return;
        label = font(c, "Barlow-ExtraBoldItalic.ttf", Typeface.create("sans-serif-black", Typeface.ITALIC)); text = font(c, "Barlow-Regular.ttf", Typeface.SANS_SERIF); semi = font(c, "Barlow-SemiBold.ttf", Typeface.DEFAULT_BOLD);
        try { logo = new Typeface.Builder(c.getAssets(), "fonts/Unbounded.ttf").setFontVariationSettings("'wght' 800").build(); } catch (RuntimeException e) { logo = null; }
        if (logo == null) logo = Typeface.DEFAULT_BOLD;
    }
    private static Typeface font(Context c, String f, Typeface other) { try { return Typeface.createFromAsset(c.getAssets(), "fonts/" + f); } catch (RuntimeException e) { return other; } }

    /** A slanted shape. Selected or pressed: brighter, with the bar from blue to red at its left (and a thin line round the rest) */
    static final class Slant extends Drawable {
        private final int fill, sel; private final boolean line; private final float dp, k; private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG); private boolean on;
        Slant(Context c, int fill, int sel, boolean line) { this(c, fill, sel, line, 0.21f); }
        Slant(Context c, int fill, int sel, boolean line, float k) { this.fill = fill; this.sel = sel; this.line = line; this.k = k; dp = c.getResources().getDisplayMetrics().density; }
        private static Path path(float l, float t, float r, float b, float s) { Path q = new Path(); q.moveTo(l + s, t); q.lineTo(r, t); q.lineTo(r - s, b); q.lineTo(l, b); q.close(); return q; }
        @Override public void draw(Canvas c) {
            float l = getBounds().left, t = getBounds().top, r = getBounds().right, b = getBounds().bottom, s = (b - t) * k, w = 6 * dp;
            p.setStyle(Paint.Style.FILL); p.setShader(null); p.setColor(on ? sel : fill); if (p.getColor() != 0) c.drawPath(path(l, t, r, b, s), p);
            if (!on || sel == fill) return;
            if (fill == RED) { p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(2 * dp); p.setColor(0xffffffff); c.drawPath(path(l + dp, t + dp, r - dp, b - dp, s), p); p.setStyle(Paint.Style.FILL); return; }
            if (line) { p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(dp); p.setColor(RIM); float h = dp / 2; Path q = new Path(); q.moveTo(l + s + w, t + h); q.lineTo(r - h, t + h); q.lineTo(r - s - h, b - h); q.lineTo(l + w, b - h); c.drawPath(q, p); p.setStyle(Paint.Style.FILL); }
            p.setColor(0xffffffff); p.setShader(new LinearGradient(0, t, 0, b, BLUE, RED, Shader.TileMode.CLAMP)); c.drawPath(path(l, t, l + s + w, b, s), p); p.setShader(null);
        }
        @Override public boolean isStateful() { return true; }
        @Override protected boolean onStateChange(int[] st) { boolean o = false; for (int x : st) if (x == android.R.attr.state_selected || x == android.R.attr.state_pressed) o = true; if (o == on) return false; on = o; invalidateSelf(); return true; }
        @Override public void setAlpha(int a) { } @Override public void setColorFilter(ColorFilter f) { } @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
    }

    /** A line from blue to red */
    static final class Line extends Drawable {
        private final Paint p = new Paint(); private final boolean full; Line(boolean full) { this.full = full; }
        @Override public void draw(Canvas c) { p.setShader(full ? new LinearGradient(getBounds().left, 0, getBounds().right, 0, BLUE, RED, Shader.TileMode.CLAMP) : new LinearGradient(getBounds().left, 0, getBounds().right, 0, new int[]{BLUE, 0xff24335f, 0xff24335f, RED}, null, Shader.TileMode.CLAMP)); c.drawRect(getBounds(), p); }
        @Override public void setAlpha(int a) { } @Override public void setColorFilter(ColorFilter f) { } @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
    }

    /** Space, stars and the planet: x, y its middle (parts of the size), r its radius (part of the height) */
    static final class Sky extends View {
        private float ax = .92f, ay = .92f, r = .25f; private int strength = 70;
        Sky(Context c) { super(c); setLayerType(LAYER_TYPE_SOFTWARE, null); }   // the glow (BlurMaskFilter) needs it; drawn once per page
        void place(float x, float y, float radius, int s) { ax = x; ay = y; r = radius; strength = s; invalidate(); }
        @Override protected void onDraw(Canvas c) {
            float w = getWidth(), h = getHeight(), dp = getResources().getDisplayMetrics().density; if (w <= 0 || h <= 0) return;
            Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
            p.setShader(new RadialGradient(w * .62f, h * .45f, Math.max(w, h) * .8f, new int[]{0xff101b3f, 0xff070b1c, 0xff020308}, new float[]{0, .58f, 1}, Shader.TileMode.CLAMP)); c.drawRect(0, 0, w, h, p); p.setShader(null);
            long x = 7; for (int i = 0; i < 64; i++) { x = x * 16807 % 2147483647L; float sx = x / 2147483647f; x = x * 16807 % 2147483647L; float sy = x / 2147483647f; p.setColor(0xffcfe0ff); p.setAlpha(new int[]{90, 140, 216}[i % 3]); c.drawCircle(sx * w, sy * h, new float[]{.7f, .9f, 1.3f}[i % 3] * dp, p); }
            float cx = w * ax, cy = h * ay, R = h * r;
            Shader rim = new LinearGradient(cx - R, cy + R * .4f, cx + R, cy - R * .4f, new int[]{0xff2380ff, 0xff2f8bff, WHITE, 0xffff3347, 0xffff2438}, new float[]{0, .28f, .48f, .7f, 1}, Shader.TileMode.CLAMP);
            p.setColor(0xffffffff); p.setAlpha(strength); p.setShader(rim); p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(R * .12f); p.setMaskFilter(new BlurMaskFilter(R * .22f, BlurMaskFilter.Blur.NORMAL)); c.drawCircle(cx, cy, R, p); p.setMaskFilter(null);
            p.setShader(null); p.setStyle(Paint.Style.FILL); p.setColor(INK); c.drawCircle(cx, cy, R, p);
            p.setShader(rim); p.setColor(0xffffffff); p.setAlpha(strength); p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(Math.max(2.5f * dp, R * .045f)); c.drawCircle(cx, cy, R, p);
        }
    }
    private Eclipse() { }
}
