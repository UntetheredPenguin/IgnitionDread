package com.orbitals.share;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.view.HapticFeedbackConstants;
import android.view.MotionEvent;
import android.view.View;

import java.util.ArrayList;
import java.util.List;

/**
 * On-screen Switch controls, drawn over the picture. Layout in units of the view's height so it scales from phones to tablets:
 * left stick bottom-left, d-pad beside it, A/B/X/Y bottom-right with the right stick beside them, L/ZL and R/ZR in the top corners, - and + at the top middle,
 * small L3 / R3 above the sticks. Multi-touch: each finger holds the control it went down on (a stick follows it anywhere).
 */
final class TouchControls extends View {
    interface Sink { void onTouchState(Pad.State s); }

    private static final int K_BUTTON = 0, K_STICK = 1, K_DPAD = 2;

    private static final class Control {
        final int kind; final long bit; final String label; final boolean right;   // right: the right stick
        float cx, cy, r; RectF rect;   // circle (cx, cy, r), or rect for shoulders
        int pointer = -1; float dx, dy;   // the finger holding it; stick deflection -1..1
        long dpadBits;
        Control(int kind, long bit, String label, boolean right) { this.kind = kind; this.bit = bit; this.label = label; this.right = right; }
        boolean hit(float x, float y, float slack) {
            if (rect != null) return x >= rect.left - slack && x <= rect.right + slack && y >= rect.top - slack && y <= rect.bottom + slack;
            float ddx = x - cx, ddy = y - cy, rr = r + slack;
            return ddx * ddx + ddy * ddy <= rr * rr;
        }
    }

    private final List<Control> controls = new ArrayList<>();
    private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG), stroke = new Paint(Paint.ANTI_ALIAS_FLAG), text = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Pad.State state = new Pad.State();
    private Sink sink;
    private float opacity = 0.45f;

    TouchControls(Context c) {
        super(c);
        controls.add(new Control(K_STICK, 0, "", false));
        controls.add(new Control(K_STICK, 0, "", true));
        controls.add(new Control(K_DPAD, 0, "", false));
        controls.add(new Control(K_BUTTON, Pad.A, "A", false));
        controls.add(new Control(K_BUTTON, Pad.B, "B", false));
        controls.add(new Control(K_BUTTON, Pad.X, "X", false));
        controls.add(new Control(K_BUTTON, Pad.Y, "Y", false));
        controls.add(new Control(K_BUTTON, Pad.L, "L", false));
        controls.add(new Control(K_BUTTON, Pad.ZL, "ZL", false));
        controls.add(new Control(K_BUTTON, Pad.R, "R", false));
        controls.add(new Control(K_BUTTON, Pad.ZR, "ZR", false));
        controls.add(new Control(K_BUTTON, Pad.MINUS, "−", false));
        controls.add(new Control(K_BUTTON, Pad.PLUS, "+", false));
        controls.add(new Control(K_BUTTON, Pad.LS, "L3", false));
        controls.add(new Control(K_BUTTON, Pad.RS, "R3", false));
        stroke.setStyle(Paint.Style.STROKE);
        text.setTextAlign(Paint.Align.CENTER);
        text.setFakeBoldText(true);
        setHapticFeedbackEnabled(true);
    }

    void setSink(Sink s) { sink = s; }

    private int camSpeed = 72;   // the camera stick, 30..100 %
    void setCamSpeed(int pct) { camSpeed = Math.max(30, Math.min(100, pct)); }

    void setOpacity(float o) { opacity = o; invalidate(); }

    @Override
    protected void onSizeChanged(int w, int h, int ow, int oh) {
        layoutControls(w, h, 0, 0);
    }

    /**
     * Everything hugs the screen's edges, the middle stays clear for the picture (units of the view's height u, margin m):
     * top corners: ZL over L as pills, with - / + beside ZL / ZR; bottom-left: the left stick in the corner, the d-pad beside it along the bottom, L3 above the stick;
     * bottom-right: A/B/X/Y in the corner with room between them, the right stick beside them along the bottom, R3 above the diamond. insetL / insetR: a notch or rounded corners.
     */
    void layoutControls(int w, int h, float insetL, float insetR) {
        float u = h, m = 0.035f * u, L = m + insetL, R = w - m - insetR, B = h - m;
        float face = 0.068f * u, step = 0.15f * u;                 // A/B/X/Y radius and spacing (no two touch: 2 * 0.068 < 0.15 * 1.414)
        float dcx = R - step - face, dcy = B - step - face;        // diamond centre
        for (Control c : controls) {
            c.rect = null;
            switch (c.label) {
                case "A": c.cx = dcx + step; c.cy = dcy; c.r = face; break;
                case "B": c.cx = dcx; c.cy = dcy + step; c.r = face; break;
                case "X": c.cx = dcx; c.cy = dcy - step; c.r = face; break;
                case "Y": c.cx = dcx - step; c.cy = dcy; c.r = face; break;
                case "ZL": c.rect = new RectF(L, m, L + 0.30f * u, m + 0.10f * u); break;
                case "L": c.rect = new RectF(L, m + 0.13f * u, L + 0.30f * u, m + 0.23f * u); break;
                case "ZR": c.rect = new RectF(R - 0.30f * u, m, R, m + 0.10f * u); break;
                case "R": c.rect = new RectF(R - 0.30f * u, m + 0.13f * u, R, m + 0.23f * u); break;
                case "−": c.r = 0.05f * u; c.cx = L + 0.30f * u + 0.04f * u + c.r; c.cy = m + 0.05f * u; break;
                case "+": c.r = 0.05f * u; c.cx = R - 0.30f * u - 0.04f * u - c.r; c.cy = m + 0.05f * u; break;
                case "L3": c.r = 0.045f * u; c.cx = L + 0.17f * u; c.cy = B - 0.34f * u - 0.04f * u - c.r; break;
                case "R3": c.r = 0.045f * u; c.cx = dcx; c.cy = dcy - step - face - 0.04f * u - c.r; break;
                default:
                    if (c.kind == K_STICK && !c.right) { c.r = 0.17f * u; c.cx = L + c.r; c.cy = B - c.r; }
                    else if (c.kind == K_STICK) { c.r = 0.12f * u; c.cx = dcx - step - face - 0.05f * u - c.r; c.cy = B - c.r; }
                    else if (c.kind == K_DPAD) { c.r = 0.12f * u; c.cx = L + 0.34f * u + 0.05f * u + c.r; c.cy = B - c.r; }
            }
        }
        text.setTextSize(0.05f * u);
        stroke.setStrokeWidth(Math.max(2f, 0.006f * u));
        invalidate();
    }

    @Override
    protected void onDraw(Canvas cv) {
        int a = Math.round(255 * opacity);
        for (Control c : controls) {
            boolean down = c.pointer >= 0;
            fill.setColor(down ? 0xffffffff : 0xff202020); fill.setAlpha(down ? Math.round(a * 0.9f) : Math.round(a * 0.6f));
            stroke.setColor(0xffffffff); stroke.setAlpha(a);
            text.setColor(down ? 0xff000000 : 0xffffffff); text.setAlpha(Math.min(255, a + 60));
            if (c.rect != null) {
                float rr = c.rect.height() / 2;
                cv.drawRoundRect(c.rect, rr, rr, fill); cv.drawRoundRect(c.rect, rr, rr, stroke);
                cv.drawText(c.label, c.rect.centerX(), c.rect.centerY() + text.getTextSize() * 0.35f, text);
            } else if (c.kind == K_STICK) {
                fill.setColor(0xff202020); fill.setAlpha(Math.round(a * 0.5f));
                cv.drawCircle(c.cx, c.cy, c.r, fill); cv.drawCircle(c.cx, c.cy, c.r, stroke);
                fill.setColor(0xffffffff); fill.setAlpha(Math.round(a * (down ? 1f : 0.7f)));
                cv.drawCircle(c.cx + c.dx * c.r * 0.6f, c.cy - c.dy * c.r * 0.6f, c.r * 0.42f, fill);
            } else if (c.kind == K_DPAD) {
                float s = c.r * 0.36f;
                drawArrow(cv, c, Pad.UP, c.cx, c.cy - c.r * 0.62f, s, a);
                drawArrow(cv, c, Pad.DOWN, c.cx, c.cy + c.r * 0.62f, s, a);
                drawArrow(cv, c, Pad.LEFT, c.cx - c.r * 0.62f, c.cy, s, a);
                drawArrow(cv, c, Pad.RIGHT, c.cx + c.r * 0.62f, c.cy, s, a);
            } else {
                cv.drawCircle(c.cx, c.cy, c.r, fill); cv.drawCircle(c.cx, c.cy, c.r, stroke);
                cv.drawText(c.label, c.cx, c.cy + text.getTextSize() * 0.35f, text);
            }
        }
    }

    private void drawArrow(Canvas cv, Control c, long bit, float x, float y, float s, int a) {
        boolean on = (c.dpadBits & bit) != 0;
        fill.setColor(on ? 0xffffffff : 0xff202020); fill.setAlpha(on ? Math.round(a * 0.9f) : Math.round(a * 0.6f));
        RectF r = new RectF(x - s, y - s, x + s, y + s);
        cv.drawRoundRect(r, s * 0.3f, s * 0.3f, fill); cv.drawRoundRect(r, s * 0.3f, s * 0.3f, stroke);
    }

    @Override
    public boolean onTouchEvent(MotionEvent e) {
        int act = e.getActionMasked();
        int idx = e.getActionIndex();
        switch (act) {
            case MotionEvent.ACTION_DOWN:
            case MotionEvent.ACTION_POINTER_DOWN: {
                float x = e.getX(idx), y = e.getY(idx); int id = e.getPointerId(idx);
                Control best = null;
                for (Control c : controls) if (c.pointer < 0 && c.hit(x, y, 0)) { best = c; break; }
                if (best == null) for (Control c : controls) if (c.pointer < 0 && c.hit(x, y, getHeight() * 0.04f)) { best = c; break; }
                if (best != null) {
                    best.pointer = id;
                    track(best, x, y);
                    if (best.kind == K_BUTTON) performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY);
                }
                break;
            }
            case MotionEvent.ACTION_MOVE:
                for (int i = 0; i < e.getPointerCount(); i++) {
                    int id = e.getPointerId(i);
                    for (Control c : controls) if (c.pointer == id) track(c, e.getX(i), e.getY(i));
                }
                break;
            case MotionEvent.ACTION_UP:
            case MotionEvent.ACTION_POINTER_UP:
            case MotionEvent.ACTION_CANCEL: {
                int id = act == MotionEvent.ACTION_CANCEL ? -2 : e.getPointerId(idx);
                for (Control c : controls) if (c.pointer >= 0 && (id == -2 || c.pointer == id)) { c.pointer = -1; c.dx = c.dy = 0; c.dpadBits = 0; }
                break;
            }
            default:
                return true;
        }
        publish();
        invalidate();
        return true;
    }

    private void track(Control c, float x, float y) {
        if (c.kind == K_STICK) {
            float dx = (x - c.cx) / c.r, dy = (c.cy - y) / c.r, len = (float) Math.hypot(dx, dy);
            if (len > 1f) { dx /= len; dy /= len; }
            c.dx = dx; c.dy = dy;
        } else if (c.kind == K_DPAD) {
            float dx = x - c.cx, dy = y - c.cy, dead = c.r * 0.2f; long b = 0;
            if (Math.abs(dx) > dead && Math.abs(dx) > Math.abs(dy) * 0.5f) b |= dx < 0 ? Pad.LEFT : Pad.RIGHT;   // diagonals when both are well off-centre
            if (Math.abs(dy) > dead && Math.abs(dy) > Math.abs(dx) * 0.5f) b |= dy < 0 ? Pad.UP : Pad.DOWN;
            if (b != c.dpadBits && b != 0) performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK);
            c.dpadBits = b;
        }
    }

    /** The camera stick on the screen (0..1 from its centre): the game ignores the first third of the right stick, so the value starts just past that, rises gently and ends at the speed chosen in the menu (72 %).
     *  The same curve as the iPhone app's (DmGamepad.m). Controllers do not pass here. */
    float cameraTilt(float d) { return d <= 0.1f ? 0 : 0.32f + 0.0068f * camSpeed * (float) Math.pow(Math.min((d - 0.1f) / 0.9f, 1f), 1.5); }

    private void publish() {
        state.clear();
        for (Control c : controls) {
            if (c.pointer < 0) continue;
            if (c.kind == K_BUTTON) state.buttons |= c.bit;
            else if (c.kind == K_DPAD) state.buttons |= c.dpadBits;
            else if (c.right) {
                float d = (float) Math.hypot(c.dx, c.dy), m = d > 0 ? cameraTilt(d) / d : 0;
                state.rx = Pad.axis(c.dx * m); state.ry = Pad.axis(c.dy * m);
            }
            else { state.lx = Pad.axis(c.dx); state.ly = Pad.axis(c.dy); }
        }
        if (sink != null) sink.onTouchState(state);
    }

    /** Lets go of everything (hidden, or the app paused). */
    void releaseAll() {
        for (Control c : controls) { c.pointer = -1; c.dx = c.dy = 0; c.dpadBits = 0; }
        publish();
        invalidate();
    }
}
