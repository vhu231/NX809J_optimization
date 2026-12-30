package com.zte.aiassistant.service;

import android.content.Intent;

public class FloatService {
    public int calls;
    public Intent lastIntent;

    public final int C(Intent intent) {
        calls++;
        lastIntent = intent;
        return 1;
    }

    public final int N(Intent intent) {
        calls++;
        lastIntent = intent;
        return 1;
    }

    public int onStartCommand(Intent intent, int flags, int startId) {
        return C(intent);
    }
}
