package com.leanbitlab.ltvL;

import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.provider.Settings;
import android.text.TextUtils;
import android.util.Log;

/**
 * Shared helpers for the "Start-up app" setting: reads the Flutter preferences, builds the launch
 * intent and makes sure the boot launch happens only once per boot.
 */
final class StartupApp {
    static final String TAG = "LtvStartup";

    private static final String FLUTTER_PREFS = "FlutterSharedPreferences";
    // Flutter keys carry a "flutter." prefix in the native file.
    private static final String KEY_APP = "flutter.startup_app";
    private static final String KEY_ON_WAKE = "flutter.startup_app_on_wake";
    private static final String KEY_ON_SCREENSAVER_END = "flutter.startup_app_on_screensaver_end";

    private static final String BOOT_PREFS = "ltv_startup_state";
    private static final String KEY_LAST_BOOT_COUNT = "last_boot_count";

    private static boolean bootLaunchClaimed = false;

    private StartupApp() {}

    private static SharedPreferences flutterPrefs(Context context) {
        return context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE);
    }

    /** Package name of the chosen start-up app, or null when none is set. */
    static String packageName(Context context) {
        String pkg = flutterPrefs(context).getString(KEY_APP, "");
        return TextUtils.isEmpty(pkg) ? null : pkg;
    }

    static boolean onWake(Context context) {
        return flutterPrefs(context).getBoolean(KEY_ON_WAKE, true);
    }

    static boolean onScreensaverEnd(Context context) {
        return flutterPrefs(context).getBoolean(KEY_ON_SCREENSAVER_END, false);
    }

    /** Same lookup as MainActivity.launchApp, with the flags needed outside an activity. Null if not installed. */
    static Intent launchIntent(Context context, String packageName) {
        PackageManager pm = context.getPackageManager();
        Intent intent = pm.getLeanbackLaunchIntentForPackage(packageName);
        if (intent == null) {
            intent = pm.getLaunchIntentForPackage(packageName);
        }
        if (intent == null) {
            return null;
        }
        return intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED);
    }

    /**
     * Returns true exactly once per boot, for whoever asks first (the accessibility service or the
     * boot receiver). The boot count identifies the boot across process restarts; the static flag
     * covers devices that do not expose it.
     */
    static synchronized boolean claimBootLaunch(Context context) {
        if (bootLaunchClaimed) {
            return false;
        }
        int bootCount = Settings.Global.getInt(context.getContentResolver(), "boot_count", -1);
        SharedPreferences state = context.getSharedPreferences(BOOT_PREFS, Context.MODE_PRIVATE);
        if (bootCount != -1) {
            if (state.getInt(KEY_LAST_BOOT_COUNT, -1) == bootCount) {
                bootLaunchClaimed = true;
                return false;
            }
            state.edit().putInt(KEY_LAST_BOOT_COUNT, bootCount).apply();
        }
        bootLaunchClaimed = true;
        return true;
    }

    /** True when our accessibility service is switched on in system settings. */
    static boolean isAccessibilityServiceEnabled(Context context) {
        String enabled = Settings.Secure.getString(
                context.getContentResolver(), Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
        if (enabled == null) {
            return false;
        }
        String shortName = context.getPackageName() + "/." + LauncherAccessibilityService.class.getSimpleName();
        String fullName = context.getPackageName() + "/" + LauncherAccessibilityService.class.getName();
        for (String entry : enabled.split(":")) {
            if (entry.equalsIgnoreCase(shortName) || entry.equalsIgnoreCase(fullName)) {
                return true;
            }
        }
        return false;
    }

    /**
     * Android turns an accessibility service off when its app is force-stopped. With
     * WRITE_SECURE_SETTINGS granted over ADB, the launcher switches the Home button fix back on
     * itself (at boot and whenever the launcher opens), but only if the user had it on before.
     */
    static void restoreAccessibilityService(Context context) {
        if (context.checkSelfPermission(android.Manifest.permission.WRITE_SECURE_SETTINGS)
                != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            return;
        }
        android.content.SharedPreferences prefs =
                context.getSharedPreferences("ltv_service_guard", Context.MODE_PRIVATE);
        if (isAccessibilityServiceEnabled(context)) {
            prefs.edit().putBoolean("wanted", true).apply();
            return;
        }
        if (!prefs.getBoolean("wanted", false)) {
            return;
        }
        try {
            android.content.ContentResolver cr = context.getContentResolver();
            String name = context.getPackageName() + "/" + LauncherAccessibilityService.class.getName();
            String enabled = Settings.Secure.getString(cr, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
            String value = (enabled == null || enabled.isEmpty() || "null".equals(enabled)) ? name : enabled + ":" + name;
            Settings.Secure.putString(cr, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES, value);
            Settings.Secure.putString(cr, Settings.Secure.ACCESSIBILITY_ENABLED, "1");
            Log.i(TAG, "Home button fix was off (force stop?): switched back on");
        } catch (Exception e) {
            Log.w(TAG, "could not switch the Home button fix back on", e);
        }
    }
}
