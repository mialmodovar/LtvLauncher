package com.leanbitlab.ltvL;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.os.Bundle;
import android.util.Log;

/**
 * "Amazon Home" tile: opens Fire TV's own home screen on purpose. The Home button fix would send
 * that straight back to this launcher, so the accessibility service is told to let it stay.
 */
public class AmazonHomeActivity extends Activity {
    private static final String TAG = "LtvHome";
    private static final String AMAZON_LAUNCHER = "com.amazon.tv.launcher";
    private static final String AMAZON_HOME_ACTIVITY = AMAZON_LAUNCHER + ".ui.HomeActivity_vNext";

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        LauncherAccessibilityService.allowAmazonHome();

        Intent intent = new Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_HOME)
                .setClassName(AMAZON_LAUNCHER, AMAZON_HOME_ACTIVITY)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            startActivity(intent);
        } catch (ActivityNotFoundException | SecurityException e) {
            Log.i(TAG, "Amazon home activity not available, trying its package", e);
            Intent fallback = new Intent(Intent.ACTION_MAIN)
                    .addCategory(Intent.CATEGORY_HOME)
                    .setPackage(AMAZON_LAUNCHER)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            try {
                startActivity(fallback);
            } catch (ActivityNotFoundException | SecurityException e2) {
                // Not a Fire TV: nothing to open, and nothing to keep the redirect off for.
                Log.i(TAG, "Amazon home not found, nothing to open");
                LauncherAccessibilityService.cancelAmazonHomeAllowed();
            }
        }
        finish();
    }
}
