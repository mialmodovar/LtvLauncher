package com.leanbitlab.ltvL;

import android.accessibilityservice.AccessibilityService;
import android.app.ActivityOptions;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.util.Log;
import android.view.KeyEvent;
import android.view.accessibility.AccessibilityEvent;

import java.io.BufferedReader;
import java.io.InputStreamReader;

public class LauncherAccessibilityService extends AccessibilityService {
    private static final String TAG = "LtvHome";
    private static final String AMAZON_LAUNCHER = "com.amazon.tv.launcher";
    private static final String AMAZON_HOME_LOG = "cmp=" + AMAZON_LAUNCHER + "/.ui.HomeActivity";
    private static final long SETTINGS_SUPPRESS_MS = 2500;
    private static final long REDIRECT_DEDUPE_MS = 700;
    // A START of Amazon's home this long after the Amazon Home tile opened it is a Home press.
    private static final long AMAZON_HOME_REPRESS_MS = 1500;
    private static final long LOGCAT_BACKOFF_MIN_MS = 1000;
    private static final long LOGCAT_BACKOFF_MAX_MS = 30000;
    private static final long LOGCAT_STABLE_MS = 10000;
    // Ignores the last buffered line that `logcat -T 1` prints right after starting.
    private static final long LOGCAT_WARMUP_MS = 500;

    // Start-up app (see StartupApp). Log tag: LtvStartup.
    private static final String STARTUP_TAG = StartupApp.TAG;
    private static final long BOOT_WINDOW_MS = 3 * 60 * 1000;
    // Lets Fire OS settle (it may start Amazon's home around a wake or boot) before launching.
    private static final long STARTUP_DELAY_MS = 1500;
    private static final long BOOT_HOME_WAIT_MS = 8000;
    // After a start-up launch, Amazon's home showing up re-launches the start-up app, not the launcher.
    private static final long STARTUP_WINDOW_MS = 6000;

    // Set by AmazonHomeActivity (same process): while non-zero (uptime of the tile's launch),
    // Amazon's home is allowed to stay instead of being redirected to the launcher.
    private static volatile long amazonHomeAllowedAt = 0;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    // Written by the logcat thread, read on the main thread.
    private volatile long suppressUntil = 0;
    private volatile boolean stopped = true;
    private volatile Process logcatProcess;
    private Thread logcatThread;

    // Main thread only.
    private long lastRedirect = 0;
    private BroadcastReceiver screenReceiver;
    private String foregroundPackage;
    private boolean screenOffSeen = false;
    private boolean bootWaiting = false;
    private long startupWindowUntil = 0;
    private Runnable pendingStartupLaunch;
    private final Runnable bootHomeTimeout = () -> {
        if (bootWaiting) {
            bootWaiting = false;
            Log.i(STARTUP_TAG, "boot: no home or launcher window within " + BOOT_HOME_WAIT_MS + "ms, launching anyway");
            launchStartupApp("boot-timeout", false);
        }
    };

    @Override
    protected void onServiceConnected() {
        super.onServiceConnected();
        if (isFireTv()) {
            startLogWatcher();
        }
        registerScreenReceiver();
        checkBootLaunch();
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {
        if (event.getEventType() != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            return;
        }
        CharSequence packageName = event.getPackageName();
        CharSequence className = event.getClassName();
        trackForeground(packageName);
        endAmazonHomeAllowedForApp(packageName);
        if (packageName != null && getPackageName().contentEquals(packageName)) {
            onHomeSeen("launcher-window");
        }
        if (packageName != null && className != null
                && AMAZON_LAUNCHER.contentEquals(packageName)
                && className.toString().contains("HomeActivity")) {
            amazonHome("window", SystemClock.uptimeMillis());
        }
    }

    @Override
    public void onInterrupt() {
        // Not used
    }

    @Override
    public boolean onUnbind(Intent intent) {
        stopLogWatcher();
        unregisterScreenReceiver();
        return super.onUnbind(intent);
    }

    @Override
    public void onDestroy() {
        stopLogWatcher();
        unregisterScreenReceiver();
        super.onDestroy();
    }

    @Override
    protected boolean onKeyEvent(KeyEvent event) {
        if (event.getKeyCode() == KeyEvent.KEYCODE_HOME) {
            if (event.getAction() == KeyEvent.ACTION_DOWN) {
                Intent intent = new Intent(this, MainActivity.class);
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
                startActivity(intent);
            }
            return true; // Consume Home key event
        }
        return super.onKeyEvent(event);
    }

    private boolean isFireTv() {
        return getPackageManager().hasSystemFeature("amazon.hardware.fire_tv");
    }

    /**
     * Fire OS never delivers the Home key to accessibility services. The activity manager does log
     * the start of Amazon's home screen when Home is pressed, which is earlier than its window
     * showing up, so that log is watched to bring the launcher back to the front quickly.
     */
    private synchronized void startLogWatcher() {
        if (logcatThread != null) {
            return;
        }
        stopped = false;
        logcatThread = new Thread(this::runLogWatcher, "LtvHomeLogWatcher");
        logcatThread.setDaemon(true);
        logcatThread.start();
    }

    private synchronized void stopLogWatcher() {
        stopped = true;
        Process process = logcatProcess;
        if (process != null) {
            process.destroy();
        }
        if (logcatThread != null) {
            logcatThread.interrupt();
            logcatThread = null;
        }
    }

    private void runLogWatcher() {
        long backoff = LOGCAT_BACKOFF_MIN_MS;
        while (!stopped) {
            long startedAt = SystemClock.uptimeMillis();
            Process process = null;
            try {
                process = Runtime.getRuntime().exec(
                        new String[]{"logcat", "-v", "brief", "-T", "1", "ActivityTaskManager:I", "*:S"});
                logcatProcess = process;
                BufferedReader reader = new BufferedReader(new InputStreamReader(process.getInputStream()));
                String line;
                while (!stopped && (line = reader.readLine()) != null) {
                    long now = SystemClock.uptimeMillis();
                    if (now - startedAt >= LOGCAT_WARMUP_MS) {
                        handleLogLine(line, now);
                    }
                }
            } catch (Exception e) {
                if (!stopped) {
                    Log.w(TAG, "logcat watcher failed", e);
                }
            } finally {
                if (process != null) {
                    process.destroy();
                }
                logcatProcess = null;
            }
            if (stopped) {
                return;
            }
            if (SystemClock.uptimeMillis() - startedAt >= LOGCAT_STABLE_MS) {
                backoff = LOGCAT_BACKOFF_MIN_MS;
            }
            try {
                Thread.sleep(backoff);
            } catch (InterruptedException e) {
                return;
            }
            backoff = Math.min(backoff * 2, LOGCAT_BACKOFF_MAX_MS);
        }
    }

    private void handleLogLine(String line, long readAt) {
        if (!line.contains("START u0")) {
            return;
        }
        if (line.contains("START u0 {act=android.settings.") || line.contains("CTSDummySettings")) {
            // An app is opening Settings through Amazon's home screen: leave that bounce alone.
            suppressUntil = readAt + SETTINGS_SUPPRESS_MS;
        } else if (line.contains(AMAZON_HOME_LOG)) {
            mainHandler.post(() -> amazonHome("log", readAt));
        }
    }

    /** Called on the main thread when Amazon's home screen is starting or showing. */
    private void amazonHome(String source, long triggeredAt) {
        long now = SystemClock.uptimeMillis();
        onHomeSeen("amazon-home-" + source);
        if (now < suppressUntil) {
            return;
        }
        long allowedAt = amazonHomeAllowedAt;
        if (allowedAt != 0) {
            if ("log".equals(source) && triggeredAt - allowedAt >= AMAZON_HOME_REPRESS_MS) {
                // Home pressed while in Amazon's home: back to the launcher.
                amazonHomeAllowedAt = 0;
                Log.i(TAG, "Amazon home allowance ended (Home pressed in Amazon home), source=" + source);
            } else {
                return;
            }
        }
        // Each logged START is a separate Home press, so only window events (which can echo a
        // press already handled) are deduped. A deduped event is checked again once the dedupe
        // window is over, so a quick second press never leaves Amazon's home in front.
        if (!"log".equals(source) && lastRedirect != 0 && now - lastRedirect < REDIRECT_DEDUPE_MS) {
            scheduleRecheck(lastRedirect + REDIRECT_DEDUPE_MS - now);
            return;
        }

        if (now < startupWindowUntil) {
            // Amazon's home came up right after a start-up launch: put the start-up app back in front.
            String startupApp = StartupApp.packageName(this);
            Intent startupIntent = startupApp == null ? null : StartupApp.launchIntent(this, startupApp);
            if (startupIntent != null) {
                try {
                    startActivity(startupIntent);
                    lastRedirect = now;
                    Log.i(STARTUP_TAG, "relaunch " + startupApp + " instead of launcher redirect, source=" + source
                            + ", window left=" + (startupWindowUntil - now) + "ms");
                    return;
                } catch (Exception e) {
                    Log.w(STARTUP_TAG, "relaunch failed", e);
                }
            }
        }

        Intent intent = new Intent(this, MainActivity.class);
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK
                | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
                | Intent.FLAG_ACTIVITY_NO_ANIMATION);
        startActivity(intent, ActivityOptions.makeCustomAnimation(this, 0, 0).toBundle());
        lastRedirect = now;
        Log.i(TAG, "redirect to launcher, source=" + source + ", delay=" + (now - triggeredAt) + "ms");
        // Safety net: if Amazon's home still ends up in front (a press that raced this
        // redirect), send it back once things settle.
        scheduleRecheck(REDIRECT_DEDUPE_MS);
    }

    // A recheck may redirect once; a stale foregroundPackage can't make it loop.
    private boolean recheckRedirected = false;

    private final Runnable recheck = () -> {
        if (recheckRedirected) {
            recheckRedirected = false;
            return;
        }
        if (AMAZON_LAUNCHER.equals(foregroundPackage) && amazonHomeAllowedAt == 0) {
            recheckRedirected = true;
            Log.i(TAG, "Amazon home still in front after redirect, sending back");
            amazonHome("recheck", SystemClock.uptimeMillis());
        }
    };

    private void scheduleRecheck(long delayMs) {
        mainHandler.removeCallbacks(recheck);
        mainHandler.postDelayed(recheck, Math.max(0, delayMs) + 50);
    }

    // ---- Amazon Home tile ----

    /** Called by AmazonHomeActivity right before it opens Amazon's home screen. */
    static void allowAmazonHome() {
        amazonHomeAllowedAt = SystemClock.uptimeMillis();
        Log.i(TAG, "Amazon home allowed (Amazon Home tile)");
    }

    /** Called by AmazonHomeActivity when there turned out to be no Amazon home to open. */
    static void cancelAmazonHomeAllowed() {
        amazonHomeAllowedAt = 0;
    }

    /** The user opened some other app from Amazon's home: redirects work normally again. */
    private void endAmazonHomeAllowedForApp(CharSequence packageName) {
        if (amazonHomeAllowedAt == 0 || packageName == null) {
            return;
        }
        String name = packageName.toString();
        if (AMAZON_LAUNCHER.equals(name) || getPackageName().equals(name)
                || "com.android.systemui".equals(name) || "android".equals(name)) {
            return;
        }
        amazonHomeAllowedAt = 0;
        Log.i(TAG, "Amazon home allowance ended (foreground app " + name + ")");
    }

    // ---- Start-up app ----

    private void trackForeground(CharSequence packageName) {
        if (packageName == null) {
            return;
        }
        String name = packageName.toString();
        // Overlays (volume, notifications) are not apps coming to the front.
        if (!"com.android.systemui".equals(name) && !"android".equals(name)) {
            foregroundPackage = name;
        }
    }

    private void registerScreenReceiver() {
        if (screenReceiver != null) {
            return;
        }
        screenReceiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                onScreenBroadcast(intent.getAction());
            }
        };
        IntentFilter filter = new IntentFilter();
        filter.addAction(Intent.ACTION_SCREEN_ON);
        filter.addAction(Intent.ACTION_SCREEN_OFF);
        filter.addAction(Intent.ACTION_DREAMING_STARTED);
        filter.addAction(Intent.ACTION_DREAMING_STOPPED);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(screenReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(screenReceiver, filter);
        }
    }

    private void unregisterScreenReceiver() {
        if (screenReceiver != null) {
            try {
                unregisterReceiver(screenReceiver);
            } catch (IllegalArgumentException ignored) {
                // Already unregistered.
            }
            screenReceiver = null;
        }
        mainHandler.removeCallbacks(bootHomeTimeout);
        cancelPendingStartupLaunch();
    }

    /** Main thread. */
    private void onScreenBroadcast(String action) {
        if (Intent.ACTION_SCREEN_OFF.equals(action)) {
            screenOffSeen = true;
            if (pendingStartupLaunch != null) {
                Log.i(STARTUP_TAG, "screen off, cancelling pending start-up launch");
            }
            cancelPendingStartupLaunch();
        } else if (Intent.ACTION_SCREEN_ON.equals(action)) {
            boolean wasAsleep = screenOffSeen;
            screenOffSeen = false;
            if (wasAsleep && StartupApp.onWake(this)) {
                scheduleStartupLaunch("wake");
            } else {
                Log.i(STARTUP_TAG, "screen on, no launch (asleep=" + wasAsleep + ", onWake=" + StartupApp.onWake(this) + ")");
            }
        } else if (Intent.ACTION_DREAMING_STARTED.equals(action)) {
            Log.i(STARTUP_TAG, "screensaver started");
        } else if (Intent.ACTION_DREAMING_STOPPED.equals(action)) {
            if (screenOffSeen) {
                Log.i(STARTUP_TAG, "screensaver stopped while screen is off (sleep), no launch");
            } else if (StartupApp.onScreensaverEnd(this)) {
                // A SCREEN_OFF within the delay cancels this: the dream ended because the TV went to sleep.
                scheduleStartupLaunch("screensaver-end");
            } else {
                Log.i(STARTUP_TAG, "screensaver stopped, option off, no launch");
            }
        }
    }

    /** Fire OS has just started: open the start-up app once the home screen has come up. */
    private void checkBootLaunch() {
        if (SystemClock.elapsedRealtime() > BOOT_WINDOW_MS) {
            return;
        }
        String startupApp = StartupApp.packageName(this);
        if (startupApp == null) {
            return;
        }
        if (!StartupApp.claimBootLaunch(this)) {
            Log.i(STARTUP_TAG, "boot: start-up launch already handled this boot");
            return;
        }
        bootWaiting = true;
        Log.i(STARTUP_TAG, "boot: service connected " + (SystemClock.elapsedRealtime() / 1000) + "s after boot, waiting up to "
                + BOOT_HOME_WAIT_MS + "ms for home before launching " + startupApp);
        mainHandler.postDelayed(bootHomeTimeout, BOOT_HOME_WAIT_MS);
    }

    /** Amazon's home or the launcher showed up (or is starting). */
    private void onHomeSeen(String source) {
        if (!bootWaiting) {
            return;
        }
        bootWaiting = false;
        mainHandler.removeCallbacks(bootHomeTimeout);
        Log.i(STARTUP_TAG, "boot: home seen (" + source + ")");
        scheduleStartupLaunch("boot");
    }

    private void cancelPendingStartupLaunch() {
        if (pendingStartupLaunch != null) {
            mainHandler.removeCallbacks(pendingStartupLaunch);
            pendingStartupLaunch = null;
        }
    }

    private void scheduleStartupLaunch(String reason) {
        cancelPendingStartupLaunch();
        Log.i(STARTUP_TAG, "trigger=" + reason + ", launching in " + STARTUP_DELAY_MS + "ms");
        pendingStartupLaunch = () -> {
            pendingStartupLaunch = null;
            launchStartupApp(reason, false);
        };
        mainHandler.postDelayed(pendingStartupLaunch, STARTUP_DELAY_MS);
    }

    private void launchStartupApp(String reason, boolean ignoreForeground) {
        String startupApp = StartupApp.packageName(this);
        if (startupApp == null) {
            Log.i(STARTUP_TAG, "trigger=" + reason + ": no start-up app set, skipping");
            return;
        }
        PowerManager power = (PowerManager) getSystemService(Context.POWER_SERVICE);
        if (power != null && !power.isInteractive()) {
            Log.i(STARTUP_TAG, "trigger=" + reason + ": screen is off, skipping");
            return;
        }
        if (!ignoreForeground && startupApp.equals(foregroundPackage)) {
            Log.i(STARTUP_TAG, "trigger=" + reason + ": " + startupApp + " is already in front, skipping");
            return;
        }
        Intent intent = StartupApp.launchIntent(this, startupApp);
        if (intent == null) {
            Log.i(STARTUP_TAG, "trigger=" + reason + ": " + startupApp + " is not installed, skipping");
            return;
        }
        try {
            startActivity(intent);
            startupWindowUntil = SystemClock.uptimeMillis() + STARTUP_WINDOW_MS;
            Log.i(STARTUP_TAG, "trigger=" + reason + ": launched " + startupApp + ", home redirect yields for "
                    + STARTUP_WINDOW_MS + "ms");
        } catch (Exception e) {
            Log.w(STARTUP_TAG, "trigger=" + reason + ": launching " + startupApp + " failed", e);
        }
    }
}
