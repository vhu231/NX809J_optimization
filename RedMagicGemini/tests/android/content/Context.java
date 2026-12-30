package android.content;

import android.app.KeyguardManager;
import android.os.UserManager;

public class Context {
    public KeyguardManager keyguard = new KeyguardManager();
    public UserManager user = new UserManager();
    public BroadcastReceiver receiver;
    public IntentFilter filter;
    public int receiverFlags;

    public Intent registerReceiver(BroadcastReceiver listener, IntentFilter actions, int flags) {
        if (receiver != null) throw new AssertionError("registered twice");
        receiver = listener;
        filter = actions;
        receiverFlags = flags;
        return null;
    }

    public void unregisterReceiver(BroadcastReceiver listener) {
        if (listener != receiver) throw new AssertionError("unregistered twice");
        receiver = null;
    }

    public <T> T getSystemService(Class<T> service) {
        if (service == KeyguardManager.class) return service.cast(keyguard);
        if (service == UserManager.class) return service.cast(user);
        throw new AssertionError("Unexpected service: " + service);
    }
}
