package com.rivalstreet.updater;

import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.app.NotificationManager;
import android.content.pm.PackageInfo;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.os.PowerManager;
import android.provider.Settings;

import androidx.core.content.ContextCompat;
import androidx.core.content.FileProvider;

import org.godotengine.godot.Dictionary;
import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

import java.io.File;

/**
 * RivalStreet in-game updater (Godot Android plugin v2, no AAR needed).
 * The download runs in RivalStreetDownloadService (foreground service with a progress notification), so it keeps
 * going while the game is in the background. No system DownloadManager.
 * This plugin: reports ABIs / versionCode, gives the APK path, starts / polls / cancels the download,
 * checks the install permission and opens the Android package installer (through a FileProvider).
 */
public class RivalStreetUpdater extends GodotPlugin {
    private static final String APK_MIME = "application/vnd.android.package-archive";

    public RivalStreetUpdater(Godot godot) {
        super(godot);
    }

    @Override
    public String getPluginName() {
        return "RivalStreetUpdater";
    }

    private Context ctx() {
        return getActivity() != null ? getActivity().getApplicationContext() : null;
    }

    /** "arm64-v8a,armeabi-v7a" - device ABIs, best first. */
    @UsedByGodot
    public String get_abis() {
        String[] abis = Build.SUPPORTED_ABIS;
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < abis.length; i++) {
            if (i > 0) sb.append(",");
            sb.append(abis[i]);
        }
        return sb.toString();
    }

    /** Installed versionCode (the number set in export "version/code"). */
    @UsedByGodot
    public int get_version_code() {
        try {
            Context c = ctx();
            PackageInfo pi = c.getPackageManager().getPackageInfo(c.getPackageName(), 0);
            return Build.VERSION.SDK_INT >= 28 ? (int) pi.getLongVersionCode() : pi.versionCode;
        } catch (Exception e) {
            return 0;
        }
    }

    /** Absolute path where the game saves the APK (app-specific external dir, no storage permission needed). */
    @UsedByGodot
    public String get_file_path(String fileName) {
        Context c = ctx();
        if (c == null) return "";
        File dir = c.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS);
        if (dir == null) return "";
        if (!dir.exists()) dir.mkdirs();
        return new File(dir, fileName).getAbsolutePath();
    }

    /** Starts the foreground download service. Returns "" on success or an error code. */
    @UsedByGodot
    public String start_download(String url, String title, String fileName, int size, String sha) {
        try {
            Context c = ctx();
            String path = get_file_path(fileName);
            if (c == null || path.isEmpty()) return "no_ctx";
            if (RivalStreetDownloadService.status == 1) return "";
            // set synchronously so the first poll never sees "idle" before the service starts
            RivalStreetDownloadService.status = 1;
            RivalStreetDownloadService.downloaded = 0;
            RivalStreetDownloadService.total = size;
            RivalStreetDownloadService.speed = 0;
            RivalStreetDownloadService.cancelRequested = false;
            RivalStreetDownloadService.verifying = false;
            RivalStreetDownloadService.error = "";
            Intent i = new Intent(c, RivalStreetDownloadService.class).setAction(RivalStreetDownloadService.ACTION_START);
            i.putExtra("url", url);
            i.putExtra("path", path);
            i.putExtra("title", title);
            i.putExtra("size", (long) size);
            i.putExtra("sha", sha);
            ContextCompat.startForegroundService(c, i);
            return "";
        } catch (Exception e) {
            RivalStreetDownloadService.status = 0;
            return "err_" + e.getClass().getSimpleName();
        }
    }

    /** status: 0 idle, 1 running, 2 done, 3 failed, 4 cancelled. downloaded / total in bytes, speed in bytes/s. */
    @UsedByGodot
    public Dictionary query_download() {
        Dictionary d = new Dictionary();
        d.put("status", RivalStreetDownloadService.status);
        d.put("downloaded", (double) RivalStreetDownloadService.downloaded);
        d.put("total", (double) RivalStreetDownloadService.total);
        d.put("speed", RivalStreetDownloadService.speed);
        d.put("verifying", RivalStreetDownloadService.verifying);
        d.put("resumed", (double) RivalStreetDownloadService.resumedFrom);
        d.put("error", RivalStreetDownloadService.error);
        return d;
    }

    /** Cancels a running download (the service removes the partial file and its notification). */
    @UsedByGodot
    public void cancel_download() {
        RivalStreetDownloadService.cancelRequested = true;
        if (RivalStreetDownloadService.status != 1) RivalStreetDownloadService.status = 0;
    }

    /** Size in bytes of a saved partial download (0 if none). The service decides if it can really resume from it. */
    @UsedByGodot
    public int get_partial_size(String fileName) {
        try {
            File part = new File(get_file_path(fileName) + ".part");
            return part.exists() ? (int) part.length() : 0;
        } catch (Exception e) {
            return 0;
        }
    }

    /** Deletes the APK, the partial file and its meta (used for cancel / corrupt files). */
    @UsedByGodot
    public void delete_partial(String fileName) {
        try {
            String p = get_file_path(fileName);
            if (p.isEmpty() || RivalStreetDownloadService.status == 1) return;
            new File(p).delete();
            new File(p + ".part").delete();
            new File(p + ".meta").delete();
        } catch (Exception e) {
            // ignore
        }
    }

    /** Removes the "update ready / failed" notification. */
    @UsedByGodot
    public void dismiss_notification() {
        try {
            NotificationManager nm = (NotificationManager) ctx().getSystemService(Context.NOTIFICATION_SERVICE);
            nm.cancel(RivalStreetDownloadService.NID_DONE);
        } catch (Exception e) {
            // ignore
        }
    }

    /** Android 8+: "install unknown apps" permission for this app. */
    @UsedByGodot
    public boolean can_install() {
        if (Build.VERSION.SDK_INT < 26) return true;
        try {
            return ctx().getPackageManager().canRequestPackageInstalls();
        } catch (Exception e) {
            return false;
        }
    }

    /** Opens the system page where the player allows installs from this app. */
    @UsedByGodot
    public void open_install_settings() {
        try {
            Context c = ctx();
            Intent i = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + c.getPackageName()));
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            getActivity().startActivity(i);
        } catch (Exception e) {
            // ignore
        }
    }

    private float thermalHeadroom = -1f;
    private long thermalHeadroomAt = 0L;

    /**
     * Thermal status of the phone (PowerManager.getCurrentThermalStatus, API 29+):
     * 0 none, 1 light, 2 moderate, 3 severe, 4 critical, 5 emergency, 6 shutdown. -1 = not available.
     */
    @UsedByGodot
    public int get_thermal_status() {
        try {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return -1;
            Context c = ctx();
            if (c == null) return -1;
            PowerManager pm = (PowerManager) c.getSystemService(Context.POWER_SERVICE);
            return pm == null ? -1 : pm.getCurrentThermalStatus();
        } catch (Throwable t) {
            return -1;
        }
    }

    /**
     * Thermal headroom 10 s ahead (PowerManager.getThermalHeadroom, API 30+): 1.0 = the throttling threshold, below 1.0 = room left.
     * -1 = not available. The real call is made at most once every 10 s (the last value is returned in between).
     */
    @UsedByGodot
    public synchronized float get_thermal_headroom() {
        try {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return -1f;
            long now = android.os.SystemClock.elapsedRealtime();
            if (thermalHeadroomAt != 0L && now - thermalHeadroomAt < 10000L) return thermalHeadroom;
            Context c = ctx();
            if (c == null) return -1f;
            PowerManager pm = (PowerManager) c.getSystemService(Context.POWER_SERVICE);
            if (pm == null) return -1f;
            float h = pm.getThermalHeadroom(10);
            thermalHeadroomAt = now;
            thermalHeadroom = Float.isNaN(h) ? -1f : h;
            return thermalHeadroom;
        } catch (Throwable t) {
            return -1f;
        }
    }

    /** Opens the Android installer for the downloaded APK. Returns "" on success or an error code. */
    @UsedByGodot
    public String install_file(String fileName) {
        try {
            Context c = ctx();
            File f = new File(get_file_path(fileName));
            if (!f.exists()) return "no_file";
            Uri uri = FileProvider.getUriForFile(c, c.getPackageName() + ".rivalstreetfileprovider", f);
            Intent i = new Intent(Intent.ACTION_VIEW);
            i.setDataAndType(uri, APK_MIME);
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_GRANT_READ_URI_PERMISSION);
            try {
                getActivity().startActivity(i);
            } catch (ActivityNotFoundException nf) {
                Intent j = new Intent(Intent.ACTION_INSTALL_PACKAGE);
                j.setData(uri);
                j.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_GRANT_READ_URI_PERMISSION);
                getActivity().startActivity(j);
            }
            return "";
        } catch (Exception e) {
            return "err_" + e.getClass().getSimpleName();
        }
    }
}
