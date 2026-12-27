package dev.nx809j.gemini;

import android.app.role.RoleManager;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.UserManager;
import android.provider.Settings;
import android.util.Log;

import java.util.Collections;
import java.util.concurrent.ForkJoinPool;
import java.util.concurrent.atomic.AtomicBoolean;

/** A bounded repair after the owner's first unlock. Never sets a role or changes a nonempty service. */
final class BindingRecovery {
    private static final String TAG = "RMGemini";
    private static final String KEY = "voice_interaction_service";
    private static final String GOOGLE = GeminiModule.GOOGLE;
    static final String EXPECTED = GOOGLE + "/" + GeminiModule.VOICE;
    private static final AtomicBoolean ARMED = new AtomicBoolean();

    private BindingRecovery() {}

    static void arm(Context app) {
        UserManager users = app.getSystemService(UserManager.class);
        if (users == null || !users.isSystemUser() || !ARMED.compareAndSet(false, true)) return;
        if (users.isUserUnlocked()) {
            schedule(app);
            return;
        }
        // Register once, then close the race if the unlock finished in between.
        BroadcastReceiver receiver = new BroadcastReceiver() {
            private boolean done;
            @Override public void onReceive(Context context, Intent intent) {
                if (done) return;
                try {
                    if (!users.isUserUnlocked()) return;
                    done = true;
                    app.unregisterReceiver(this);
                    schedule(app);
                } catch (RuntimeException error) {
                    warn(error);
                }
            }
        };
        IntentFilter filter = new IntentFilter(Intent.ACTION_USER_UNLOCKED);
        filter.addAction(Intent.ACTION_BOOT_COMPLETED);
        if (Build.VERSION.SDK_INT >= 33) {
            app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            app.registerReceiver(receiver, filter);
        }
        if (users.isUserUnlocked()) receiver.onReceive(app, null);
    }

    private static void schedule(Context app) {
        Handler handler = new Handler(Looper.getMainLooper());
        // Android may run initForUser again while the package services are coming online.
        // These checks finish after boot. No polling, permanent observer or background service.
        for (long delay : new long[] {1200, 8000, 30000}) {
            handler.postDelayed(() -> {
                try {
                    ForkJoinPool.commonPool().execute(() -> {
                        try {
                            if (repair(new Phone(app))) Log.i(TAG, "Google voice binding restored");
                        } catch (Exception | LinkageError error) {
                            warn(error);
                        }
                    });
                } catch (RuntimeException error) {
                    warn(error);
                }
            }, delay);
        }
    }

    private static void warn(Throwable error) {
        Log.w(TAG, "Voice binding check skipped: " + error.getClass().getSimpleName());
    }

    interface State {
        boolean ownerReady();
        String assistant();
        String service();
        boolean googleHasRole() throws Exception;
        boolean googleAvailable() throws Exception;
        boolean restore(String component);
    }

    private static boolean missing(State state) {
        String current = state.service();
        return current == null || current.isEmpty();
    }

    static synchronized boolean repair(State state) throws Exception {
        if (!state.ownerReady() || !missing(state) || !EXPECTED.equals(state.assistant())) return false;
        if (!state.googleHasRole() || !state.googleAvailable()) return false;
        // A user may have changed assistants during the two binder calls.
        if (!state.ownerReady() || !state.googleHasRole()
                || !EXPECTED.equals(state.assistant()) || !missing(state)) return false;
        return state.restore(EXPECTED) && EXPECTED.equals(state.service());
    }

    private static final class Phone implements State {
        private final Context context;
        private final ContentResolver resolver;
        Phone(Context context) {
            this.context = context;
            resolver = context.getContentResolver();
        }
        @Override public boolean ownerReady() {
            UserManager user = context.getSystemService(UserManager.class);
            return user != null && user.isSystemUser() && user.isUserUnlocked()
                    && Settings.Global.getInt(resolver, Settings.Global.DEVICE_PROVISIONED, 0) == 1
                    && Settings.Secure.getInt(resolver, "user_setup_complete", 0) == 1;
        }
        @Override public String assistant() { return Settings.Secure.getString(resolver, "assistant"); }
        @Override public String service() { return Settings.Secure.getString(resolver, KEY); }
        @Override public boolean googleHasRole() throws ReflectiveOperationException {
            RoleManager manager = context.getSystemService(RoleManager.class);
            if (manager == null) return false;
            // Public System API on this firmware. SystemUI holds MANAGE_ROLE_HOLDERS.
            Object holders = RoleManager.class.getMethod("getRoleHolders", String.class)
                    .invoke(manager, "android.app.role.ASSISTANT");
            return Collections.singletonList(GOOGLE).equals(holders);
        }
        @SuppressWarnings("deprecation")
        @Override public boolean googleAvailable() throws PackageManager.NameNotFoundException {
            ServiceInfo info = context.getPackageManager().getServiceInfo(
                    new ComponentName(GOOGLE, GeminiModule.VOICE), 0);
            return info.enabled && info.exported && info.applicationInfo != null
                    && info.applicationInfo.enabled && GOOGLE.equals(info.packageName)
                    && GeminiModule.VOICE.equals(info.name)
                    && "android.permission.BIND_VOICE_INTERACTION".equals(info.permission);
        }
        @Override public boolean restore(String component) {
            return Settings.Secure.putString(resolver, KEY, component);
        }
    }
}
