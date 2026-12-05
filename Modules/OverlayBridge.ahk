#Warn All, Off
; ============================================================================
;  OverlayBridge.ahk  —  односторонний мост ядра MouseMacros -> InputOverlay.ahk
; ----------------------------------------------------------------------------
;  Что делает:
;    Отправляет по UDP на 127.0.0.1:<порт> короткие текстовые события ядра
;    (решения по нажатиям, макросы, слои, жесты, остановки, снимок состояния).
;    InputOverlay.ahk показывает их рядом с физическими/синтетическими нажатиями.
;
;  Принципы:
;    - ядро НИЧЕГО не ждёт и не принимает: только sendto на loopback;
;    - пока оверлей не запущен (нет его скрытого окна-маркера), все вызовы
;      сводятся к одной проверке флага — накладные расходы нулевые;
;    - любое исключение внутри моста проглатывается и не влияет на логику ядра;
;    - выключается строкой  OverlayBridge = 0  в [Settings] settings.ini.
;
;  Настройки [Settings]:
;    OverlayBridge      = 1        включить мост (0 = выключить полностью)
;    OverlayBridgePort  = 34599    порт (должен совпадать с BridgePort в InputOverlay.ini)
;    OverlayBridgeSteps = 1        1 = слать ещё и каждый шаг макроса (по умолчанию включено; оверлей показывает его в строке «Шаг:»)
;
;  Протокол: см. комментарий "ПРОТОКОЛ" в InputOverlay.ahk (раздел Bridge).
; ============================================================================

class OverlayBridge {
    static Enabled := true
    static Active := false          ; оверлей запущен и мост включён
    static Started := false
    static Port := 34599
    static Steps := false
    static Sock := 0
    static Addr := 0                ; sockaddr_in 127.0.0.1:Port
    static MacroSeq := 0
    static Running := Map()         ; id -> {key, tick, text}
    static LastSig := ""
    static LastStateTick := 0
    static CheckFn := 0
    static StateFn := 0
    static MarkerTitle := "InputOverlay_BridgeMarker_v1"
    static KindMap := Map("typeText", "text", "fileRun", "file", "mouseClick", "mouse", "conditionalMacro", "cond")

    ; ------------------------------------------------------------------------
    ;  Запуск (вызвать ПОСЛЕ Config.Load(), т.е. когда IniFile уже загружен)
    ; ------------------------------------------------------------------------
    static Start() {
        if OverlayBridge.Started
            return
        OverlayBridge.Started := true

        try {
            OverlayBridge.Enabled := (OverlayBridge._Ini("OverlayBridge", "1") != "0")
            OverlayBridge.Steps := (OverlayBridge._Ini("OverlayBridgeSteps", "1") == "1")
            p := OverlayBridge._Ini("OverlayBridgePort", "34599")
            if (IsInteger(p) && Integer(p) >= 1024 && Integer(p) <= 65535)
                OverlayBridge.Port := Integer(p)
        } catch {
            return
        }

        if !OverlayBridge.Enabled
            return

        if !OverlayBridge._OpenSocket()
            return

        OverlayBridge.CheckFn := () => OverlayBridge.Check()
        OverlayBridge.StateFn := () => OverlayBridge.StateTick()
        SetTimer(OverlayBridge.CheckFn, 1000)
        SetTimer(OverlayBridge.StateFn, 150)

        OnExit((*) => OverlayBridge.Bye())

        OverlayBridge.Check()
    }

    static _Ini(key, fallback) {
        raw := Trim(IniFile.GetValue("Settings", key, fallback))
        semi := InStr(raw, ";")
        if (semi > 0)
            raw := Trim(SubStr(raw, 1, semi - 1))
        return (raw == "") ? fallback : raw
    }

    static _OpenSocket() {
        try {
            wsa := Buffer(512, 0)
            if (DllCall("ws2_32\WSAStartup", "UShort", 0x0202, "Ptr", wsa, "Int") != 0)
                return false

            sock := DllCall("ws2_32\socket", "Int", 2, "Int", 2, "Int", 17, "Ptr")
            if (sock == -1 || sock == 0)
                return false

            addr := Buffer(16, 0)
            NumPut("UShort", 2, addr, 0)
            NumPut("UShort", DllCall("ws2_32\htons", "UShort", OverlayBridge.Port, "UShort"), addr, 2)
            NumPut("UInt", 0x0100007F, addr, 4)

            OverlayBridge.Sock := sock
            OverlayBridge.Addr := addr
            return true
        } catch {
            return false
        }
    }

    ; Раз в секунду: жив ли оверлей (по скрытому окну-маркеру)?
    static Check() {
        found := 0
        try {
            DetectHiddenWindows(true)
            SetTitleMatchMode(3)
            found := WinExist(OverlayBridge.MarkerTitle)
        }

        if (found && !OverlayBridge.Active) {
            OverlayBridge.Active := true
            OverlayBridge.LastSig := ""
            OverlayBridge.Emit("HELLO", ProcessExist(), "1", A_ScriptName)
            OverlayBridge.StateTick(true)
        } else if (!found && OverlayBridge.Active) {
            OverlayBridge.Active := false
        }
    }

    static Bye() {
        if OverlayBridge.Active
            OverlayBridge.Emit("BYE")
    }

    ; Ядро закончило запуск (все хуки и горячие клавиши установлены).
    ; Оверлей по этому сигналу переустанавливает свои хуки поверх хуков ядра.
    static Ready() {
        if OverlayBridge.Active
            OverlayBridge.Emit("READY")
    }

    ; ------------------------------------------------------------------------
    ;  Низкий уровень
    ; ------------------------------------------------------------------------
    static San(v) {
        s := String(v)
        s := StrReplace(s, "|", "¦")
        s := StrReplace(s, "`r`n", " ")
        s := StrReplace(s, "`n", " ")
        s := StrReplace(s, "`r", " ")
        if (StrLen(s) > 200)
            s := SubStr(s, 1, 200) "…"
        return s
    }

    static Emit(type, fields*) {
        if !OverlayBridge.Active
            return
        try {
            line := type "|" A_TickCount
            for f in fields
                line .= "|" OverlayBridge.San(f)
            OverlayBridge._SendRaw(line)
        }
    }

    static _SendRaw(line) {
        n := StrPut(line, "UTF-8")
        if (n <= 1 || n > 1400)
            return
        buf := Buffer(n, 0)
        StrPut(line, buf, "UTF-8")
        DllCall("ws2_32\sendto", "Ptr", OverlayBridge.Sock, "Ptr", buf, "Int", n - 1
            , "Int", 0, "Ptr", OverlayBridge.Addr, "Int", 16, "Int")
    }

    ; ------------------------------------------------------------------------
    ;  События (все безопасны для вызова из любого места ядра)
    ; ------------------------------------------------------------------------

    ; Любая подсказка UI.DebugTip (даже если ShowDebugTooltip = 0)
    static Note(msg) {
        if !OverlayBridge.Active
            return
        OverlayBridge.Emit("NOTE", msg)
    }

    ; Решение по нажатию. kind: macro hold click text mouse cond file special app
    ;                           passthrough nobind layerblock invalid
    static Route(key, kind, spec := "", suffix := "") {
        if !OverlayBridge.Active
            return
        kind := OverlayBridge.KindMap.Get(kind, kind)
        OverlayBridge.Emit("ROUTE", key, kind, spec, suffix)
    }

    ; Отпускание привязанной клавиши. how: up | timer | stop
    static Rel(key, how := "up") {
        if !OverlayBridge.Active
            return
        OverlayBridge.Emit("REL", key, how)
    }

    ; Старт макроса. Возвращает id (нужен для MacroEnd). Работает всегда,
    ; чтобы список запущенных макросов был верным, даже если оверлей запущен позже.
    static MacroStart(key, text) {
        id := ++OverlayBridge.MacroSeq
        try OverlayBridge.Running[id] := {key: key, tick: A_TickCount, text: text}
        if OverlayBridge.Active
            OverlayBridge.Emit("MACRO", "S", id, key, text)
        return id
    }

    static MacroEnd(id, key, result := "ok") {
        ms := 0
        try {
            if OverlayBridge.Running.Has(id) {
                ms := A_TickCount - OverlayBridge.Running[id].tick
                OverlayBridge.Running.Delete(id)
            }
        }
        if OverlayBridge.Active
            OverlayBridge.Emit("MACRO", "E", id, key, ms, result)
    }

    ; Шаг макроса (только при OverlayBridgeSteps = 1)
    static Step(id, idx, type, value := "") {
        if (!OverlayBridge.Active || !OverlayBridge.Steps)
            return
        OverlayBridge.Emit("STEP", id, idx, type, value)
    }

    ; Шаг макроса: id макроса берётся из st.bridgeMacroId (ставит ExecuteAndRelease)
    static StepOf(st, step) {
        if (!OverlayBridge.Active || !OverlayBridge.Steps)
            return
        try {
            id := 0
            try id := st.bridgeMacroId
            val := ""
            try val := step.value
            if (val == "")
                try val := step.key
            OverlayBridge.Emit("STEP", id, 0, step.type, val)
        }
    }

    ; Слой. why: up | off | used | timeout | held
    static Layer(letter, level, why) {
        if !OverlayBridge.Active
            return
        OverlayBridge.Emit("LAYER", letter, level, why)
    }

    ; Жест. phase: pend begin match nomatch abort click passthru
    static Gest(phase, btn := "", mods := "", name := "", info := "") {
        if !OverlayBridge.Active
            return
        OverlayBridge.Emit("GEST", phase, btn, mods, name, info)
    }

    static Stop(source := "") {
        if !OverlayBridge.Active
            return
        OverlayBridge.Emit("STOP", source)
    }

    static Safe(reason := "") {
        if !OverlayBridge.Active
            return
        OverlayBridge.Emit("SAFE", reason)
    }

    ; ------------------------------------------------------------------------
    ;  Снимок состояния ядра (на изменение + раз в 2 с)
    ;  STATE|tick|exe|cls|prof|ctx|layers|gest|mouse|held|run|udp|safety
    ; ------------------------------------------------------------------------
    static StateTick(force := false) {
        if !OverlayBridge.Active
            return
        try {
            fields := OverlayBridge._BuildState()
            sig := ""
            for f in fields
                sig .= f "|"
            now := A_TickCount
            if (!force && sig == OverlayBridge.LastSig && now - OverlayBridge.LastStateTick < 2000)
                return
            OverlayBridge.LastSig := sig
            OverlayBridge.LastStateTick := now
            OverlayBridge.Emit("STATE", fields*)
        }
    }

    static _BuildState() {
        exe := ""
        cls := ""
        try exe := WinGetProcessName("A")
        try cls := WinGetClass("A")

        prof := ""
        ctx := ""
        try {
            key := StrLower(exe)
            if (key != "" && Config.ContextRules.Has(key)) {
                rule := Config.ContextRules[key]
                if (rule.type == "udp") {
                    ctx := UdpContext.Get(rule.port)
                    if ProfileStore.SubProfiles.Has(key) {
                        low := StrLower(ctx)
                        for entry in ProfileStore.SubProfiles[key] {
                            if (low != "" && InStr(low, entry.match)) {
                                prof := key " : " entry.match
                                break
                            }
                        }
                    }
                } else {
                    ctx := "(" rule.type ")"      ; url-контекст не опрашиваем (дорого)
                }
            }
            if (prof == "" && ProfileStore.Profiles.Has(key))
                prof := key
        }

        layers := ""
        try {
            for letter in Layers.TriggersList {
                lvl := Layers.States[letter].level
                layers .= (layers == "" ? "" : ",") letter ":" lvl
            }
        }

        gest := ""
        try {
            if IsSet(GestureEngine) {
                s := GestureEngine.S
                gest := s.mode
                if (s.button != "")
                    gest .= "/" s.button
            }
        }

        mouse := ""
        try {
            for btn, st in MouseRouter.States {
                f := ""
                if st.physicalDown
                    f .= "P"
                if st.syntheticDown
                    f .= "S"
                if st.pendingRelease
                    f .= "R"
                if st.passthrough
                    f .= "T"
                if (f != "")
                    mouse .= (mouse == "" ? "" : ",") btn ":" f
            }
        }

        held := ""
        try {
            for entry, st in InputRouter.RState {
                if (st.held || st.passthrough)
                    held .= (held == "" ? "" : ",") entry ":" (st.passthrough ? "T" : (st.mode == Mode.Hold ? "H" : (st.mode == Mode.Macro ? "M" : "C")))
            }
            for entry, st in InputRouter.FState {
                if st.held
                    held .= (held == "" ? "" : ",") entry ":" (st.mode == Mode.Hold ? "H" : (st.mode == Mode.Macro ? "M" : "C"))
            }
        }

        run := ""
        try {
            cnt := 0
            for id, m in OverlayBridge.Running {
                run .= (run == "" ? "" : ",") id "~" m.key "~" m.tick
                if (++cnt >= 6)
                    break
            }
        }

        udp := ""
        try {
            if IsSet(UdpApi) {
                if (UdpApi.Queue.Length > 0 || UdpApi.QueueRunning)
                    udp := "q" UdpApi.Queue.Length . (UdpApi.QueueRunning ? " run" : "")
            }
        }

        safe := ""
        try {
            if (IsSet(GestureSafety) && GestureSafety.PendingReset)
                safe := GestureSafety.PendingReason
        }

        return [exe, cls, prof, ctx, layers, gest, mouse, held, run, udp, safe]
    }
}
