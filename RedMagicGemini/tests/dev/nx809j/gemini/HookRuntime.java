package dev.nx809j.gemini;

import android.content.pm.ApplicationInfo;
import io.github.libxposed.api.XposedInterface;
import io.github.libxposed.api.XposedInterface.Chain;
import io.github.libxposed.api.XposedInterface.HookBuilder;
import io.github.libxposed.api.XposedInterface.HookHandle;
import io.github.libxposed.api.XposedInterface.Hooker;
import io.github.libxposed.api.XposedModuleInterface.ModuleLoadedParam;
import io.github.libxposed.api.XposedModuleInterface.PackageReadyParam;

import java.lang.reflect.InvocationHandler;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

/** Captures real API 102 hook registrations and runs their interceptors on the JVM. */
final class HookRuntime {
    private final GeminiModule module = new GeminiModule();
    final Map<Method, Hooker> hooks = new HashMap<>();
    final Set<Method> attemptedHooks = new HashSet<>();
    final Set<Method> deoptimized = new HashSet<>();
    Method rejectHook;
    Method rejectDeoptimization;
    int registrations;
    int deoptimizationAttempts;
    boolean failDeoptimization;
    boolean deoptimizationSupported = true;
    final ApplicationInfo app = new ApplicationInfo();

    HookRuntime(String process) {
        this(process, false);
    }

    HookRuntime(String process, boolean systemServer) {
        app.targetSdkVersion = process.equals("com.zte.aiassistant") ? 35 : 36;
        app.className = "com.android.systemui.SystemUIApplication";
        XposedInterface framework = proxy(XposedInterface.class, (p, m, a) -> switch (m.getName()) {
            case "getApiVersion" -> XposedInterface.API_102;
            case "hook" -> builder((Method) a[0]);
            case "deoptimize" -> {
                deoptimizationAttempts++;
                if (failDeoptimization || a[0].equals(rejectDeoptimization)) {
                    throw new IllegalStateException("test deoptimization failure");
                }
                yield deoptimizationSupported && deoptimized.add((Method) a[0]);
            }
            case "log" -> null;
            default -> throw new AssertionError(m);
        });
        module.attachFramework(framework, () -> {});
        module.onModuleLoaded(proxy(ModuleLoadedParam.class, (p, m, a) -> switch (m.getName()) {
            case "getProcessName" -> process;
            case "isSystemServer" -> systemServer;
            default -> throw new AssertionError(m);
        }));
    }

    void ready(String packageName) {
        module.onPackageReady(proxy(PackageReadyParam.class, (p, m, a) -> switch (m.getName()) {
            case "getPackageName" -> packageName;
            case "getApplicationInfo" -> app;
            case "getClassLoader", "getDefaultClassLoader" -> getClass().getClassLoader();
            case "isFirstPackage" -> true;
            default -> throw new AssertionError(m);
        }));
    }

    private HookBuilder builder(Method target) {
        return proxy(HookBuilder.class, (p, m, a) -> switch (m.getName()) {
            case "setPriority", "setExceptionMode", "setId" -> p;
            case "intercept" -> {
                attemptedHooks.add(target);
                if (target.equals(rejectHook)) throw new IllegalStateException("test registration failure");
                registrations++;
                Hooker hook = (Hooker) a[0];
                hooks.put(target, hook);
                yield proxy(HookHandle.class, (handle, method, args) -> switch (method.getName()) {
                    case "getExecutable" -> target;
                    case "unhook" -> {
                        hooks.remove(target, hook);
                        yield null;
                    }
                    default -> throw new AssertionError(method);
                });
            }
            default -> throw new AssertionError(m);
        });
    }

    Object invoke(Method target, Object receiver, Object... args) {
        Hooker hook = hooks.get(target);
        if (hook == null) throw new AssertionError("Missing hook: " + target);
        Chain chain = proxy(Chain.class, (p, m, a) -> switch (m.getName()) {
            case "getExecutable" -> target;
            case "getThisObject" -> receiver;
            case "getArgs" -> Collections.unmodifiableList(Arrays.asList(args));
            case "getArg" -> args[(int) a[0]];
            case "proceed" -> {
                try {
                    yield target.invoke(receiver, a == null ? args : (Object[]) a[0]);
                } catch (InvocationTargetException e) {
                    throw e.getCause();
                }
            }
            default -> throw new AssertionError(m);
        });
        try {
            return hook.intercept(chain);
        } catch (RuntimeException | Error e) {
            throw e;
        } catch (Throwable t) {
            throw new AssertionError("Hook failed: " + target, t);
        }
    }

    private static <T> T proxy(Class<T> type, InvocationHandler handler) {
        return type.cast(Proxy.newProxyInstance(type.getClassLoader(), new Class<?>[]{type}, handler));
    }
}
