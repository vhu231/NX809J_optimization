package dev.nx809j.gemini;

import java.util.function.Consumer;

public final class BindingRecoveryTest {
    private static final String GOOGLE = "com.google.android.googlequicksearchbox/"
            + "com.google.android.voiceinteraction.GsaVoiceInteractionService";
    private static int checks;

    private static final class Device implements BindingRecovery.State {
        boolean ready = true, role = true, available = true, accept = true;
        boolean loseRole, lock, concurrentChange, selectionChanged, ignoreWrite;
        int writes;
        String assistant = GOOGLE, binding = "";

        @Override public boolean ownerReady() { return ready; }
        @Override public String assistant() { return assistant; }
        @Override public String service() { return binding; }
        @Override public boolean googleHasRole() { return role; }
        @Override public boolean googleAvailable() {
            if (loseRole) role = false;
            if (lock) ready = false;
            if (concurrentChange) binding = "other/service";
            if (selectionChanged) assistant = "other/service";
            return available;
        }
        @Override public boolean restore(String value) {
            writes++;
            if (!GOOGLE.equals(value)) throw new AssertionError("unrelated target");
            if (accept && !ignoreWrite) binding = value;
            return accept;
        }
    }

    private static void verify(String label, Consumer<Device> prepare, boolean expected, int count)
            throws Exception {
        Device d = new Device();
        prepare.accept(d);
        boolean restored = BindingRecovery.repair(d);
        if (expected != restored || d.writes != count) {
            throw new AssertionError(label + " restored=" + restored + " writes=" + d.writes);
        }
        checks++;
        if (restored) {
            if (!GOOGLE.equals(d.binding) || BindingRecovery.repair(d) || d.writes != 1) {
                throw new AssertionError("must not rewrite a healthy binding");
            }
            checks++;
        }
    }

    public static void main(String[] args) throws Exception {
        verify("empty after reboot", d -> {}, true, 1);
        verify("absent", d -> d.binding=null, true, 1);
        verify("already bound", d -> d.binding=GOOGLE, false, 0);
        verify("another service", d -> d.binding="other/service", false, 0);
        verify("literal null not empty", d -> d.binding="null", false, 0);
        verify("no role", d -> d.role=false, false, 0);
        verify("device not ready", d -> d.ready=false, false, 0);
        verify("assistant cleared", d -> d.assistant="", false, 0);
        verify("another assistant", d -> d.assistant="other/service", false, 0);
        verify("wrong class", d -> d.assistant=GOOGLE+"2", false, 0);
        verify("service unavailable", d -> d.available=false, false, 0);
        verify("user locked", d -> d.lock=true, false, 0);
        verify("role changed", d -> d.loseRole=true, false, 0);
        verify("user changed service", d -> d.concurrentChange=true, false, 0);
        verify("user changed selection", d -> d.selectionChanged=true, false, 0);
        verify("write denied", d -> d.accept=false, false, 1);
        verify("write not retained", d -> d.ignoreWrite=true, false, 1);
        System.out.println("BindingRecoveryTest: " + checks + " checks passed (JVM)");
    }
}
