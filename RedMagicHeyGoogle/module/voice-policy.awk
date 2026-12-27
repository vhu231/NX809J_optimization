# Only called on an exact, hash-pinned stock document. The installer also
# checks the full output digest before exposing either the policy or the APK.
$0 == "    <privapp-permissions package=\"com.google.android.googlequicksearchbox\">" {
    inside = 1
    groups++
}
inside && /^        <permission name="android\.permission\.[A-Z_]+"\/>$/ {
    if ($0 ~ /android\.permission\.(CAPTURE_AUDIO_HOTWORD|MANAGE_SOUND_TRIGGER|MANAGE_VOICE_KEYPHRASES|SOUND_TRIGGER_RUN_IN_BATTERY_SAVER)"\/>$/) {
        allowed++
    } else {
        sub(/<permission /, "<deny-permission ")
        converted++
    }
}
inside && /^        <deny-permission name="android\.permission\.INTERACT_ACROSS_USERS"\/>$/ {
    prior++
}
inside && $0 == "    </privapp-permissions>" { inside = 0 }
{ print }
END {
    if (inside || groups != 1 || allowed != 4 || converted != 23 || prior != 1)
        exit 1
}
