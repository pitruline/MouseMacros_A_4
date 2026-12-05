#Warn All, Off
; ============================================================================
;  Constants.ahk
; ============================================================================

class Timing {
    static CLICK_HOLD_MS := 20
    ; Удержание для аккордов с Win (Win+4 и т.п.). Win держим как можно короче:
    ; пока он зажат, любой лишний/задвоенный F16 превращается в Win+F16 (шторка выключения).
    static WIN_CHORD_HOLD_MS := 20
    static WHEEL_RELEASE_MS := 30
    static KEY_BOUNCE_MS := 150
    static SPECIAL_ACTION_MIN_LOCK_MS := 300
    static REPEAT_SUPPRESS_POLL_MS := 50
    static MOD_TAP_BREAK_MS := 60
    static RAPID_TAP_GAP_MS := 10
    static HELD_LOOP_IDLE_MS := 10
    static RAPID_TAP_DEFAULT_DELAY_MS := 5
    static RELEASE_POLL_MULTIPLIER := 5
    static RELEASE_POLL_FLOOR_MS := 100
    static CLIPBOARD_SETTLE_MS := 120
    static CLIPBOARD_STEP_DELAY_MS := 20
    static TEXT_STEP_DELAY_MS := 10
    static CLIPBOARD_WAIT_SECONDS := 1
    static DEBUG_TIP_MS := 1500
    static TOGGLE_TIP_MS := 1000
    static ERROR_TIP_MS := 3000
    static SLEEP_CHUNK_FINE_MS := 20
    static SLEEP_CHUNK_COARSE_MS := 50
    static LAYER_HELD_REEXTEND_MS := 100
    static DEFAULT_DEBOUNCE_MS := 100
    static DEFAULT_LAYER_TIMEOUT_MS := 1500
    static DEFAULT_LAYER_MAX_LEVEL := 2

    ; Страховочная задержка перед повторным up.
    ; 0 = выключено.
    static KEY_UP_GUARD_MS := 0

    ; ---- Gesture engine ----
    static GESTURE_POLL_MS := 8
    static GESTURE_MOD_POLL_MS := 12
    static GESTURE_RESOLVE_CACHE_MS := 120
    static GESTURE_END_COOLDOWN_MS := 150

    ; Сколько держать цель-аккорд: для аккордов с Win — не дольше WIN_CHORD_HOLD_MS.
    static HoldFor(target) {
        if RegExMatch(target, "i)(^|[+#^!])\s*[LR]?Win\s*(\+|$)|^[\^!+]*#")
            return Min(Timing.CLICK_HOLD_MS, Timing.WIN_CHORD_HOLD_MS)
        return Timing.CLICK_HOLD_MS
    }

    static LoadOverrides() {
        Timing.WHEEL_RELEASE_MS := Timing._ReadMs("WheelReleaseMs", Timing.WHEEL_RELEASE_MS)
        Timing.CLICK_HOLD_MS := Timing._ReadMs("ClickHoldMs", Timing.CLICK_HOLD_MS)
        Timing.WIN_CHORD_HOLD_MS := Timing._ReadMs("WinChordHoldMs", Timing.WIN_CHORD_HOLD_MS)
        Timing.KEY_BOUNCE_MS := Timing._ReadMs("KeyBounceMs", Timing.KEY_BOUNCE_MS)
        Timing.SPECIAL_ACTION_MIN_LOCK_MS := Timing._ReadMs("SpecialActionLockMs", Timing.SPECIAL_ACTION_MIN_LOCK_MS)
        Timing.GESTURE_POLL_MS := Timing._ReadMs("GesturePollMs", Timing.GESTURE_POLL_MS)
        Timing.GESTURE_MOD_POLL_MS := Timing._ReadMs("GestureModPollMs", Timing.GESTURE_MOD_POLL_MS)
        Timing.GESTURE_RESOLVE_CACHE_MS := Timing._ReadMs("GestureResolveCacheMs", Timing.GESTURE_RESOLVE_CACHE_MS)
        Timing.GESTURE_END_COOLDOWN_MS := Timing._ReadMs("GestureEndCooldownMs", Timing.GESTURE_END_COOLDOWN_MS)

        ; KeyUpGuard должен поддерживать 0 как выключение.
        rawKeyUpGuard := Trim(IniFile.GetValue("Settings", "KeyUpGuard", ""))
        if (rawKeyUpGuard != "" && IsInteger(rawKeyUpGuard))
            Timing.KEY_UP_GUARD_MS := Max(0, Integer(rawKeyUpGuard))
    }

    static _ReadMs(iniKey, fallback) {
        raw := Trim(IniFile.GetValue("Settings", iniKey, ""))
        if (raw == "" || !IsInteger(raw))
            return fallback

        val := Integer(raw)
        return (val > 0) ? val : fallback
    }
}

class Mode {
    static Click := "click"
    static Hold := "hold"
    static Macro := "macro"
    static TypeText := "typeText"
    static FileRun := "fileRun"
    static MouseClick := "mouseClick"
    static ConditionalMacro := "conditionalMacro"
}