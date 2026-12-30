package android.content;

import java.util.HashSet;
import java.util.Set;

public final class IntentFilter {
    public final Set<String> actions = new HashSet<>();
    public IntentFilter(String action) { addAction(action); }
    public void addAction(String action) { actions.add(action); }
}
