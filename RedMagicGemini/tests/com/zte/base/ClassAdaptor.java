package com.zte.base;

/** Keep the inherited methods and erased getOwner() signature of SystemUI. */
public class ClassAdaptor<T> {
    public T mOwner;
    public boolean zteStyle = true;
    public boolean abroad;

    public T getOwner() { return mOwner; }
    public boolean enabled() { return zteStyle; }
    public boolean mfvAbroadEnabled() { return abroad; }
}
