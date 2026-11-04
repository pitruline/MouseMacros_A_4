; ============================================================================
;  GestureSafety.ahk
; ----------------------------------------------------------------------------
;  Версия 4.
;
;  Цель:
;    - чинить залипание мыши после смены активного окна;
;    - НЕ ломать обычное удержание кнопки и выделение рамкой;
;    - не использовать GetKeyState для решения о сбросе мыши,
;      потому что для перехваченных кнопок это может быть ненадёжно;
;    - отпускать клавиши, зажатые макросами через (клавиша)down,
;      но ТОЛЬКО для мышиных состояний — клавиатурные макросы (FState)
;      здесь не трогаются, чтобы не прерывать их при смене окна.
; ============================================================================

class GestureSafety {
    static LastHwnd := 0
    static TimerFn := 0
    static Started := false

    static PendingReset := false
    static PendingReason := ""
    static PendingSince := 0

    static PollMs := 30
    static HoldGraceMs := 1000
    static LogAll := true

    static Start() {
        if GestureSafety.Started
            return

        GestureSafety.PollMs := GestureSafety._ReadInt("GestureSafetyPollMs", 30, 10, 200)
        GestureSafety.HoldGraceMs := GestureSafety._ReadInt("GestureSafetyHoldGraceMs", 1000, 0, 600000)
        GestureSafety.LogAll := (GestureSafety._ReadInt("GestureSafetyLog", 1, 0, 1) != 0)

        GestureSafety.LastHwnd := WinExist("A")
        GestureSafety.PendingReset := false
        GestureSafety.PendingReason := ""
        GestureSafety.PendingSince := 0

        GestureSafety.TimerFn := () => GestureSafety.Check()
        SetTimer(GestureSafety.TimerFn, GestureSafety.PollMs)

        GestureSafety.Started := true
    }

    static Check() {
        hwnd := WinExist("A")

        if (hwnd != GestureSafety.LastHwnd) {
            GestureSafety.LastHwnd := hwnd

            if GestureSafety.HasActiveMouseState() {
                GestureSafety.PendingReset := true
                GestureSafety.PendingReason := "active window changed while mouse state active"
                GestureSafety.PendingSince := A_TickCount
            } else if GestureSafety.HasStaleMouseState() {
                GestureSafety.ResetAll("active window changed: stale mouse state")
            } else {
                if IsSet(GestureTrace) {
                    try GestureTrace.Terminate()
                    try GestureTrace.Hide()
                }
            }

            return
        }

        if GestureSafety.PendingReset {
            if !GestureSafety.HasActiveMouseState() {
                GestureSafety.PendingReset := false
                GestureSafety.PendingReason := ""

                if GestureSafety.HasStaleMouseState()
                    GestureSafety.ResetAll("mouse state finished but stale entries remain")

                return
            }

            if (GestureSafety.HoldGraceMs > 0 && A_TickCount - GestureSafety.PendingSince > GestureSafety.HoldGraceMs) {
                reason := GestureSafety.PendingReason . " (timeout)"

                GestureSafety.PendingReset := false
                GestureSafety.PendingReason := ""

                GestureSafety.ResetAll(reason)
            }

            return
        }
    }

    static HasActiveMouseState() {
        if IsSet(GestureEngine) {
            if (GestureEngine.S.mode != "inactive")
                return true

            if (GestureEngine.NormalDownEntries.Count > 0)
                return true
        }

        if IsSet(InputRouter) {
            for entry, st in InputRouter.RState {
                if !InputRouter.IsMouseKey(entry)
                    continue

                if (st.passthrough || st.held)
                    return true
            }
        }

        if IsSet(MouseRouter) {
            for btn, st in MouseRouter.States {
                if (st.syntheticDown || st.pendingRelease)
                    return true
            }
        }

        return false
    }

    static HasStaleMouseState() {
        if IsSet(InputRouter) {
            for entry, st in InputRouter.RState {
                if !InputRouter.IsMouseKey(entry)
                    continue

                if (st.handled && !st.held && !st.passthrough)
                    return true
            }
        }

        if IsSet(MouseRouter) {
            for btn, st in MouseRouter.States {
                if (st.handled && !st.syntheticDown && !st.pendingRelease)
                    return true
            }
        }

        return false
    }

    static ResetAll(reason := "") {
        OverlayBridge.Safe(reason)
        if IsSet(Logger) {
            if (GestureSafety.LogAll || InStr(reason, "timeout") || InStr(reason, "stale"))
                Logger.Error("GestureSafety", "Reset: " . reason)
        }

        ; 1. Сброс GestureEngine.
        if IsSet(GestureEngine) {
            s := GestureEngine.S

            try {
                if (s.mode == "passthrough" && s.button != "")
                    GestureEngine.SendMouseButton(s.button, "up")
            }

            try GestureEngine.NormalDownEntries := Map()
            try GestureEngine.LastNormalClickTick := Map()

            try {
                s.mode := "inactive"
                s.button := ""
                s.mods := ""
                s.requiredMods := ""
                s.passthrough := false
                s.pattern := 0

                GestureEngine.LastEndTick := A_TickCount
                GestureEngine.DisableWheelHooks()

                if IsSet(GestureTrace)
                    GestureTrace.Terminate()

                GestureEngine.StopPollIfIdle()
            }
        }

        ; 2. Сброс зависших мышиных состояний в InputRouter.
        ; ВАЖНО: только мышиные (ИСПРАВЛЕНИЕ спорного решения №3 —
        ; клавиатурные состояния не трогаем, чтобы не прерывать их
        ; макросы при смене окна).
        if IsSet(InputRouter) {
            for entry, st in InputRouter.RState {
                if !InputRouter.IsMouseKey(entry)
                    continue

                ; Отпускаем зажатые макросом клавиши.
                MacroEngine.ReleaseAllMacroHeld(st)

                if (st.releaseTimerFn != 0) {
                    try SetTimer(st.releaseTimerFn, 0)
                    st.releaseTimerFn := 0
                }

                if st.passthrough {
                    try KeySender.PassthroughUp(entry)
                } else if (st.held && st.mode == Mode.Hold && st.target != "") {
                    try KeySender.TargetUp(st.target, st)
                }

                st.held := false
                st.handled := false
                st.passthrough := false
                st.target := ""
                st.mode := Mode.Click
                st.forceStop := true

                st.lastReleaseTime := 0
            }
        }

        ; 3. Сброс MouseRouter.
        if IsSet(MouseRouter) {
            for btn, st in MouseRouter.States {
                ; Отпускаем зажатые макросом клавиши.
                MacroEngine.ReleaseAllMacroHeld(st)

                try MouseRouter.ReleaseAction(btn)

                st.lastDownTime := 0
                st.lastUpTime := 0
                st.pendingRelease := false
                st.forceStop := true
            }
        }

        ; 4. Принудительно спрятать след жеста.
        if IsSet(GestureTrace) {
            try GestureTrace.Terminate()
            try GestureTrace.Hide()
        }

        GestureSafety.PendingReset := false
        GestureSafety.PendingReason := ""
        GestureSafety.PendingSince := 0
    }

    static _ReadInt(key, fallback, minValue := "", maxValue := "") {
        raw := Trim(IniFile.GetValue("Settings", key, ""))

        if (raw == "" || !IsInteger(raw))
            return fallback

        val := Integer(raw)

        if (minValue != "" && val < minValue)
            val := minValue

        if (maxValue != "" && val > maxValue)
            val := maxValue

        return val
    }
}