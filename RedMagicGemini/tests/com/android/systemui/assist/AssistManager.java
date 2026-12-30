package com.android.systemui.assist;

import android.content.ComponentName;
import android.os.Bundle;
import android.content.Context;
import java.util.function.Supplier;

public class AssistManager {
    // SystemUI queries the hooked adapter again when looking up the current assistant.
    public Supplier<ComponentName> lookup;
    public ComponentName activeService;
    public boolean provisioned = true;

    public ComponentName getAssistInfoForUser(int userId) { return lookup.get(); }
    public ComponentName getAssistInfo() { return getAssistInfoForUser(0); }
    public void startAssist(Bundle args) { throw new AssertionError("Unexpected re-entry"); }
    public void startAssist(Context context, Bundle args) { throw new AssertionError("Unexpected re-entry"); }
    public ComponentName getVoiceInteractorComponentName() { return activeService; }
    public boolean isDeviceProvisioned() { return provisioned; }
}
