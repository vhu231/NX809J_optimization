package com.zte.aiassistant.provider;

import android.os.Bundle;

public class DragDropContentProvider {
    public final Bundle stockResult = new Bundle();
    public int calls;
    public String lastMethod;
    public String lastArg;
    public Bundle lastExtras;

    public Bundle call(String method, String arg, Bundle extras) {
        calls++;
        lastMethod = method;
        lastArg = arg;
        lastExtras = extras;
        return stockResult;
    }
}
