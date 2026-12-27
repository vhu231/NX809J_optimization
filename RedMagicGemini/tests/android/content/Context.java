package android.content;

import android.app.KeyguardManager;
import android.os.UserManager;

public class Context {
    public KeyguardManager keyguard = new KeyguardManager();
    public UserManager user = new UserManager();

    public <T> T getSystemService(Class<T> service) {
        if (service == KeyguardManager.class) return service.cast(keyguard);
        if (service == UserManager.class) return service.cast(user);
        throw new AssertionError("Unexpected service: " + service);
    }
}
