package android.os;

import java.util.HashMap;
import java.util.Map;

public final class Bundle {
    private final Map<String, Object> values = new HashMap<>();

    public void putString(String key, String value) { values.put(key, value); }
    public void putInt(String key, int value) { values.put(key, value); }
    public int getInt(String key, int fallback) {
        return values.get(key) instanceof Integer number ? number : fallback;
    }
    public String getString(String key) {
        return values.get(key) instanceof String s ? s : null;
    }
    public String getString(String key, String fallback) {
        String value = getString(key);
        return value != null ? value : fallback;
    }
    public Object get(String key) { return values.get(key); }
}
