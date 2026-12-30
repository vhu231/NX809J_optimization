package android.os;

public final class UserManager {
    public boolean unlocked = true;
    public boolean owner = true;
    public boolean isSystemUser() { return owner; }
    public boolean isUserUnlocked() { return unlocked; }
}
