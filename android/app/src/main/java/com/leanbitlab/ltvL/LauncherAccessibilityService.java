package com.leanbitlab.ltvL;

import android.accessibilityservice.AccessibilityService;
import android.app.ActivityOptions;
import android.content.Intent;
import android.os.Handler;
import android.os.Looper;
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
    private static final long DOUBLE_PRESS_MS = 1000;
    private static final long ESCAPE_MS = 1500;
    private static final long LOGCAT_BACKOFF_MIN_MS = 1000;
    private static final long LOGCAT_BACKOFF_MAX_MS = 30000;
    private static final long LOGCAT_STABLE_MS = 10000;
    // Ignores the last buffered line that `logcat -T 1` prints right after starting.
    private static final long LOGCAT_WARMUP_MS = 500;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    // Written by the logcat thread, read on the main thread.
    private volatile long suppressUntil = 0;
    private volatile boolean stopped = true;
    private volatile Process logcatProcess;
    private Thread logcatThread;

    // Main thread only.
    private long lastRedirect = 0;
    private long lastLogTrigger = 0;
    private long escapeUntil = 0;

    @Override
    protected void onServiceConnected() {
        super.onServiceConnected();
        if (isFireTv()) {
            startLogWatcher();
        }
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {
        if (event.getEventType() != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            return;
        }
        CharSequence packageName = event.getPackageName();
        CharSequence className = event.getClassName();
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
        return super.onUnbind(intent);
    }

    @Override
    public void onDestroy() {
        stopLogWatcher();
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
        if (now < suppressUntil) {
            return;
        }
        if ("log".equals(source)) {
            long previous = lastLogTrigger;
            lastLogTrigger = triggeredAt;
            if (previous != 0 && triggeredAt - previous < DOUBLE_PRESS_MS) {
                // Quick double press of Home: let Amazon's home stay.
                escapeUntil = now + ESCAPE_MS;
                Log.i(TAG, "escape (double press), source=" + source);
                return;
            }
        }
        if (now < escapeUntil) {
            return;
        }
        if (lastRedirect != 0 && now - lastRedirect < REDIRECT_DEDUPE_MS) {
            return;
        }

        Intent intent = new Intent(this, MainActivity.class);
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK
                | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
                | Intent.FLAG_ACTIVITY_NO_ANIMATION);
        startActivity(intent, ActivityOptions.makeCustomAnimation(this, 0, 0).toBundle());
        lastRedirect = now;
        Log.i(TAG, "redirect to launcher, source=" + source + ", delay=" + (now - triggeredAt) + "ms");
    }
}
