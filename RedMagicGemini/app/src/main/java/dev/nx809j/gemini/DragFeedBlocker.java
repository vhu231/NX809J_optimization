package dev.nx809j.gemini;

import android.content.Intent;
import android.os.Bundle;
import android.util.Log;

import java.lang.reflect.Method;

import io.github.libxposed.api.XposedInterface;
import io.github.libxposed.api.XposedInterface.ExceptionMode;

/** Scope is the main com.zte.aiassistant process, not Android drag-and-drop. */
final class DragFeedBlocker {
    private static final String TAG = "RMGemini";
    private static final String PROVIDER = "com.zte.aiassistant.provider.DragDropContentProvider";
    private static final String SERVICE = "com.zte.aiassistant.service.FloatService";
    private static final String FEED = "com.zte.ai.chat.action.window_drag_feed";

    private DragFeedBlocker() {}

    static void install(XposedInterface api, ClassLoader loader) {
        try {
            Method call = Class.forName(PROVIDER, false, loader).getDeclaredMethod(
                    "call", String.class, String.class, Bundle.class);
            if (call.getReturnType() != Bundle.class) throw new NoSuchMethodException("provider call");
            api.hook(call).setId("skip-magic-transfer-station")
                    .setExceptionMode(ExceptionMode.PROTECTIVE).intercept(chain -> {
                        // The original returns ContentProvider.call's null. Return it before
                        // the provider looks at its extras or starts its foreground service.
                        if ("ShowTransferStation".equals(chain.getArg(0))) return null;
                        return chain.proceed();
                    });
        } catch (Throwable error) {
            Log.w(TAG, "Magic drag provider unavailable: " + error.getClass().getSimpleName());
        }
        try {
            Class<?> service = Class.forName(SERVICE, false, loader);
            Method handle = service.getDeclaredMethod("C", Intent.class);
            Method start = service.getDeclaredMethod("onStartCommand", Intent.class, int.class, int.class);
            if (handle.getReturnType() != int.class || start.getReturnType() != int.class) {
                throw new NoSuchMethodException("FloatService action dispatcher");
            }
            api.hook(handle).setId("skip-magic-drag-window")
                    .setExceptionMode(ExceptionMode.PROTECTIVE).intercept(chain -> {
                        Object request = chain.getArg(0);
                        if (request instanceof Intent && FEED.equals(((Intent) request).getAction())) {
                            return 2; // START_NOT_STICKY, as returned by this dispatcher's stock path.
                        }
                        return chain.proceed();
                    });
            if (!api.deoptimize(start)) Log.w(TAG, "FloatService caller not deoptimized");
        } catch (Throwable error) {
            Log.w(TAG, "Magic drag dispatcher unavailable: " + error.getClass().getSimpleName());
        }
    }
}
