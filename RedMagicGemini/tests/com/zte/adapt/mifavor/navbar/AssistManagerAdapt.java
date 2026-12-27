package com.zte.adapt.mifavor.navbar;

import android.content.ComponentName;
import android.content.Context;
import android.os.Bundle;
import com.android.systemui.assist.AssistManager;
import com.zte.base.ClassAdaptor;
import com.zte.feature.navigationbar.NavigationBarZte;

/** Sentinel originals record when the production hook delegates to SystemUI. */
public class AssistManagerAdapt extends ClassAdaptor<AssistManager> {
    public NavigationBarZte navigationBarZte = new NavigationBarZte();
    public final ComponentName originalInfo = new ComponentName("com.zte.halo.app", ".help.VoiceSettings");
    public int originalStarts;
    public int originalLookups;
    public RuntimeException startFailure;

    public boolean handleStartAssist(Bundle args, Context context) {
        originalStarts++;
        if (startFailure != null) throw startFailure;
        return true;
    }

    public ComponentName getAssistInfoForUser(ComponentName candidate) {
        originalLookups++;
        return originalInfo;
    }
}
