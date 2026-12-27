package android.app;

public final class KeyguardManager {
    public boolean keyguardLocked;
    public boolean deviceLocked;

    public boolean isKeyguardLocked() { return keyguardLocked; }
    public boolean isDeviceLocked() { return deviceLocked; }
}
