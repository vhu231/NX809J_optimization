package android.content;

/** Value equality matters when Android returns independent component objects. */
public record ComponentName(String packageName, String className) {
    public String getPackageName() { return packageName; }
    public String getClassName() { return className; }
    public String flattenToString() { return packageName + "/" + className; }
}
