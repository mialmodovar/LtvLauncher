package com.leanbitlab.ltvL;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

/**
 * Starts the launcher after boot when the "Start on boot" setting is on. Meant for devices whose
 * stock launcher always wins HOME resolution (Google TV, Fire TV). Android 10+ only allows this
 * background activity start while the app holds an exemption, e.g. the Home Button Fix
 * accessibility service is enabled or the overlay permission is granted; otherwise it is dropped.
 *
 * When a start-up app is set it wins over "Start on boot". The accessibility service launches it
 * (it is exempt and can wait for the home screen to settle), so this receiver only does a
 * best-effort launch when that service is not enabled.
 */
public class BootReceiver extends BroadcastReceiver {
    private static final long STARTUP_DELAY_MS = 3000;

    @Override
    public void onReceive(Context context, Intent intent) {
        if (!Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())) return;
        StartupApp.restoreAccessibilityService(context);
        String startupApp = StartupApp.packageName(context);
        if (startupApp != null) {
            handleStartupApp(context.getApplicationContext(), startupApp);
            return;
        }
        // shared_preferences stores Flutter keys in this file with a "flutter." prefix.
        boolean enabled = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getBoolean("flutter.start_on_boot", false);
        if (!enabled) return;
        context.startActivity(new Intent(context, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    }

    private void handleStartupApp(Context context, String packageName) {
        if (StartupApp.isAccessibilityServiceEnabled(context)) {
            Log.i(StartupApp.TAG, "boot receiver: start-up app " + packageName
                    + " is launched by the accessibility service");
            return;
        }
        final PendingResult pending = goAsync();
        new Handler(Looper.getMainLooper()).postDelayed(() -> {
            try {
                if (!StartupApp.claimBootLaunch(context)) {
                    Log.i(StartupApp.TAG, "boot receiver: already launched this boot");
                    return;
                }
                Intent launch = StartupApp.launchIntent(context, packageName);
                if (launch == null) {
                    Log.i(StartupApp.TAG, "boot receiver: " + packageName + " is not installed, skipping");
                    return;
                }
                context.startActivity(launch);
                Log.i(StartupApp.TAG, "boot receiver: launched " + packageName
                        + " after " + STARTUP_DELAY_MS + "ms (best effort)");
            } catch (Exception e) {
                Log.w(StartupApp.TAG, "boot receiver: launch failed", e);
            } finally {
                pending.finish();
            }
        }, STARTUP_DELAY_MS);
    }
}
