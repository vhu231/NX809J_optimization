package com.android.systemui.application.impl;

import android.content.Context;

public final class SystemUIApplicationImpl extends Context {
    public int creations;
    public void onCreate() { creations++; }
}
