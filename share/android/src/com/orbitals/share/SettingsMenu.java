package com.orbitals.share;

import android.content.Context;
import android.view.Gravity;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * The menu over the stream (Select + Start on a controller, or the bar at the left side): player 2's field of view, live, and leaving the game. Works with a controller alone
 * (StreamActivity sends it up / down / left / right / confirm / back) or by touch. While it is open the game gets no input from this device.
 */
final class SettingsMenu extends LinearLayout {
    interface Host {
        void fov2Step(int dir);   // the bottom screen's
        void fovStep(int dir);   // -1 narrower, +1 wider
        void fovDefault();
        void closeMenu();
        void leaveGame();
        void quitApp();   // leaves the game and closes ExoLink
        void panToggle();
        void touchStep(int dir);   // on-screen controls: Auto / On / Off
        void camStep(int dir);     // the camera stick on the screen: its speed
        void hudToggle();          // the fps / ms / player line
        void nintendoToggle();     // Controller layout: automatic, Nintendo, Xbox
        void reloadSecond();   // the second screen's picture back (after the system's launcher or a close took it)   // Pan and scan: centre crop ⇄ follow the player (the other player's video, on a second screen)
    }

    static final int UP = 0, DOWN = 1, LEFT = 2, RIGHT = 3, OK = 4, BACK = 5;
    private static final int R_RESUME = 0, R_FOV = 1, R_FOV2 = 2, R_DEFAULT = 3, R_PAN = 4, R_SECOND = 5, R_TOUCH = 6, R_CAM = 7, R_BUTTONS = 8, R_HUD = 9, R_LEAVE = 10, R_QUIT = 11;

    private final Host host;
    // A row: its name, one short line under it, the value at the right (24 Dec: the look of our launchers and of ExoLink for PC)
    private static final String[][] NAMES = {{"Resume", ""}, {"Field of view", ""}, {"Field of view, bottom", ""}, {"Reset field of view", ""}, {"Second screen", ""},
        {"Reload second screen", ""}, {"On-screen controls", ""}, {"Camera stick speed", ""}, {"Controller layout", ""}, {"Speed line", ""}, {"Leave the game", ""}, {"Quit ExoLink", ""}};
    private final LinearLayout[] rows = new LinearLayout[NAMES.length]; private final TextView[] names = new TextView[NAMES.length], notes = new TextView[NAMES.length], values = new TextView[NAMES.length];
    private int sel;
    private final float dp;

    SettingsMenu(Context c, Host h) {
        super(c);
        host = h;
        dp = getResources().getDisplayMetrics().density;
        setOrientation(VERTICAL);
        Eclipse.load(c);
        int pad = (int) (9 * dp);
        setPadding(pad, pad, pad, pad);
        setClickable(true);   // touches on the panel stay here, not on the controls under it
        setFocusable(true);
        setFocusableInTouchMode(true);
        TextView title = line(c, "EXOLINK", 15, Eclipse.HEAD); title.setTypeface(Eclipse.label); title.setPadding((int) (4 * dp), 0, 0, (int) (8 * dp)); addView(title);
        for (int i = 0; i < rows.length; i++) {
            LinearLayout r = new LinearLayout(c); r.setGravity(Gravity.CENTER_VERTICAL); r.setPadding((int) (13 * dp), (int) (6 * dp), (int) (11 * dp), (int) (6 * dp));
            r.setBackground(new Eclipse.Slant(c, i == R_RESUME ? Eclipse.RED : Eclipse.ROW, i == R_RESUME ? Eclipse.RED : Eclipse.SEL, true));
            LinearLayout left = new LinearLayout(c); left.setOrientation(VERTICAL);
            names[i] = line(c, NAMES[i][0], 13, Eclipse.WHITE); names[i].setTypeface(Eclipse.semi); left.addView(names[i]);
            notes[i] = line(c, NAMES[i][1], 11, Eclipse.DIM); notes[i].setTypeface(Eclipse.text); notes[i].setVisibility(NAMES[i][1].isEmpty() ? View.GONE : View.VISIBLE); left.addView(notes[i]);
            values[i] = line(c, "", 12, Eclipse.HEAD); values[i].setTypeface(Eclipse.semi);
            r.addView(left, new LayoutParams(0, LayoutParams.WRAP_CONTENT, 1)); r.addView(values[i]);
            final int row = i;
            r.setOnClickListener(v -> { sel = row; highlight(); activate(row, OK, v, 0); });
            LayoutParams lp = new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT); lp.bottomMargin = (int) (9 * dp); addView(r, lp); rows[i] = r;
        }
        TextView hint = line(c, "Select + Start: open or close", 11, Eclipse.DIM); hint.setTypeface(Eclipse.text); hint.setPadding((int) (4 * dp), (int) (3 * dp), 0, 0); addView(hint);
        // the field of view row: touching its left half is narrower, its right half wider
        rows[R_FOV].setOnTouchListener((v, e) -> {
            if (e.getActionMasked() == android.view.MotionEvent.ACTION_UP) { sel = R_FOV; highlight(); host.fovStep(e.getX() < v.getWidth() / 2f ? -1 : 1); }
            return true;
        });
        rows[R_FOV2].setOnTouchListener((v, e) -> {
            if (e.getActionMasked() == android.view.MotionEvent.ACTION_UP) { sel = R_FOV2; highlight(); host.fov2Step(e.getX() < v.getWidth() / 2f ? -1 : 1); }
            return true;
        });
        rows[R_FOV2].setVisibility(View.GONE);
        rows[R_TOUCH].setOnTouchListener((v, e) -> {   // its left half: the previous mode, its right half: the next
            if (e.getActionMasked() == android.view.MotionEvent.ACTION_UP) { sel = R_TOUCH; highlight(); host.touchStep(e.getX() < v.getWidth() / 2f ? -1 : 1); }
            return true;
        });
        rows[R_CAM].setOnTouchListener((v, e) -> {
            if (e.getActionMasked() == android.view.MotionEvent.ACTION_UP) { sel = R_CAM; highlight(); host.camStep(e.getX() < v.getWidth() / 2f ? -1 : 1); }
            return true;
        });
        setToggles("Auto", 72, true, "Auto");
        setFov("Field of view", "");
        highlight();
    }

    private TextView line(Context c, String t, int size, int color) { TextView v = new TextView(c); v.setText(t); v.setTextSize(size); v.setTextColor(color); return v; }
    void reset() { sel = R_RESUME; highlight(); }

    void setPan(boolean follow) { values[R_PAN].setText(follow ? "Follows" : "Middle"); }

    void setToggles(String touch, int cam, boolean hud, String layout) {
        values[R_CAM].setText("‹  " + cam + " %  ›");
        values[R_TOUCH].setText("‹  " + touch + "  ›");
        values[R_BUTTONS].setText(layout);
        values[R_HUD].setText(hud ? "On" : "Off");
    }

    void setFov(String line, String more) {
        values[R_FOV].setText("‹  " + line + "  ›");
    }

    /** Two screens, and the host lets this device set both views (24 Dec): a row for each screen; null = one row */
    void setFov2(String line) {
        names[R_FOV].setText(line == null ? "Field of view" : "Field of view, top"); rows[R_FOV2].setVisibility(line == null ? View.GONE : View.VISIBLE);
        if (line != null) values[R_FOV2].setText("‹  " + line + "  ›"); else if (sel == R_FOV2) { sel = R_FOV; highlight(); }
    }

    private void highlight() {
        for (int i = 0; i < rows.length; i++) rows[i].setSelected(i == sel);
        View r = rows[sel]; if (r.getHeight() > 0) r.requestRectangleOnScreen(new android.graphics.Rect(0, 0, r.getWidth(), r.getHeight()));   // the chosen row in sight (the menu scrolls)
    }

    /** A controller's press while the menu is open. */
    void nav(int what) {
        switch (what) {
            case UP: do sel = (sel + rows.length - 1) % rows.length; while (rows[sel].getVisibility() != View.VISIBLE); highlight(); break;
            case DOWN: do sel = (sel + 1) % rows.length; while (rows[sel].getVisibility() != View.VISIBLE); highlight(); break;
            case BACK: host.closeMenu(); break;
            default: activate(sel, what, null, 0); break;
        }
    }

    private void activate(int row, int what, View v, int unused) {   // left / right change the field of view; A presses the other rows
        if (row == R_FOV) {
            if (what == LEFT) host.fovStep(-1);
            else if (what == RIGHT) host.fovStep(1);
            return;
        }
        if (row == R_FOV2) { if (what == LEFT) host.fov2Step(-1); else if (what == RIGHT) host.fov2Step(1); return; }
        if (row == R_TOUCH) { host.touchStep(what == LEFT ? -1 : 1); return; }
        if (row == R_CAM) { host.camStep(what == LEFT ? -1 : 1); return; }
        if (row == R_BUTTONS) { host.nintendoToggle(); return; }
        if (row == R_HUD) { host.hudToggle(); return; }
        if (what != OK) return;
        if (row == R_DEFAULT) host.fovDefault();
        else if (row == R_PAN) host.panToggle();
        else if (row == R_SECOND) host.reloadSecond();
        else if (row == R_RESUME) host.closeMenu();
        else if (row == R_LEAVE) host.leaveGame();
        else if (row == R_QUIT) host.quitApp();
    }
}
