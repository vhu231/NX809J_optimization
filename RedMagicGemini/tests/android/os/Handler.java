package android.os;

import java.util.ArrayList;
import java.util.List;

public final class Handler {
    public static final List<Long> delays = new ArrayList<>();

    public Handler(Looper looper) {
        if (looper != Looper.getMainLooper()) throw new AssertionError("unexpected looper");
    }

    // Scheduling and write conditions are tested separately. Never start Android work here.
    public boolean postDelayed(Runnable runnable, long delay) {
        return runnable != null && delays.add(delay);
    }
}
