package dev.nx809j.gemini;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.util.Log;

import com.android.systemui.SystemUIApplication;
import com.android.systemui.assist.AssistManager;
import com.zte.adapt.mifavor.navbar.AssistManagerAdapt;
import com.zte.aiassistant.provider.DragDropContentProvider;
import com.zte.aiassistant.service.FloatService;

import java.lang.reflect.Method;
import java.util.Set;
import java.util.function.Consumer;

/** Host-side integration checks for the production GeminiModule and its API 102 callbacks. */
public final class ModuleTest {
    private static final String UI = "com.android.systemui";
    private static final String ASSISTANT = "com.zte.aiassistant";
    private static final String SHOW = "ShowTransferStation";
    private static final String FEED = "com.zte.ai.chat.action.window_drag_feed";
    private static final String GOOGLE = "com.google.android.googlequicksearchbox";
    private static final String VOICE = "com.google.android.voiceinteraction.GsaVoiceInteractionService";
    private static final String COMMAND = "command_queue";
    private static final String GESTURE = "assist_gesture";
    private static final String HANDLE = "home_handle_long_pressed";
    private static final String BUTTON = "home_button_long_pressed";

    private final HookRuntime runtime = new HookRuntime(UI);
    private final Method info = AssistManagerAdapt.class.getDeclaredMethod(
            "getAssistInfoForUser", ComponentName.class);
    private final Method start = AssistManagerAdapt.class.getDeclaredMethod(
            "handleStartAssist", Bundle.class, Context.class);
    private final Method onCreate = SystemUIApplication.class.getDeclaredMethod("onCreate");
    private final Method providerCall = DragDropContentProvider.class.getDeclaredMethod(
            "call", String.class, String.class, Bundle.class);
    private final Method serviceCall = FloatService.class.getDeclaredMethod("C", Intent.class);
    private int passed;

    private ModuleTest() throws NoSuchMethodException {}

    public static void main(String[] args) throws Exception {
        ModuleTest tests = new ModuleTest();
        tests.installation();
        tests.assistantScope();
        tests.components();
        tests.triggers();
        tests.guards();
        tests.lockedPower();
        tests.failures();
        System.out.println("ModuleTest: " + tests.passed + " checks passed (API 102, JVM)");
    }

    private void check(String label, boolean ok) {
        if (!ok) throw new AssertionError(label);
        passed++;
    }

    private void installation() throws NoSuchMethodException {
        HookRuntime secondary = new HookRuntime(UI + ":screenshot");
        secondary.ready(UI);
        check("secondary process", secondary.registrations == 0);
        HookRuntime server = new HookRuntime(UI, true);
        server.ready(UI);
        check("system server", server.registrations == 0);
        runtime.ready("android");
        check("unrelated package", runtime.registrations == 0);
        runtime.ready(ASSISTANT);
        check("no assistant hooks in SystemUI", runtime.registrations == 0);
        runtime.ready(UI);
        runtime.ready(UI);
        Set<Method> uiHooks = Set.of(info, start, onCreate);
        check("exactly three SystemUI hooks after duplicate callbacks",
                runtime.registrations == 3 && runtime.hooks.keySet().equals(uiHooks));
        check("deoptimize the SystemUI callers", runtime.deoptimized.equals(Set.of(
                AssistManager.class.getDeclaredMethod("getAssistInfoForUser", int.class),
                AssistManager.class.getDeclaredMethod("getAssistInfo"),
                AssistManager.class.getDeclaredMethod("startAssist", Bundle.class))));
        HookRuntime broken = new HookRuntime(UI);
        broken.failDeoptimization = true;
        broken.ready(UI);
        check("roll back partially installed hooks", broken.registrations == 2 && broken.hooks.isEmpty()
                && !broken.attemptedHooks.contains(onCreate));
        for (Method failed : Set.of(info, start)) {
            HookRuntime unavailable = new HookRuntime(UI);
            unavailable.rejectHook = failed;
            unavailable.ready(UI);
            check("no boot recovery after rejected " + failed.getName(),
                    unavailable.attemptedHooks.contains(failed) && !unavailable.attemptedHooks.contains(onCreate)
                            && unavailable.hooks.isEmpty());
        }
        HookRuntime noRecovery = new HookRuntime(UI);
        noRecovery.rejectHook = onCreate;
        noRecovery.ready(UI);
        check("recovery unavailable without losing voice hooks", noRecovery.attemptedHooks.contains(onCreate)
                && noRecovery.hooks.keySet().equals(Set.of(info, start)));

        HookRuntime restricted = new HookRuntime(UI);
        restricted.deoptimizationSupported = false;
        int warnings = Log.warnings;
        restricted.ready(UI);
        check("attempt every deoptimization and warn", restricted.deoptimizationAttempts == 3
                && Log.warnings > warnings);
        check("retain hooks when deoptimization returns false",
                restricted.deoptimized.isEmpty() && restricted.hooks.keySet().equals(uiHooks));
        Fixture f = new Fixture(restricted);
        f.args.putString("mfv_type", COMMAND);
        check("effective component hook without deoptimization", !f.dispatch() && f.adapter.originalStarts == 0);
        f.manager.lookup = () -> f.adapter.originalInfo;
        check("inlined OEM component without deoptimization", f.dispatch() && f.adapter.originalStarts == 1);
    }

    private void assistantScope() throws NoSuchMethodException {
        HookRuntime secondary = new HookRuntime(ASSISTANT + ":remote");
        secondary.ready(ASSISTANT);
        check("assistant secondary process", secondary.registrations == 0);
        HookRuntime assistant = new HookRuntime(ASSISTANT);
        assistant.ready(UI);
        check("no SystemUI hooks in assistant", assistant.registrations == 0);
        assistant.ready(ASSISTANT);
        assistant.ready(ASSISTANT);
        check("only the two assistant methods", assistant.registrations == 2
                && assistant.hooks.keySet().equals(Set.of(providerCall, serviceCall)));
        check("deoptimize the service caller", assistant.deoptimized.equals(Set.of(
                FloatService.class.getDeclaredMethod("onStartCommand", Intent.class, int.class, int.class))));

        DragDropContentProvider provider = new DragDropContentProvider();
        check("block exact provider method", assistant.invoke(providerCall, provider,
                new String(SHOW), null, new Bundle()) == null && provider.calls == 0);
        for (String method : new String[]{"showTransferStation", SHOW + "Extra", "Other", null}) {
            // The argument is deliberately identical to the command. Only the method may match.
            Bundle empty = new Bundle();
            int before = provider.calls;
            Object result = assistant.invoke(providerCall, provider, method, SHOW, empty);
            check("pass other provider method: " + method, result == provider.stockResult
                    && provider.calls == before + 1 && provider.lastMethod == method
                    && provider.lastArg == SHOW && provider.lastExtras == empty);
        }

        FloatService service = new FloatService();
        Object blocked = assistant.invoke(serviceCall, service, new Intent(new String(FEED)));
        check("block exact service action", Integer.valueOf(2).equals(blocked) && service.calls == 0);
        for (Intent request : new Intent[]{new Intent(FEED + ".extra"), new Intent(FEED.toUpperCase(
                java.util.Locale.ROOT)), new Intent("Other"), new Intent(null), null}) {
            int before = service.calls;
            Object result = assistant.invoke(serviceCall, service, request);
            check("pass other service request " + before, Integer.valueOf(1).equals(result)
                    && service.calls == before + 1 && service.lastIntent == request);
        }
    }

    private final class Fixture {
        final HookRuntime installed;
        final AssistManagerAdapt adapter = new AssistManagerAdapt();
        final AssistManager manager = new AssistManager();
        ComponentName selected = new ComponentName(GOOGLE, VOICE);
        Context context = new Context();
        Bundle args = new Bundle();

        Fixture() { this(runtime); }

        Fixture(HookRuntime installed) {
            this.installed = installed;
            adapter.mOwner = manager;
            manager.activeService = new ComponentName(GOOGLE, VOICE);
            manager.lookup = () -> (ComponentName) installed.invoke(info, adapter, selected);
        }

        boolean dispatch() {
            return (boolean) installed.invoke(start, adapter, args, context);
        }
    }

    private void components() {
        Fixture f = new Fixture();
        check("return actual selected component", f.manager.getAssistInfo() == f.selected
                && f.adapter.originalLookups == 0);
        f.selected = new ComponentName("other.package", VOICE);
        check("foreign package", f.manager.getAssistInfo() == f.adapter.originalInfo);
        f.selected = new ComponentName(GOOGLE, "other.Service");
        check("other Google service", f.manager.getAssistInfo() == f.adapter.originalInfo);
        f.selected = null;
        check("no assistant", f.manager.getAssistInfo() == f.adapter.originalInfo);
        f.selected = new ComponentName(GOOGLE, VOICE);
        f.adapter.abroad = true;
        check("overseas component", f.manager.getAssistInfo() == f.adapter.originalInfo);
        f.adapter.abroad = false;
        f.adapter.zteStyle = false;
        check("non-ZTE component", f.manager.getAssistInfo() == f.adapter.originalInfo
                && f.adapter.originalLookups == 5);
    }

    private void route(String label, String source, boolean delegate, Consumer<Fixture> setup) {
        Fixture f = new Fixture();
        if (source != null) f.args.putString("mfv_type", source);
        setup.accept(f);
        boolean consumed = f.dispatch();
        check(label, delegate ? !consumed && f.adapter.originalStarts == 0
                : consumed && f.adapter.originalStarts == 1);
    }

    private void triggers() {
        for (String source : new String[]{COMMAND, GESTURE, HANDLE, BUTTON}) {
            route(source, source, true, f -> {});
        }
        for (String home : new String[]{HANDLE, BUTTON}) {
            route(home + " disabled", home, false, f -> f.adapter.navigationBarZte.homeAssistant = false);
            route(home + " circle to search", home, false,
                    f -> f.adapter.navigationBarZte.circleToSearch.circleToSearchFeatureEnable = true);
        }
        route("no navigation bar", HANDLE, false, f -> f.adapter.navigationBarZte = null);
        route("no circle metadata", BUTTON, false, f -> f.adapter.navigationBarZte.circleToSearch = null);
        route("power independent of navigation bar", COMMAND, true, f -> f.adapter.navigationBarZte = null);
        route("gesture independent of circle to search", GESTURE, true,
                f -> f.adapter.navigationBarZte.circleToSearch.circleToSearchFeatureEnable = true);
        route("unknown source", "unknown", false, f -> {});
        route("missing source", null, false, f -> {});
        route("missing arguments", COMMAND, false, f -> f.args = null);
    }

    private void guards() {
        route("foreign service", COMMAND, false, f -> f.manager.activeService = new ComponentName("x", VOICE));
        route("wrong service", COMMAND, false, f -> f.manager.activeService = new ComponentName(GOOGLE, "x"));
        route("no active service", COMMAND, false, f -> f.manager.activeService = null);
        route("selection mismatch", COMMAND, false, f -> f.selected = new ComponentName("x", "y"));
        route("selection missing", COMMAND, false, f -> f.selected = null);
        route("component hook ineffective", COMMAND, false, f -> f.manager.lookup = () -> f.adapter.originalInfo);
        route("overseas", COMMAND, false, f -> f.adapter.abroad = true);
        route("non-ZTE style", COMMAND, false, f -> f.adapter.zteStyle = false);
        route("not provisioned", COMMAND, false, f -> f.manager.provisioned = false);
        route("no owner", COMMAND, false, f -> f.adapter.mOwner = null);
        route("no context", COMMAND, false, f -> f.context = null);
        route("keyguard locked", COMMAND, false, f -> f.context.keyguard.keyguardLocked = true);
        route("device locked", GESTURE, false, f -> f.context.keyguard.deviceLocked = true);
        route("user locked", HANDLE, false, f -> f.context.user.unlocked = false);
        route("no keyguard service", BUTTON, false, f -> f.context.keyguard = null);
        route("no user service", COMMAND, false, f -> f.context.user = null);
    }

    private void lockedPower() {
        Consumer<Fixture> locked = f -> {
            f.context.keyguard.keyguardLocked = true;
            f.context.keyguard.deviceLocked = true;
            f.args.putInt("invocation_type", 6);
        };
        route("power after first unlock with keyguard showing", COMMAND, true, locked);
        route("power with trusted keyguard", COMMAND, true, locked.andThen(
                f -> f.context.keyguard.deviceLocked = false));
        route("power during keyguard transition", COMMAND, true, locked.andThen(
                f -> f.context.keyguard.keyguardLocked = false));
        route("power before first unlock", COMMAND, false, locked.andThen(
                f -> f.context.user.unlocked = false));
        for (String source : new String[]{HANDLE, BUTTON, GESTURE, "voicekey_on_lockscreen", "unknown", null}) {
            route("locked non-power source " + source, source, false, locked);
        }
        for (int type : new int[]{-1, 0, 1, 2, 3, 4, 5, 7}) {
            route("locked command type " + type, COMMAND, false, locked.andThen(
                    f -> f.args.putInt("invocation_type", type)));
        }
        route("locked type must be int", COMMAND, false, locked.andThen(
                f -> f.args.putString("invocation_type", "6")));
        route("locked mismatched role", COMMAND, false, locked.andThen(
                f -> f.selected = new ComponentName("other", VOICE)));
        route("locked no active service", COMMAND, false, locked.andThen(
                f -> f.manager.activeService = null));
        route("locked no user manager", COMMAND, false, locked.andThen(
                f -> f.context.user = null));
        route("locked not ready", COMMAND, false, locked.andThen(
                f -> f.manager.provisioned = false));
        route("locked international", COMMAND, false, locked.andThen(
                f -> f.adapter.abroad = true));

        Fixture f = new Fixture();
        locked.accept(f);
        f.args.putString("mfv_type", COMMAND);
        f.args.putInt("invocation_phone_state", 2);
        check("delegate without modifying state or request",
                !f.dispatch() && f.context.keyguard.isKeyguardLocked() && f.context.keyguard.isDeviceLocked()
                && f.args.getInt("invocation_phone_state", -1) == 2 && f.args.getInt("invocation_type", -1) == 6
                && COMMAND.equals(f.args.getString("mfv_type")));
    }

    private void failures() {
        route("reflective lookup error", COMMAND, false, f -> f.manager.lookup = () -> {
            throw new IllegalStateException("test lookup failure");
        });
        route("service error", COMMAND, false, f -> f.context = new Context() {
            @Override public <T> T getSystemService(Class<T> service) {
                throw new SecurityException("test service failure");
            }
        });
        Fixture f = new Fixture();
        f.adapter.startFailure = new IllegalStateException("stock error");
        try {
            f.dispatch();
            throw new AssertionError("swallowed stock error");
        } catch (IllegalStateException e) {
            check("stock error propagates once", e == f.adapter.startFailure && f.adapter.originalStarts == 1);
        }
        route("subsequent valid call", COMMAND, true, ok -> {});
    }
}
