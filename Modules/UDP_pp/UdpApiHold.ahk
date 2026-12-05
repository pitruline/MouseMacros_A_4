; ============================================================================
;  UdpApiHold.ahk — зажатые клавиши и кнопки мыши живут между UDP-макросами
;
;  Ядро (MacroEngine.ExecuteAndRelease) отпускает всё зажатое в конце каждого
;  макроса. Для UDP макрос выполняется без этого отпускания, а зажатое
;  запоминается в сессии клиента (sess.hold):
;    keys  — клавиши из (клавиша)down, имя -> A_TickCount момента зажатия;
;    mouse — кнопки, зажатые через Mouse(x,y,кнопка,down): до макроса были
;            отпущены, после макроса нажаты.
;
;  Держать дольше одного макроса можно только с правом hold_keys. Без него
;  в конце макроса отпускается всё, что он зажал (как раньше в ядре; кнопки
;  Mouse(...,down) теперь тоже).
;
;  Пока что-то зажато, к каждому ответу клиенту добавляется последняя строка
;      @held=Ctrl:12s,LButton:3s
;  Если сервер отпустил что-то сам, клиент получает
;      EVENT|hold_released|{"keys":["LButton"],"reason":"timeout"}
;
;  Сервер отпускает всё сам:
;    - через MaxHoldMs (по умолчанию 3 мин, 0 = без лимита)        timeout
;    - по триггеру слоя / «Остановить все макросы» / перезапуску     user_stop
;    - по команде stop этого клиента                                  stop
;    - если макрос прерван (ошибка, тайм-аут, остановка)             macro_stopped
;    - при новом AUTH, истечении сессии, блокировке сервера, выходе
; ============================================================================
class UdpApiHold {
    static MouseButtons := ["LButton", "RButton", "MButton", "XButton1", "XButton2"]
    static TimerFn := 0
    static HooksInstalled := false

    ; ------------------------------------------------------------------------
    ; Выполнение макроса
    ; ------------------------------------------------------------------------

    ; Перед макросом: подставить ранее зажатое клиентом и снять состояние мыши.
    static Prepare(client, st) {
        UdpApiHold._InstallHooks()
        sess := UdpApi._FindSessionByName(client.name)
        keys := []
        if (sess != "") {
            for k in UdpApiHold._Get(sess).keys
                keys.Push(k)
        }
        st.macroHeldKeys := keys
        snap := Map()
        for b in UdpApiHold.MouseButtons
            snap[b] := UdpApiHold._IsDown(b)
        st.udpMouseBefore := snap
        st.udpSess := sess
    }

    ; Аналог MacroEngine.ExecuteAndRelease без отпускания в конце.
    ; state.done = true по завершении, state.error = текст исключения.
    static RunMacro(macroText, st, state) {
        mid := 0
        try mid := OverlayBridge.MacroStart("UDP_API", macroText)
        try st.bridgeMacroId := mid
        res := "ok"
        try {
            MacroEngine.Execute(macroText, st, "UDP_API")
            if st.forceStop
                res := "stopped"
        } catch as e {
            res := "error: " e.Message
            state.error := e.Message
        } finally {
            try OverlayBridge.MacroEnd(mid, "UDP_API", res)
            state.done := true
        }
    }

    ; После макроса: запомнить, что осталось зажатым, или отпустить.
    ; abnormal = макрос не дошёл до конца (ошибка, тайм-аут, forceStop).
    static Finish(client, st, abnormal) {
        now := A_TickCount
        newKeys := st.HasOwnProp("macroHeldKeys") ? st.macroHeldKeys : []
        st.macroHeldKeys := []
        before := st.HasOwnProp("udpMouseBefore") ? st.udpMouseBefore : Map()
        sess := st.HasOwnProp("udpSess") ? st.udpSess : ""

        if (sess == "" || !UdpApiHold._IsLive(sess)) {
            ; Сессии уже нет (новый AUTH, истекла, блокировка): отпускаем всё, что нажал макрос.
            UdpApiHold._UpKeys(newKeys)
            for b in UdpApiHold.MouseButtons {
                if (before.Has(b) && !before[b] && UdpApiHold._IsDown(b))
                    UdpApiHold._UpMouse(b)
            }
            return
        }

        h := UdpApiHold._Get(sess)
        nk := Map()
        for k in newKeys
            nk[k] := h.keys.Has(k) ? h.keys[k] : now
        h.keys := nk

        for b in UdpApiHold.MouseButtons {
            if UdpApiHold._HasName(nk, b)        ; (LButton)down уже учтён как клавиша
                continue
            down := UdpApiHold._IsDown(b)
            if h.mouse.Has(b) {
                if !down
                    h.mouse.Delete(b)
            } else if (down && before.Has(b) && !before[b]) {
                h.mouse[b] := now
            }
        }

        if abnormal {
            UdpApiHold.ReleaseSession(sess, "macro_stopped")
            return
        }
        if !UdpApiClients.HasPermission(client, "hold_keys") {
            ; Без hold_keys зажатое живёт только внутри макроса — тихо отпускаем.
            UdpApiHold.ReleaseSession(sess, "")
            return
        }
        if (UdpApiHold.Count(sess) > 0)
            UdpApiHold._EnsureTimer()
    }

    ; ------------------------------------------------------------------------
    ; Команды
    ; ------------------------------------------------------------------------

    ; GET|held
    static HandleGet(client, requestId, sock, addr) {
        sess := UdpApi._FindSessionByName(client.name)
        items := []
        if (sess != "") {
            now := A_TickCount
            h := UdpApiHold._Get(sess)
            for k, t in h.keys
                items.Push(Map("key", k, "kind", "key", "sec", (now - t) // 1000))
            for b, t in h.mouse
                items.Push(Map("key", b, "kind", "mouse", "sec", (now - t) // 1000))
        }
        res := Map("held", items, "max_hold_ms", UdpApiServerSettings.GetInt("MaxHoldMs", 180000))
        UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(res))
    }

    ; RELEASE|all  или  RELEASE|<клавиша>  (без права: отпустить всегда безопасно)
    static HandleRelease(client, args, requestId, sock, addr) {
        what := Trim(args)
        sess := UdpApi._FindSessionByName(client.name)
        if (sess == "") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|no_session|Session not found")
            return
        }
        if (what == "") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|release|all or release|<key>")
            return
        }
        if (StrLower(what) == "all") {
            names := UdpApiHold.ReleaseSession(sess, "")
            UdpApi._Send(sock, addr, "OK|" requestId "|released|" StrJoin(names, ","))
            if (names.Length > 0)
                UdpApiLogs.LogRequest(client.name, "RELEASE: all", "OK")
            return
        }
        name := UdpApiHold._ReleaseOne(sess, what)
        if (name == "") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|not_held|" what " is not held")
            return
        }
        UdpApi._Send(sock, addr, "OK|" requestId "|released|" name)
        UdpApiLogs.LogRequest(client.name, "RELEASE: " name, "OK")
    }

    ; ------------------------------------------------------------------------
    ; Отпускание
    ; ------------------------------------------------------------------------

    ; Отпустить всё зажатое сессией (и то, что успел зажать её текущий макрос).
    ; reason = "" — без события клиенту. Возвращает массив отпущенных имён.
    static ReleaseSession(sess, reason) {
        names := []
        h := UdpApiHold._Get(sess)
        keys := []
        for k in h.keys
            keys.Push(k)
        st := UdpApiHold._RunningSt(sess.client.name)
        if (st != "" && st.HasOwnProp("macroHeldKeys")) {
            for k in st.macroHeldKeys {
                if !UdpApiHold._InArray(keys, k)
                    keys.Push(k)
            }
            st.macroHeldKeys := []
        }
        UdpApiHold._UpKeys(keys)
        for k in keys
            names.Push(k)
        btns := []
        for b in h.mouse
            btns.Push(b)
        for b in btns {
            UdpApiHold._UpMouse(b)
            names.Push(b)
        }
        h.keys := Map()
        h.mouse := Map()
        if (names.Length == 0)
            return names
        if (reason != "") {
            try UdpApiLogs.LogRequest(sess.client.name, "HOLD_RELEASED: " StrJoin(names, ",") " (" reason ")", "OK")
            ; Событие — только клиентам с hold_keys: остальные удержанием не пользуются и его не ждут.
            if UdpApiClients.HasPermission(sess.client, "hold_keys")
                UdpApiHold._Notify(sess, names, reason)
        }
        return names
    }

    static ReleaseAll(reason) {
        for hash, sess in UdpApi.Sessions
            UdpApiHold.ReleaseSession(sess, reason)
    }

    ; Одна клавиша/кнопка по имени (без учёта регистра). Возвращает имя или "".
    static _ReleaseOne(sess, what) {
        h := UdpApiHold._Get(sess)
        low := StrLower(what)
        for k in h.keys {
            if (StrLower(k) == low) {
                UdpApiHold._UpKeys([k])
                h.keys.Delete(k)
                UdpApiHold._DropFromRunning(sess.client.name, k)
                return k
            }
        }
        for b in h.mouse {
            if (StrLower(b) == low) {
                UdpApiHold._UpMouse(b)
                h.mouse.Delete(b)
                return b
            }
        }
        return ""
    }

    ; ------------------------------------------------------------------------
    ; Напоминание в ответах
    ; ------------------------------------------------------------------------

    ; Хвост для ответа на адрес addr: "`n@held=..." или "".
    static Trailer(addr) {
        try {
            target := UdpApiNet.AddrToString(addr)
            for hash, sess in UdpApi.Sessions {
                if (UdpApiHold.Count(sess) == 0)
                    continue
                if (UdpApiNet.AddrToString(sess.addr) == target)
                    return "`n@held=" UdpApiHold.Describe(sess)
            }
        }
        return ""
    }

    static Describe(sess) {
        now := A_TickCount
        out := ""
        h := UdpApiHold._Get(sess)
        for k, t in h.keys
            out .= (out != "" ? "," : "") k ":" ((now - t) // 1000) "s"
        for b, t in h.mouse
            out .= (out != "" ? "," : "") b ":" ((now - t) // 1000) "s"
        return out
    }

    static Count(sess) {
        if !sess.HasOwnProp("hold")
            return 0
        return sess.hold.keys.Count + sess.hold.mouse.Count
    }

    ; ------------------------------------------------------------------------
    ; Лимит удержания
    ; ------------------------------------------------------------------------
    static _EnsureTimer() {
        if (UdpApiHold.TimerFn != 0)
            return
        UdpApiHold.TimerFn := ObjBindMethod(UdpApiHold, "_Tick")
        SetTimer(UdpApiHold.TimerFn, 1000)
    }

    static _Tick() {
        maxMs := UdpApiServerSettings.GetInt("MaxHoldMs", 180000)
        now := A_TickCount
        any := false
        for hash, sess in UdpApi.Sessions {
            if (UdpApiHold.Count(sess) == 0)
                continue
            ; Пока идёт макрос этого клиента, его зажатое меняется — не трогаем.
            if (UdpApiHold._RunningSt(sess.client.name) != "") {
                any := true
                continue
            }
            if (maxMs > 0) {
                h := sess.hold
                expiredKeys := []
                for k, t in h.keys
                    if (now - t >= maxMs)
                        expiredKeys.Push(k)
                expiredBtns := []
                for b, t in h.mouse
                    if (now - t >= maxMs)
                        expiredBtns.Push(b)
                names := []
                if (expiredKeys.Length > 0) {
                    UdpApiHold._UpKeys(expiredKeys)
                    for k in expiredKeys {
                        h.keys.Delete(k)
                        names.Push(k)
                    }
                }
                for b in expiredBtns {
                    UdpApiHold._UpMouse(b)
                    h.mouse.Delete(b)
                    names.Push(b)
                }
                if (names.Length > 0) {
                    try UdpApiLogs.LogRequest(sess.client.name, "HOLD_RELEASED: " StrJoin(names, ",") " (timeout)", "OK")
                    UdpApiHold._Notify(sess, names, "timeout")
                }
            }
            if (UdpApiHold.Count(sess) > 0)
                any := true
        }
        if !any {
            SetTimer(UdpApiHold.TimerFn, 0)
            UdpApiHold.TimerFn := 0
        }
    }

    ; ------------------------------------------------------------------------
    ; Триггер слоя и выход из программы
    ; ------------------------------------------------------------------------
    static _InstallHooks() {
        if UdpApiHold.HooksInstalled
            return
        UdpApiHold.HooksInstalled := true
        OnExit(ObjBindMethod(UdpApiHold, "_OnExit"))
        ; Триггер слоя (la, lb…), пункт трея «Остановить все макросы» и перезапуск
        ; вызывают InputRouter.StopAllRunningMacros(). Встраиваемся в него, не меняя ядро.
        if IsSet(InputRouter) {
            try {
                orig := InputRouter.GetMethod("StopAllRunningMacros")
                InputRouter.DefineProp("StopAllRunningMacros", {
                    Call: (self, params*) => UdpApiHold._OnUserStop(orig, self, params*)
                })
            } catch as e {
                Logger.Error("UdpApiHold", "Не удалось встроиться в StopAllRunningMacros: " e.Message)
            }
        }
    }

    static _OnUserStop(orig, self, params*) {
        try {
            UdpApi.StopCurrentMacro()
            UdpApiHold.ReleaseAll("user_stop")
        }
        return orig(self, params*)
    }

    static _OnExit(*) {
        try UdpApiHold.ReleaseAll("")
        return 0     ; не мешаем выходу
    }

    ; ------------------------------------------------------------------------
    ; Служебное
    ; ------------------------------------------------------------------------
    static _Get(sess) {
        if !sess.HasOwnProp("hold")
            sess.hold := {keys: Map(), mouse: Map()}
        return sess.hold
    }

    static _IsLive(sess) {
        for hash, s in UdpApi.Sessions {
            if (s == sess)
                return true
        }
        return false
    }

    ; st текущего макроса клиента или "".
    static _RunningSt(clientName) {
        cur := UdpApi.QueueCurrent
        if (cur == "")
            return ""
        try {
            if (cur.client.name == clientName)
                return cur.st
        }
        return ""
    }

    static _DropFromRunning(clientName, key) {
        st := UdpApiHold._RunningSt(clientName)
        if (st == "" || !st.HasOwnProp("macroHeldKeys"))
            return
        rest := []
        for k in st.macroHeldKeys {
            if (k != key)
                rest.Push(k)
        }
        st.macroHeldKeys := rest
    }

    static _Notify(sess, names, reason) {
        ev := Map("keys", names, "reason", reason)
        try UdpApiNet.Send(sess.sock, sess.addr, "EVENT|hold_released|" UdpApiJson.Encode(ev))
    }

    static _UpKeys(keys) {
        if (keys.Length == 0)
            return
        try MacroEngine.ReleaseAllMacroHeld({macroHeldKeys: keys})
    }

    static _UpMouse(btn) {
        try MouseClickAction._ClickButton(KeySender.MouseClickName(btn), "up")
    }

    static _IsDown(btn) {
        try return GetKeyState(btn) ? true : false
        return false
    }

    static _HasName(m, name) {
        low := StrLower(name)
        for k in m {
            if (StrLower(k) == low)
                return true
        }
        return false
    }

    static _InArray(arr, v) {
        for x in arr {
            if (x == v)
                return true
        }
        return false
    }
}
