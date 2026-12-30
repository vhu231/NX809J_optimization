package dev.nx809j.gemini;

import android.app.KeyguardManager;
import android.content.ComponentName;
import android.content.Context;
import android.os.Bundle;
import android.os.UserManager;
import android.util.Log;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.concurrent.atomic.AtomicBoolean;

import io.github.libxposed.api.XposedInterface.Chain;
import io.github.libxposed.api.XposedInterface.ExceptionMode;
import io.github.libxposed.api.XposedInterface.HookHandle;
import io.github.libxposed.api.XposedModule;

/** Let SystemUI's own AssistManager dispatch to the current Google voice session. */
public final class GeminiModule extends XposedModule {
    private static final String TAG = "RMGemini";
    private static final String SYSTEM_UI = "com.android.systemui";
    private static final String UI_APP_16 = "com.android.systemui.SystemUIApplication";
    private static final String UI_APP_17 =
            "com.android.systemui.application.impl.SystemUIApplicationImpl";
    private static final String MAGIC = "com.zte.aiassistant";
    private static final String ADAPTER = "com.zte.adapt.mifavor.navbar.AssistManagerAdapt";
    private static final String MANAGER = "com.android.systemui.assist.AssistManager";
    static final String GOOGLE = "com.google.android.googlequicksearchbox";
    static final String VOICE = "com.google.android.voiceinteraction.GsaVoiceInteractionService";
    // PhoneWindowManager.powerLongPress() on NX809J sends this invocation type.
    private static final int POWER_BUTTON_LONG_PRESS = 6;
    private final AtomicBoolean started = new AtomicBoolean();
    private final AtomicBoolean reportedError = new AtomicBoolean();
    private volatile String process;
    private volatile Host host;

    @Override
    public void onModuleLoaded(ModuleLoadedParam param) {
        process = param.isSystemServer() ? null : param.getProcessName();
    }

    @Override
    public void onPackageReady(PackageReadyParam param) {
        String current = process;
        if ((!SYSTEM_UI.equals(current) && !MAGIC.equals(current))
                || !current.equals(param.getPackageName())
                || !started.compareAndSet(false, true)) return;
        if (MAGIC.equals(current)) {
            DragFeedBlocker.install(this, param.getClassLoader(), param.getApplicationInfo().targetSdkVersion);
            return;
        }
        HookHandle component = null;
        HookHandle dispatch = null;
        try {
            Host resolved = new Host(param.getClassLoader());
            component = hook(resolved.component).setId("google-component")
                    .setExceptionMode(ExceptionMode.PROTECTIVE).intercept(this::assistComponent);
            dispatch = hook(resolved.dispatch).setId("google-voice-session")
                    .setExceptionMode(ExceptionMode.PROTECTIVE).intercept(this::startAssist);
            // The component adapter is tiny and can be inlined by the OEM's dexpreopt.
            boolean uninlined = deoptimize(resolved.lookup);
            uninlined &= deoptimize(resolved.selected);
            uninlined &= deoptimize(resolved.start);
            // On OS 12 the Bundle-only method delegates to a new overload. It is the
            // overload that calls the OEM adapter and can inline its implementation.
            if (UI_APP_17.equals(param.getApplicationInfo().className)) {
                try {
                    Method caller = resolved.start.getDeclaringClass()
                            .getDeclaredMethod("startAssist", Context.class, Bundle.class);
                    uninlined &= caller.getReturnType() == void.class && deoptimize(caller);
                } catch (ReflectiveOperationException | RuntimeException | LinkageError e) {
                    uninlined = false;
                }
            }
            if (!uninlined) {
                Log.w(TAG, "Caller deoptimization incomplete. Verify dispatch on this build.");
            }
            // Neither callback changes host behaviour until installation is complete.
            host = resolved;
            Log.i(TAG, "Hooks registered v1.3 API 102 / SystemUI assist");
        } catch (Throwable error) {
            host = null;
            uninstall(dispatch);
            uninstall(component);
            reportOnce("Unsupported SystemUI or framework", error);
            return;
        }
        // Optional recovery must not take down the two proven assist hooks.
        try {
            String name = param.getApplicationInfo().className;
            if (!UI_APP_16.equals(name) && !UI_APP_17.equals(name)) {
                Log.w(TAG, "Unrecognised SystemUI application. Boot recovery skipped.");
                return;
            }
            Class<?> app = Class.forName(name, false, param.getClassLoader());
            Method create = app.getDeclaredMethod("onCreate");
            if (!Context.class.isAssignableFrom(app) || create.getReturnType() != void.class
                    || java.lang.reflect.Modifier.isStatic(create.getModifiers())) return;
            hook(create).setId("recover-google-after-unlock")
                    .setExceptionMode(ExceptionMode.PROTECTIVE).intercept(chain -> {
                        Object result = chain.proceed();
                        try {
                            BindingRecovery.arm((Context) chain.getThisObject());
                        } catch (RuntimeException | LinkageError error) {
                            reportOnce("Could not schedule Google binding check", error);
                        }
                        return result;
                    });
            Log.i(TAG, "Boot recovery registered for " + app.getSimpleName());
        } catch (Throwable error) {
            reportOnce("No boot recovery on this build", error);
        }
    }

    private static void uninstall(HookHandle handle) {
        if (handle == null) return;
        try {
            handle.unhook();
        } catch (Throwable error) {
            // If the framework refuses removal the null host still makes this a pass-through.
            Log.w(TAG, "Inactive hook retained: " + error.getClass().getSimpleName());
        }
    }

    private void reportOnce(String stage, Throwable error) {
        if (reportedError.compareAndSet(false, true)) {
            Log.w(TAG, stage + ", stock path retained: " + error.getClass().getSimpleName());
        }
    }

    private static boolean googleVoice(Object value) {
        if (!(value instanceof ComponentName)) return false;
        ComponentName name = (ComponentName) value;
        return GOOGLE.equals(name.getPackageName()) && VOICE.equals(name.getClassName());
    }

    private Object assistComponent(Chain chain) throws Throwable {
        // This parameter comes from AssistUtils.getAssistComponentForUser(userId).
        // Pass through the actual selection. Never manufacture a ComponentName.
        Object real = chain.getArg(0);
        Host current = host;
        if (current != null && googleVoice(real)) {
            try {
                if (current.domestic(chain.getThisObject())) return real;
            } catch (ReflectiveOperationException | RuntimeException error) {
                reportOnce("Component check failed", error);
            }
        }
        return chain.proceed();
    }

    private Object startAssist(Chain chain) throws Throwable {
        Host current = host;
        if (current != null) {
            try {
                Bundle args = (Bundle) chain.getArg(0);
                Context context = (Context) chain.getArg(1);
                if (current.canDelegate(chain.getThisObject(), args, context)) {
                    // false tells the caller to continue to its own lock-task/override checks
                    // and startVoiceInteractor(). Do not launch an ASSIST or MAIN activity.
                    Log.i(TAG, "Delegating to native Google voice session");
                    return Boolean.FALSE;
                }
            } catch (ReflectiveOperationException | RuntimeException error) {
                reportOnce("Voice session check failed", error);
            }
        }
        // Never catch and retry an exception thrown by the original SystemUI method.
        return chain.proceed();
    }

    private static final class Host {
        final Method component, dispatch, lookup, selected, start;
        final Method owner, enabled, abroad, provisioned, active;
        final Field navigation;

        Host(ClassLoader loader) throws ReflectiveOperationException {
            Class<?> adapter = Class.forName(ADAPTER, false, loader);
            Class<?> manager = Class.forName(MANAGER, false, loader);
            component = adapter.getDeclaredMethod("getAssistInfoForUser", ComponentName.class);
            dispatch = adapter.getDeclaredMethod("handleStartAssist", Bundle.class, Context.class);
            lookup = manager.getDeclaredMethod("getAssistInfoForUser", int.class);
            selected = manager.getDeclaredMethod("getAssistInfo");
            start = manager.getDeclaredMethod("startAssist", Bundle.class);
            owner = adapter.getMethod("getOwner");
            enabled = adapter.getMethod("enabled");
            abroad = adapter.getMethod("mfvAbroadEnabled");
            provisioned = manager.getMethod("isDeviceProvisioned");
            active = manager.getMethod("getVoiceInteractorComponentName");
            navigation = adapter.getField("navigationBarZte");
            if (component.getReturnType() != ComponentName.class
                    || dispatch.getReturnType() != boolean.class
                    || lookup.getReturnType() != ComponentName.class
                    || selected.getReturnType() != ComponentName.class
                    || active.getReturnType() != ComponentName.class
                    || start.getReturnType() != void.class) {
                throw new NoSuchMethodException("Unsupported assist method descriptors");
            }
        }

        boolean domestic(Object adapter) throws ReflectiveOperationException {
            return Boolean.TRUE.equals(enabled.invoke(adapter))
                    && Boolean.FALSE.equals(abroad.invoke(adapter));
        }

        private boolean supportedTrigger(Object adapter, Bundle args) throws ReflectiveOperationException {
            if (args == null) return false;
            String source = args.getString("mfv_type");
            if ("command_queue".equals(source) || "assist_gesture".equals(source)) return true;
            if (!"home_handle_long_pressed".equals(source)
                    && !"home_button_long_pressed".equals(source)) return false;
            // Preserve the OEM's Home opt-out and Circle to Search. Missing metadata
            // must leave Home alone without affecting the power key.
            Object bar = navigation.get(adapter);
            if (bar == null || !Boolean.TRUE.equals(bar.getClass()
                    .getMethod("isHomeHandleTriggerAssistantEnable").invoke(bar))) return false;
            Object circle = bar.getClass().getField("circleToSearch").get(bar);
            return circle != null && !circle.getClass().getField("circleToSearchFeatureEnable")
                    .getBoolean(circle);
        }

        boolean canDelegate(Object adapter, Bundle args, Context context)
                throws ReflectiveOperationException {
            if (context == null || !domestic(adapter) || !supportedTrigger(adapter, args)) return false;
            Object manager = owner.invoke(adapter);
            if (manager == null || !Boolean.TRUE.equals(provisioned.invoke(manager))) return false;
            KeyguardManager keyguard = context.getSystemService(KeyguardManager.class);
            UserManager users = context.getSystemService(UserManager.class);
            // Credential-encrypted data must already be available after a real first unlock.
            if (keyguard == null || users == null || !users.isUserUnlocked()) return false;
            if (keyguard.isKeyguardLocked() || keyguard.isDeviceLocked()) {
                // The OEM adds command_queue without rewriting the power key's type.
                // Let SystemUI pass the real phone state to Google. It still controls
                // keyguard, lock-task policy, session visibility and authentication.
                if (!"command_queue".equals(args.getString("mfv_type"))
                        || args.getInt("invocation_type", -1) != POWER_BUTTON_LONG_PRESS) return false;
            }
            Object service = active.invoke(manager);
            // selected() also proves that the component hook is effective in this process.
            return googleVoice(service) && service.equals(selected.invoke(manager));
        }
    }
}
