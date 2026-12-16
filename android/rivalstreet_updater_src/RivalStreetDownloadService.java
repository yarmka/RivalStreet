package com.rivalstreet.updater;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;

import androidx.core.app.NotificationCompat;

import java.io.File;
import java.io.FileOutputStream;
import java.io.RandomAccessFile;
import java.security.MessageDigest;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.Locale;

/**
 * Foreground service that downloads the update APK so it keeps running when the game is in the
 * background / screen is off. Shows a progress notification (with a cancel action) and a
 * "ready" notification when finished. No system DownloadManager involved.
 * State is exposed through static fields that the plugin polls.
 *
 * Resume: the download goes to <apk>.part with a <apk>.meta (url/size/sha256). If the connection drops or the
 * app is killed, the next start continues from the end of the .part (HTTP Range) as long as the meta matches;
 * the last 64 KB are dropped first so a torn write can never end up inside the file. The final <apk> name is only
 * given after the SHA-256 matches, so a corrupt APK can never be offered for install.
 */
public class RivalStreetDownloadService extends Service {
    public static final String ACTION_START = "com.rivalstreet.updater.START";
    public static final String ACTION_CANCEL = "com.rivalstreet.updater.CANCEL";
    public static final int NID_PROGRESS = 7301;
    public static final int NID_DONE = 7302;
    static final String CH_PROGRESS = "rivalstreet_update_progress";
    static final String CH_DONE = "rivalstreet_update_done";

    /** 0 idle, 1 running, 2 done, 3 failed, 4 cancelled */
    public static volatile int status = 0;
    public static volatile long downloaded = 0;
    public static volatile long total = 0;
    public static volatile double speed = 0;
    public static volatile boolean cancelRequested = false;
    public static volatile boolean verifying = false;
    public static volatile long resumedFrom = 0;
    /** "" none, "network" (partial file kept, can resume), "corrupt" (partial deleted), "http" */
    public static volatile String error = "";

    private Thread worker;
    private PowerManager.WakeLock wake;
    private String title = "RivalStreet";

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent == null) {
            stopSelf();
            return START_NOT_STICKY;
        }
        if (ACTION_CANCEL.equals(intent.getAction())) {
            cancelRequested = true;
            return START_NOT_STICKY;
        }
        if (worker != null && worker.isAlive()) return START_NOT_STICKY;

        final String url = intent.getStringExtra("url");
        final String path = intent.getStringExtra("path");
        final long sizeHint = intent.getLongExtra("size", 0L);
        final String sha = intent.getStringExtra("sha") != null ? intent.getStringExtra("sha").toLowerCase(Locale.US) : "";
        title = intent.getStringExtra("title") != null ? intent.getStringExtra("title") : "RivalStreet";
        cancelRequested = false;
        downloaded = 0;
        total = sizeHint;
        speed = 0;
        verifying = false;
        resumedFrom = 0;
        error = "";
        status = 1;
        createChannels();
        Notification n = progressNotification(0, 0, 0, true, "جاري البدء...");
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NID_PROGRESS, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
        } else {
            startForeground(NID_PROGRESS, n);
        }
        try {
            PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
            wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "rivalstreet:update");
            wake.acquire(40 * 60 * 1000L);
        } catch (Exception e) {
            wake = null;
        }
        worker = new Thread(() -> run(url, path, sizeHint, sha), "rivalstreet-update-download");
        worker.start();
        return START_NOT_STICKY;
    }

    private static String readText(File f) {
        try {
            java.io.FileInputStream in = new java.io.FileInputStream(f);
            byte[] b = new byte[(int) f.length()];
            int n = in.read(b);
            in.close();
            return new String(b, 0, Math.max(0, n), "UTF-8");
        } catch (Exception e) {
            return "";
        }
    }

    private static void writeText(File f, String t) {
        try {
            FileOutputStream o = new FileOutputStream(f);
            o.write(t.getBytes("UTF-8"));
            o.close();
        } catch (Exception e) {
            // ignore
        }
    }

    private static String sha256(File f) throws Exception {
        MessageDigest md = MessageDigest.getInstance("SHA-256");
        java.io.FileInputStream in = new java.io.FileInputStream(f);
        byte[] buf = new byte[65536];
        int r;
        while ((r = in.read(buf)) != -1) md.update(buf, 0, r);
        in.close();
        StringBuilder sb = new StringBuilder();
        for (byte x : md.digest()) sb.append(String.format(Locale.US, "%02x", x));
        return sb.toString();
    }

    private static void wipe(File part, File meta) {
        if (part.exists()) part.delete();
        if (meta.exists()) meta.delete();
    }

    /** Full file on disk: check SHA-256, and only then give it its final name. */
    private boolean finalizeFile(File part, File meta, File out, String sha) throws Exception {
        verifying = true;
        notifyVerifying();
        boolean good = sha.isEmpty() || sha.equals(sha256(part));
        boolean ok = false;
        if (good) {
            ok = part.renameTo(out);
            if (ok && meta.exists()) meta.delete();
        } else {
            wipe(part, meta);   // corrupt: never resume from it
            error = "corrupt";
        }
        verifying = false;
        return ok;
    }

    private void run(String url, String path, long sizeHint, String sha) {
        File part = new File(path + ".part");
        File meta = new File(path + ".meta");
        File out = new File(path);
        boolean ok = false;
        HttpURLConnection c = null;
        FileOutputStream fos = null;
        try {
            if (out.exists()) out.delete();
            String base = url.contains("?") ? url.substring(0, url.indexOf('?')) : url;
            String metaNow = base + "\n" + sizeHint + "\n" + sha;
            long offset = 0;
            boolean complete = part.exists() && meta.exists() && sizeHint > 0 && part.length() == sizeHint
                    && metaNow.equals(readText(meta));
            // resume only if this partial file belongs to exactly this update
            if (complete) {
                // handled below
            } else if (part.exists() && meta.exists() && sizeHint > 0 && metaNow.equals(readText(meta))
                    && part.length() > 65536 && part.length() < sizeHint) {
                offset = part.length() - 65536;   // drop the tail: it may be a torn write
                RandomAccessFile raf = new RandomAccessFile(part, "rw");
                raf.setLength(offset);
                raf.close();
            } else {
                wipe(part, meta);
            }
            writeText(meta, metaNow);

            if (complete) {
                // the app was killed right after the last byte: nothing to download, just verify
                total = sizeHint;
                downloaded = sizeHint;
                ok = finalizeFile(part, meta, out, sha);
            } else {
            int code = 0;
            for (int attempt = 0; attempt < 2; attempt++) {
                String u = url;
                for (int i = 0; i < 8; i++) {
                    c = (HttpURLConnection) new URL(u).openConnection();
                    c.setInstanceFollowRedirects(false);
                    c.setConnectTimeout(15000);
                    c.setReadTimeout(30000);
                    c.setRequestProperty("User-Agent", "RivalStreetGame");
                    c.setRequestProperty("Accept-Encoding", "identity");
                    if (offset > 0) c.setRequestProperty("Range", "bytes=" + offset + "-");
                    code = c.getResponseCode();
                    if (code >= 300 && code < 400) {
                        String loc = c.getHeaderField("Location");
                        c.disconnect();
                        if (loc == null) break;
                        u = new URL(new URL(u), loc).toString();
                        continue;
                    }
                    break;
                }
                if (code == 416 && offset > 0) {   // stale partial: start over once
                    c.disconnect();
                    wipe(part, meta);
                    writeText(meta, metaNow);
                    offset = 0;
                    continue;
                }
                break;
            }

            if (code == 200 || code == 206) {
                if (code == 206) {
                    // make sure the server really continues from where we asked
                    String cr = c.getHeaderField("Content-Range");   // bytes START-END/TOTAL
                    long start = -1, tot = -1;
                    try {
                        String v = cr.substring(cr.indexOf(' ') + 1);
                        start = Long.parseLong(v.substring(0, v.indexOf('-')));
                        tot = Long.parseLong(v.substring(v.indexOf('/') + 1));
                    } catch (Exception e) {
                        start = -1;
                    }
                    if (start != offset) throw new Exception("bad_range");
                    total = tot > 0 ? tot : sizeHint;
                    resumedFrom = offset;
                } else {
                    // server ignored Range: restart from zero
                    offset = 0;
                    long len = c.getContentLengthLong();
                    total = len > 0 ? len : sizeHint;
                }
                downloaded = offset;
                InputStream in = c.getInputStream();
                fos = new FileOutputStream(part, offset > 0);
                byte[] buf = new byte[65536];
                long lastNotify = 0, lastSpeedT = System.currentTimeMillis(), lastSpeedB = downloaded;
                int r;
                while (!cancelRequested && (r = in.read(buf)) != -1) {
                    fos.write(buf, 0, r);
                    downloaded += r;
                    long now = System.currentTimeMillis();
                    if (now - lastSpeedT >= 1000) {
                        double inst = (downloaded - lastSpeedB) * 1000.0 / (now - lastSpeedT);
                        speed = speed <= 0 ? inst : speed * 0.65 + inst * 0.35;
                        lastSpeedB = downloaded;
                        lastSpeedT = now;
                    }
                    if (now - lastNotify >= 700) {
                        lastNotify = now;
                        notifyProgress();
                    }
                }
                fos.flush();
                fos.getFD().sync();
                fos.close();
                fos = null;
                in.close();
                if (!cancelRequested && total > 0 && downloaded == total) {
                    ok = finalizeFile(part, meta, out, sha);
                } else if (!cancelRequested) {
                    error = "network";   // stream ended early: keep .part for resume
                }
            } else if (code == 416 || code == 404 || code == 403) {
                error = "http";
            } else {
                error = "network";
            }
            }
        } catch (Exception e) {
            if ("bad_range".equals(e.getMessage())) wipe(part, meta);   // server answered something we can't trust
            if (error.isEmpty()) error = "network";   // keep .part for resume
        } finally {
            try {
                if (fos != null) fos.close();
            } catch (Exception e) {
                // ignore
            }
            if (c != null) c.disconnect();
        }
        if (cancelRequested) {
            wipe(part, meta);   // the player cancelled on purpose: nothing to resume
            error = "";
        }
        finish(ok);
    }

    private void finish(boolean ok) {
        if (wake != null && wake.isHeld()) wake.release();
        if (cancelRequested) {
            status = 4;
        } else {
            status = ok ? 2 : 3;
        }
        if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE); else stopForeground(true);
        NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        nm.cancel(NID_PROGRESS);
        if (status == 2) {
            nm.notify(NID_DONE, resultNotification("التحديث جاهز للتثبيت", "اضغط لفتح اللعبة وإكمال التثبيت", android.R.drawable.stat_sys_download_done));
        } else if (status == 3) {
            if ("corrupt".equals(error)) {
                nm.notify(NID_DONE, resultNotification("تعذر التحديث", "الملف وصل تالف وتم حذفه، افتح اللعبة وأعد التحميل", android.R.drawable.stat_notify_error));
            } else {
                nm.notify(NID_DONE, resultNotification("توقف تحميل التحديث", "المحمّل محفوظ، افتح اللعبة لإكمال التحميل", android.R.drawable.stat_notify_error));
            }
        }
        stopSelf();
    }

    private void notifyVerifying() {
        NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        nm.notify(NID_PROGRESS, progressNotification(100, total, total, true, "جاري التحقق من سلامة الملف..."));
    }

    private void notifyProgress() {
        long t = total;
        int pct = t > 0 ? (int) (downloaded * 100L / t) : 0;
        Notification n = progressNotification(pct, downloaded, t, t <= 0, null);
        NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        nm.notify(NID_PROGRESS, n);
    }

    private static String mb(long b) {
        return String.format(Locale.US, "%.1f", b / 1048576.0);
    }

    private Notification progressNotification(int pct, long got, long tot, boolean indeterminate, String override) {
        String text = override != null ? override : mb(got) + " / " + mb(tot) + " ميجا  •  " + mb((long) speed) + " ميجا/ث";
        if (override == null && resumedFrom > 0) text = "استكمال  •  " + text;
        NotificationCompat.Builder b = new NotificationCompat.Builder(this, CH_PROGRESS)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle(title)
                .setContentText(text)
                .setSubText(indeterminate ? "" : pct + "%")
                .setProgress(100, pct, indeterminate)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setColor(0xFF5B57C8)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setContentIntent(openAppIntent());
        Intent ci = new Intent(this, RivalStreetDownloadService.class).setAction(ACTION_CANCEL);
        PendingIntent cancel = PendingIntent.getService(this, 1, ci, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        b.addAction(0, "إلغاء", cancel);
        return b.build();
    }

    private Notification resultNotification(String head, String text, int icon) {
        return new NotificationCompat.Builder(this, CH_DONE)
                .setSmallIcon(icon)
                .setContentTitle(head)
                .setContentText(text)
                .setSubText(title)
                .setColor(0xFF5B57C8)
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setContentIntent(openAppIntent())
                .build();
    }

    private PendingIntent openAppIntent() {
        Intent i = getPackageManager().getLaunchIntentForPackage(getPackageName());
        if (i != null) i.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        return PendingIntent.getActivity(this, 0, i != null ? i : new Intent(), PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    private void createChannels() {
        if (Build.VERSION.SDK_INT < 26) return;
        NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        NotificationChannel p = new NotificationChannel(CH_PROGRESS, "تحميل التحديث", NotificationManager.IMPORTANCE_LOW);
        p.setShowBadge(false);
        nm.createNotificationChannel(p);
        NotificationChannel d = new NotificationChannel(CH_DONE, "نتيجة التحديث", NotificationManager.IMPORTANCE_DEFAULT);
        nm.createNotificationChannel(d);
    }
}
