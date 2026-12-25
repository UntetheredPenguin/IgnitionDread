package com.orbitals.share;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.widget.ScrollView;
import android.widget.TextView;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.util.Map;
import java.util.TreeMap;

/** "Generate a bug report": the device, the options and this app's own last log lines as one text, shown in full first and then handed to Android's share sheet. Nothing is sent by itself.
 *  Addresses and codes are taken out; friends, room codes and typed addresses are never put in. */
final class ProblemReport {
    private static final int MAX = 90_000;   // the share sheet takes well under 1 MB

    static String mask(String s) {
        return s.replaceAll("(?<![\\w.])(?:\\d{1,3}\\.){3}\\d{1,3}(?![\\w.])", "[ip]")
                .replaceAll("(?<![\\w:])(?:[0-9a-fA-F]{1,4}:){4,7}[0-9a-fA-F]{0,4}(?:%\\w+)?|(?<![\\w:])(?:[0-9a-fA-F]{1,4}:){1,6}:[0-9a-fA-F:]*(?:%\\w+)?", "[ipv6]")
                .replaceAll("\\b(?:[bcdfghjklmnpqrstvwxz][aeiouy]){2}(?:-(?:[bcdfghjklmnpqrstvwxz][aeiouy]){2}){3}\\b", "[room code]")
                .replaceAll("\\b[0-9A-HJKMNP-TV-Z]{4}(?:-[0-9A-HJKMNP-TV-Z]{4}){3}\\b", "[friend code]")
                .replaceAll("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", "[email]")
                .replaceAll("(?i)(Orbitals on )[^\\s\"',]+", "$1[computer]");
    }

    static String make(Activity a, SharedPreferences prefs) {
        StringBuilder b = new StringBuilder("PROBLEM REPORT (Orbitals ExoLink for Android)\n\nWhat happened: (please describe it here)\n\n");
        b.append("Device: ").append(Build.MANUFACTURER).append(' ').append(Build.MODEL).append(", Android ").append(Build.VERSION.RELEASE).append('\n');
        try { b.append("App: ").append(a.getPackageManager().getPackageInfo(a.getPackageName(), 0).versionName).append('\n'); } catch (Exception e) { /* its own package is always there */ }
        b.append("\nOptions:\n");
        for (Map.Entry<String, ?> e : new TreeMap<>(prefs.getAll()).entrySet())   // switches and sliders only: texts can hold addresses, names and codes
            if (e.getValue() instanceof Boolean || e.getValue() instanceof Number) b.append(e.getKey()).append(" = ").append(e.getValue()).append('\n');
        b.append("\nLast log lines:\n");
        StringBuilder log = new StringBuilder();
        try {
            Process p = new ProcessBuilder("logcat", "-d", "-v", "time", "-t", "1500").redirectErrorStream(true).start();
            try (BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()))) { for (String l; (l = r.readLine()) != null; ) log.append(l).append('\n'); }
        } catch (Exception e) { log.append("(not readable: ").append(e.getClass().getSimpleName()).append(")\n"); }
        String l = log.length() > MAX ? log.substring(log.length() - MAX) : log.toString();
        return mask(b + l);
    }

    static void show(Activity a, SharedPreferences prefs) {
        new Thread(() -> {
            String text = make(a, prefs);
            a.runOnUiThread(() -> {
                if (a.isFinishing()) return;
                TextView t = new TextView(a); t.setText(text); t.setTextSize(11); t.setTextIsSelectable(false);
                int p = (int) (16 * a.getResources().getDisplayMetrics().density); t.setPadding(p, p, p, p);
                ScrollView s = new ScrollView(a); s.addView(t);
                new AlertDialog.Builder(a).setTitle("Please read it first").setView(s).setNegativeButton("Cancel", null)
                        .setPositiveButton("Share", (d, w) -> a.startActivity(Intent.createChooser(new Intent(Intent.ACTION_SEND).setType("text/plain")
                                .putExtra(Intent.EXTRA_SUBJECT, "Orbitals ExoLink bug report").putExtra(Intent.EXTRA_TEXT, text), "Share the report"))).show();
            });
        }).start();
    }
}
