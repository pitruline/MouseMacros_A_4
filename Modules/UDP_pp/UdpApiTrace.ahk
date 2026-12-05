; ============================================================================
;  UdpApiTrace.ahk — отчёт «что произошло» по UDP-макросу
;
;  К ответу на MACRO (и на ошибку макроса) добавляется последняя строка
;      @trace={...json...}
;  Что в ней (TraceLevel: 0 выкл, 1 кратко, 2 по шагам; по умолчанию 2):
;    ms, ran     — длительность и сколько шагов выполнено (с повторами цикла)
;    win0, win1  — окно с фокусом до макроса и после (id из таблицы wins)
;    changed     — 1, если окно/заголовок с фокусом изменились
;    cur, under  — позиция курсора после макроса и окно под ним
;    clip        — 1, если буфер обмена изменился
;    warns       — предупреждения: "uipi:chrome.exe" (окно запущено от админа,
;                  ввод из нашего процесса туда блокируется)
;    wins        — таблица окон: id, hwnd, exe, pid, cls, title, r:[x,y,w,h],
;                  lang (раскладка), elev, min/max/hung/cloaked/disabled
;    steps       — по шагу: n, ty, a, t/d (мс от старта и длительность),
;                  st (ok|failed|stopped), w — окно с фокусом в начале шага,
;                  fc — класс контрола с фокусом, ca — есть каретка, menu — открыто
;                  меню, w2 — окно с фокусом ПОСЛЕ шага (если сменилось),
;                  tc — сменился только заголовок, cur/under/ctl/rel/cursor
;                  — для шагов мыши, clip, ev — события WinAPI за шаг
;                  (fg:, dialog:, menu:, new:, title:), warn, err
;
;  Ядро почти не затрагивается: MacroEngine.RunStep оборачивается через
;  DefineProp (как StopAllRunningMacros в UdpApiHold) и работает только для
;  макроса, у которого в состоянии есть st.udpTrace.
; ============================================================================
class UdpApiTrace {
    static Installed := false
    static Pending := Map()          ; "ip:port" -> json, ждёт ближайшего _Send на этот адрес
    static Cur := 0                  ; текущая трассировка (для колбэка событий)
    static EvHooks := []
    static EvCb := 0
    static MaxFirst := 120           ; шагов с начала
    static MaxTail := 30             ; и последних шагов, если макрос длинный
    static MaxBytes := 6000          ; потолок размера @trace
    static NoisyClasses := "tooltips_class32,SysShadow,IME,MSCTFIME UI,CiceroUIWndFrame,#32770 ignore"

    ; ------------------------------------------------------------------------
    ; Начало / конец
    ; ------------------------------------------------------------------------
    static Begin(client, st) {
        lvl := UdpApiServerSettings.GetInt("TraceLevel", 2)
        if (lvl <= 0)
            return 0
        try {
            UdpApiTrace._Install()
            tr := {level: lvl, t0: A_TickCount, steps: [], tail: [], dropped: 0, ran: 0
                , wins: [], winKey: Map(), elev: Map(), pending: [], warns: [], warnSeen: Map()
                , closed: false, fgRoot: 0, startWin: 0
                , clip0: DllCall("GetClipboardSequenceNumber", "UInt")}
            tr.startWin := UdpApiTrace._FgId(tr)
            st.udpTrace := tr
            if (lvl >= 2)
                UdpApiTrace._StartEvents(tr)
            return tr
        } catch as e {
            try Logger.Error("UdpApiTrace", "Begin: " e.Message)
        }
        return 0
    }

    ; Возвращает json или "". Безопасно вызывать несколько раз.
    static End(st) {
        tr := ""
        try {
            if st.HasOwnProp("udpTrace")
                tr := st.udpTrace
        }
        if !IsObject(tr)
            return ""
        tr.closed := true
        try st.DeleteProp("udpTrace")
        UdpApiTrace._StopEvents(tr)
        try return UdpApiTrace._Build(tr)
        catch as e {
            try Logger.Error("UdpApiTrace", "End: " e.Message)
        }
        return ""
    }

    ; Запомнить отчёт: он уйдёт хвостом в ближайшем ответе на этот адрес.
    static Publish(addr, json) {
        if (json == "")
            return
        try UdpApiTrace.Pending[UdpApiNet.AddrToString(addr)] := json
    }

    ; Для UdpApi._Send: "`n@trace={...}" или "".
    static Trailer(addr) {
        try {
            key := UdpApiNet.AddrToString(addr)
            if UdpApiTrace.Pending.Has(key) {
                json := UdpApiTrace.Pending[key]
                UdpApiTrace.Pending.Delete(key)
                return "`n@trace=" json
            }
        }
        return ""
    }

    ; ------------------------------------------------------------------------
    ; Обёртка MacroEngine.RunStep
    ; ------------------------------------------------------------------------
    static _Install() {
        if UdpApiTrace.Installed
            return
        UdpApiTrace.Installed := true
        try {
            orig := MacroEngine.GetMethod("RunStep")
            MacroEngine.DefineProp("RunStep", {
                Call: (self, step, st) => UdpApiTrace._RunStep(orig, self, step, st)
            })
        } catch as e {
            try Logger.Error("UdpApiTrace", "Не удалось встроиться в RunStep: " e.Message)
        }
    }

    static _RunStep(orig, self, step, st) {
        tr := ""
        try {
            if st.HasOwnProp("udpTrace")
                tr := st.udpTrace
        }
        if (!IsObject(tr) || tr.closed)
            return orig(self, step, st)
        tr.ran++
        if (tr.level < 2)
            return orig(self, step, st)
        return UdpApiTrace._Traced(tr, orig, self, step, st)
    }

    static _Traced(tr, orig, self, step, st) {
        ty := step.type
        a := UdpApiTrace._Arg(step)
        rec := {n: tr.ran, ty: ty, t: A_TickCount - tr.t0}
        if (a != "")
            rec.a := a
        isDelay := (ty == "delay")
        isNoInput := (ty == "activateWindow" || ty == "windowToggle" || ty == "fileRun")
        mouseish := !isDelay && !isNoInput && UdpApiTrace._IsMouse(ty, a)
        if !isDelay {
            try {
                fgH := DllCall("GetForegroundWindow", "Ptr")
                rec.w := fgH ? UdpApiTrace._WinId(tr, fgH) : 0
                if fgH
                    UdpApiTrace._Focus(tr, rec, fgH)
            }
        }
        clip0 := DllCall("GetClipboardSequenceNumber", "UInt")
        wasStop := false
        try wasStop := st.forceStop
        err := ""
        caught := ""
        try {
            orig(self, step, st)
        } catch as e {
            caught := e
            err := e.Message
        }
        rec.d := A_TickCount - tr.t0 - rec.t
        stopNow := false
        try stopNow := st.forceStop
        if (err != "") {
            rec.st := "failed"
            rec.err := SubStr(err, 1, 120)
        } else if (!wasStop && stopNow) {
            rec.st := (ty == "mouseClick") ? "failed" : "stopped"
        } else {
            rec.st := "ok"
        }
        try {
            if !isDelay {
                fg2 := DllCall("GetForegroundWindow", "Ptr")
                if fg2 {
                    id2 := UdpApiTrace._WinId(tr, fg2)
                    if (id2 != rec.w) {
                        rec.w2 := id2
                        if (rec.w && id2 && tr.wins[id2].hwnd == tr.wins[rec.w].hwnd)
                            rec.tc := 1
                    }
                }
                targetId := rec.w
                if mouseish
                    targetId := UdpApiTrace._MouseInfo(tr, rec)
                if (!isNoInput && targetId) {
                    we := tr.wins[targetId]
                    if (!A_IsAdmin && we.HasOwnProp("elev")) {
                        rec.warn := (we.elev == 1) ? "uipi" : "uipi?"
                        UdpApiTrace._Warn(tr, rec.warn ":" we.exe)
                    }
                }
            }
            if (DllCall("GetClipboardSequenceNumber", "UInt") != clip0)
                rec.clip := 1
            ev := UdpApiTrace._Drain(tr)
            if (ev.Length)
                rec.ev := ev
        } catch as e2 {
            try Logger.Error("UdpApiTrace", "step: " e2.Message)
        }
        if (tr.steps.Length < UdpApiTrace.MaxFirst) {
            tr.steps.Push(rec)
        } else {
            tr.tail.Push(rec)
            if (tr.tail.Length > UdpApiTrace.MaxTail) {
                tr.tail.RemoveAt(1)
                tr.dropped++
            }
        }
        if IsObject(caught)
            throw caught
    }

    static _Arg(step) {
        s := ""
        try {
            switch step.type {
                case "click", "mouseClick", "delay": s := String(step.value)
                case "rapidTapHold": s := step.key " x" step.count
                case "rapidTap": s := step.value " x" step.count
                case "typeText": s := (step.count > 1) ? "x" step.count : ""
                case "windowToggle", "fileRun": s := step.path
                case "activateWindow": s := step.exe
                case "keyDown", "keyUp": s := step.key
            }
        }
        return (StrLen(s) > 60) ? SubStr(s, 1, 60) "…" : s
    }

    static _IsMouse(ty, a) {
        if (ty == "mouseClick")
            return true
        return RegExMatch(a, "i)(Button|Wheel)")
    }

    static _Warn(tr, text) {
        if tr.warnSeen.Has(text)
            return
        tr.warnSeen[text] := true
        if (tr.warns.Length < 8)
            tr.warns.Push(text)
    }

    ; ------------------------------------------------------------------------
    ; Окна
    ; ------------------------------------------------------------------------
    static _FgId(tr) {
        h := DllCall("GetForegroundWindow", "Ptr")
        return h ? UdpApiTrace._WinId(tr, h) : 0
    }

    ; id окна верхнего уровня в таблице tr.wins (создаётся при первой встрече,
    ; новый id — если у того же окна сменился заголовок).
    static _WinId(tr, hwnd) {
        root := DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")
        if !root
            root := hwnd
        title := ""
        try title := WinGetTitle("ahk_id " root)
        if (StrLen(title) > 80)
            title := SubStr(title, 1, 80) "…"
        key := root "|" title
        if tr.winKey.Has(key)
            return tr.winKey[key]
        if (tr.wins.Length >= 25)
            return 0
        e := {id: tr.wins.Length + 1, hwnd: root, title: title}
        pid := 0
        tid := DllCall("GetWindowThreadProcessId", "Ptr", root, "UInt*", &pid, "UInt")
        e.pid := pid
        try e.exe := WinGetProcessName("ahk_id " root)
        catch
            e.exe := ""
        try e.cls := WinGetClass("ahk_id " root)
        catch
            e.cls := ""
        try {
            rc := UdpApiTrace._Rect(root)
            e.r := [rc.x, rc.y, rc.w, rc.h]
        }
        try {
            hkl := DllCall("GetKeyboardLayout", "UInt", tid, "Ptr")
            e.lang := Format("{:04X}", hkl & 0xFFFF)
        }
        if DllCall("IsIconic", "Ptr", root)
            e.min := 1
        if DllCall("IsZoomed", "Ptr", root)
            e.max := 1
        if DllCall("IsHungAppWindow", "Ptr", root)
            e.hung := 1
        if !DllCall("IsWindowEnabled", "Ptr", root)
            e.disabled := 1
        try {
            cl := Buffer(4, 0)
            if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", root, "UInt", 14, "Ptr", cl, "UInt", 4, "Int") == 0
                && NumGet(cl, 0, "UInt"))
                e.cloaked := 1
        }
        el := UdpApiTrace._Elevated(tr, pid)
        if (el != 0)
            e.elev := el
        tr.wins.Push(e)
        tr.winKey[key] := e.id
        return e.id
    }

    static _Rect(hwnd) {
        buf := Buffer(16, 0)
        if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 9, "Ptr", buf, "UInt", 16, "Int") != 0)
            DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", buf)
        x := NumGet(buf, 0, "Int")
        y := NumGet(buf, 4, "Int")
        return {x: x, y: y, w: NumGet(buf, 8, "Int") - x, h: NumGet(buf, 12, "Int") - y}
    }

    ; 1 — процесс повышен (админ), "?" — узнать не удалось (скорее защищённый),
    ; 0 — обычный.
    static _Elevated(tr, pid) {
        if tr.elev.Has(pid)
            return tr.elev[pid]
        res := "?"
        h := DllCall("OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")
        if h {
            tok := 0
            if DllCall("advapi32\OpenProcessToken", "Ptr", h, "UInt", 8, "Ptr*", &tok, "Int") {
                buf := Buffer(4, 0)
                ret := 0
                if DllCall("advapi32\GetTokenInformation", "Ptr", tok, "Int", 20, "Ptr", buf, "UInt", 4, "UInt*", &ret, "Int")
                    res := NumGet(buf, 0, "UInt") ? 1 : 0
                DllCall("CloseHandle", "Ptr", tok)
            }
            DllCall("CloseHandle", "Ptr", h)
        }
        tr.elev[pid] := res
        return res
    }

    ; Фокус ввода: контрол, каретка, открытое меню, захват мыши.
    static _Focus(tr, rec, fgH) {
        sz := (A_PtrSize == 8) ? 72 : 48
        info := Buffer(sz, 0)
        NumPut("UInt", sz, info, 0)
        if !DllCall("GetGUIThreadInfo", "UInt", 0, "Ptr", info, "Int")
            return
        p := A_PtrSize
        focus := NumGet(info, 8 + p, "Ptr")
        cap := NumGet(info, 8 + 2 * p, "Ptr")
        menu := NumGet(info, 8 + 3 * p, "Ptr")
        caret := NumGet(info, 8 + 5 * p, "Ptr")
        if (focus && focus != fgH) {
            try {
                cls := WinGetClass("ahk_id " focus)
                if (cls != "")
                    rec.fc := cls
            }
        }
        if caret
            rec.ca := 1
        if menu
            rec.menu := 1
        if cap
            rec.cap := 1
    }

    ; Позиция курсора, окно под ним, относительные координаты, форма курсора.
    ; Возвращает id окна под курсором (или 0).
    static _MouseInfo(tr, rec) {
        pt := Buffer(8, 0)
        DllCall("GetCursorPos", "Ptr", pt)
        x := NumGet(pt, 0, "Int")
        y := NumGet(pt, 4, "Int")
        rec.cur := [x, y]
        id := 0
        h := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")
        if h {
            id := UdpApiTrace._WinId(tr, h)
            if id {
                rec.under := id
                root := tr.wins[id].hwnd
                if (h != root) {
                    try {
                        cls := WinGetClass("ahk_id " h)
                        if (cls != "")
                            rec.ctl := cls
                    }
                }
                try {
                    rc := UdpApiTrace._Rect(root)
                    rec.rel := [x - rc.x, y - rc.y]
                }
            }
        }
        try {
            nm := UdpApiTrace._CursorName()
            if (nm != "")
                rec.cursor := nm
        }
        return id
    }

    static _CursorName() {
        ci := Buffer(A_PtrSize == 8 ? 24 : 20, 0)
        NumPut("UInt", ci.Size, ci, 0)
        if !DllCall("GetCursorInfo", "Ptr", ci, "Int")
            return ""
        if !(NumGet(ci, 4, "UInt") & 1)
            return "hidden"
        hc := NumGet(ci, 8, "Ptr")
        for pair in [[32512, "arrow"], [32513, "ibeam"], [32514, "wait"], [32515, "cross"]
            , [32649, "hand"], [32650, "busy"], [32648, "no"], [32646, "move"]
            , [32642, "size_nwse"], [32643, "size_nesw"], [32644, "size_we"], [32645, "size_ns"]] {
            if (DllCall("LoadCursorW", "Ptr", 0, "Ptr", pair[1], "Ptr") == hc)
                return pair[2]
        }
        return "other"
    }

    ; ------------------------------------------------------------------------
    ; События WinAPI во время макроса
    ; ------------------------------------------------------------------------
    static _StartEvents(tr) {
        UdpApiTrace.Cur := tr
        try {
            UdpApiTrace.EvCb := CallbackCreate(ObjBindMethod(UdpApiTrace, "_OnEvent"), "F", 7)
            for r in [[0x3, 0x3], [0x4, 0x4], [0x10, 0x10], [0x8002, 0x8002], [0x800C, 0x800C]] {
                h := DllCall("SetWinEventHook", "UInt", r[1], "UInt", r[2], "Ptr", 0
                    , "Ptr", UdpApiTrace.EvCb, "UInt", 0, "UInt", 0, "UInt", 0x2, "Ptr")
                if h
                    UdpApiTrace.EvHooks.Push(h)
            }
        } catch as e {
            try Logger.Error("UdpApiTrace", "SetWinEventHook: " e.Message)
        }
    }

    static _StopEvents(tr) {
        if (UdpApiTrace.Cur != tr)
            return
        for h in UdpApiTrace.EvHooks
            try DllCall("UnhookWinEvent", "Ptr", h)
        UdpApiTrace.EvHooks := []
        if UdpApiTrace.EvCb {
            try CallbackFree(UdpApiTrace.EvCb)
            UdpApiTrace.EvCb := 0
        }
        UdpApiTrace.Cur := 0
    }

    ; Быстрый колбэк: только кладёт событие в очередь, разбор — в _Drain.
    static _OnEvent(hHook, event, hwnd, idObject, idChild, tid, time) {
        tr := UdpApiTrace.Cur
        if (!IsObject(tr) || tr.pending.Length >= 40 || !hwnd)
            return
        if (event == 0x8002 || event == 0x800C) {
            if (idObject != 0 || idChild != 0)
                return
        }
        tr.pending.Push([event, hwnd])
    }

    static _Drain(tr) {
        out := []
        if (tr.pending.Length == 0)
            return out
        items := tr.pending
        tr.pending := []
        seen := Map()
        fgNow := DllCall("GetForegroundWindow", "Ptr")
        for it in items {
            if (out.Length >= 8)
                break
            ev := it[1]
            h := it[2]
            if !DllCall("IsWindow", "Ptr", h)
                continue
            root := DllCall("GetAncestor", "Ptr", h, "UInt", 2, "Ptr")
            exe := ""
            title := ""
            cls := ""
            try exe := WinGetProcessName("ahk_id " h)
            try title := WinGetTitle("ahk_id " h)
            try cls := WinGetClass("ahk_id " h)
            if (StrLen(title) > 50)
                title := SubStr(title, 1, 50) "…"
            s := ""
            switch ev {
                case 0x3: s := "fg:" exe ":" title
                case 0x10: s := "dialog:" exe ":" title
                case 0x4: s := "menu:" exe
                case 0x8002:
                    if (root != h || !DllCall("IsWindowVisible", "Ptr", h))
                        continue
                    if (title == "" && cls == "")
                        continue
                    skip := false
                    for nc in StrSplit(UdpApiTrace.NoisyClasses, ",") {
                        if (SubStr(cls, 1, StrLen(nc)) == nc) {
                            skip := true
                            break
                        }
                    }
                    if skip
                        continue
                    s := "new:" exe ":" cls ":" title
                case 0x800C:
                    if (h != fgNow)
                        continue
                    s := "title:" title
            }
            if (s == "" || seen.Has(s))
                continue
            seen[s] := true
            out.Push(s)
        }
        return out
    }

    ; ------------------------------------------------------------------------
    ; Сборка json
    ; ------------------------------------------------------------------------
    static _Build(tr) {
        endId := UdpApiTrace._FgId(tr)
        obj := {lvl: tr.level, ran: tr.ran, ms: A_TickCount - tr.t0, win0: tr.startWin, win1: endId}
        if (tr.startWin != endId)
            obj.changed := 1
        if (DllCall("GetClipboardSequenceNumber", "UInt") != tr.clip0)
            obj.clip := 1
        try {
            pt := Buffer(8, 0)
            DllCall("GetCursorPos", "Ptr", pt)
            obj.cur := [NumGet(pt, 0, "Int"), NumGet(pt, 4, "Int")]
            h := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")
            if h {
                uid := UdpApiTrace._WinId(tr, h)
                if uid
                    obj.under := uid
            }
        }
        if (tr.warns.Length)
            obj.warns := tr.warns
        obj.wins := tr.wins
        if (tr.level < 2)
            return UdpApiJson.Encode(obj)
        keepFirst := tr.steps.Length
        keepLast := tr.tail.Length
        Loop {
            all := []
            Loop keepFirst
                all.Push(tr.steps[A_Index])
            skipped := tr.steps.Length + tr.tail.Length + tr.dropped - keepFirst - keepLast
            Loop keepLast
                all.Push(tr.tail[tr.tail.Length - keepLast + A_Index])
            obj.steps := all
            if (skipped > 0)
                obj.omitted := skipped
            json := UdpApiJson.Encode(obj)
            if (StrLen(json) <= UdpApiTrace.MaxBytes || (keepFirst + keepLast) <= 4)
                return json
            keepFirst := keepFirst * 2 // 3
            keepLast := keepLast * 2 // 3
            if (keepFirst + keepLast < 4)
                keepFirst := 4
        }
    }
}
