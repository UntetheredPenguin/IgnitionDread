package com.orbitals.share;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Shader;
import android.view.MotionEvent;
import android.view.View;

/** The sign of the menu that is pulled out from the left side (24 Dec: instead of the cog): a thin faint bar, blue, white and red. A tap or a pull to the right opens it. */
final class PullBar extends View {
    static final int TOUCH_DP = 28;
    View stick;   // the touch controls: while they show, only the first 13 dp are the bar's (24 Dec): the stick's edge lies beside it
    private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG); private final RectF r = new RectF(); private final float dp; private final Runnable open; private float downX; private boolean held;
    PullBar(Context c, Runnable open) { super(c); this.open = open; dp = getResources().getDisplayMetrics().density; setFocusable(false); setContentDescription("Menu"); }   // (not focusable: else Android keeps the first D-pad press after a touch for itself)
    @Override protected void onSizeChanged(int w, int h, int ow, int oh) {
        r.set(5 * dp, 0, 7 * dp, h);
        p.setShader(new LinearGradient(0, 0, 0, h, new int[] {Eclipse.BLUE, Eclipse.WHITE, Eclipse.RED}, new float[] {.3f, .5f, .7f}, Shader.TileMode.CLAMP));
    }
    @Override protected void onDraw(Canvas c) { p.setAlpha(held ? 255 : 115); c.drawRoundRect(r, dp, dp, p); }
    @Override public boolean onTouchEvent(MotionEvent e) {
        switch (e.getActionMasked()) {
            case MotionEvent.ACTION_DOWN: if (stick != null && stick.getVisibility() == VISIBLE && e.getX() > 13 * dp) return false; downX = e.getX(); held = true; invalidate(); return true;
            case MotionEvent.ACTION_MOVE: if (held && e.getX() - downX > 24 * dp) { held = false; invalidate(); open.run(); } return true;
            case MotionEvent.ACTION_UP: if (held) { held = false; invalidate(); open.run(); } return true;
            case MotionEvent.ACTION_CANCEL: held = false; invalidate(); return true;
            default: return true;
        }
    }
}
