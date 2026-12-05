; ============================================================================
;  UdpApiSubscriptions.ahk — подписка на смену активного приложения (exe)
;
;  subscribe|context                    все переключения
;  subscribe|context|<exe>              вход в <exe>            (то же, что |enter)
;  subscribe|context|<exe>|enter        активным стало <exe>
;  subscribe|context|<exe>|leave        активным перестало быть <exe>
;  subscribe|context|<exe>|any          и вход, и выход
;  unsubscribe|context[|<exe>[|режим]]  те же параметры, что у subscribe
;
;  Событие: EVENT|context_changed|{"seq":N,"from":"a.exe","to":"b.exe","initial":0}
;  Подписки хранятся в объекте сессии (sess.subs): умирает сессия — умирают подписки.
;  Источник: хук смены активного окна (SetWinEventHook), без опроса. Пока подписок
;  нет, хук не установлен.
; ============================================================================
class UdpApiSubscriptions {
    static Hook := 0
    static Callback := 0
    static LastCtx := ""
    static TickFn := 0

    ; ------------------------------------------------------------------------
    ; subscribe / unsubscribe
    ; ------------------------------------------------------------------------
    static Handle(client, args, requestId, sock, addr, subscribe) {
        parts := StrSplit(args, "|")
        topic := StrLower(Trim(parts[1]))
        if (topic != "context") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|unknown_event|Unknown event type: " topic " (supported: context)")
            return
        }
        if !UdpApiCommands._Require(client, "subscribe_context", requestId, sock, addr)
            return

        exe := (parts.Length >= 2) ? StrLower(Trim(parts[2])) : ""
        mode := (parts.Length >= 3) ? StrLower(Trim(parts[3])) : ""
        if (exe == "") {
            if (mode != "") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|mode needs an exe: subscribe|context|exe|enter/leave/any")
                return
            }
            mode := "all"
        } else {
            if (mode == "")
                mode := "enter"
            if (mode != "enter" && mode != "leave" && mode != "any") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|mode must be enter, leave or any")
                return
            }
        }

        sess := UdpApi._FindSessionByName(client.name)
        if (sess == "") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|no_session|Session not found")
            return
        }
        if !sess.HasOwnProp("subs")
            sess.subs := []

        key := exe "|" mode
        found := 0
        for i, s in sess.subs {
            if (s.key == key) {
                found := i
                break
            }
        }

        if !subscribe {
            if (found == 0) {
                UdpApi._Send(sock, addr, "ERR|" requestId "|not_subscribed|No such subscription")
                return
            }
            sess.subs.RemoveAt(found)
            UdpApi._Send(sock, addr, "OK|" requestId "|unsubscribed|context|" exe "|" mode)
            UdpApiLogs.LogRequest(client.name, "UNSUBSCRIBE: context " key, "OK")
            return
        }

        if (found != 0) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|already_subscribed|Already subscribed")
            return
        }
        maxSubs := UdpApiServerSettings.GetInt("MaxSubscriptionsPerClient", 10)
        if (maxSubs > 0 && sess.subs.Length >= maxSubs) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|subscription_limit|max_subscriptions=" maxSubs)
            return
        }

        ; Сначала ставим хук и сверяем текущее состояние, чтобы новая подписка
        ; не получила «смену», случившуюся до неё.
        UdpApiSubscriptions._EnsureHook()
        UdpApiSubscriptions._Evaluate()

        sub := {key: key, exe: exe, mode: mode, seq: 0}
        sess.subs.Push(sub)
        UdpApi._Send(sock, addr, "OK|" requestId "|subscribed|context|" exe "|" mode)
        UdpApiLogs.LogRequest(client.name, "SUBSCRIBE: context " key, "OK")

        ; Текущее состояние: сразу после подписки (для enter/any/all, если оно подходит).
        cur := UdpApiSubscriptions.LastCtx
        if (mode == "all" || ((mode == "enter" || mode == "any") && cur == exe))
            UdpApiSubscriptions._Emit(sess, sub, "", cur, 1)
    }

    ; ------------------------------------------------------------------------
    ; Хук
    ; ------------------------------------------------------------------------
    static _EnsureHook() {
        if (UdpApiSubscriptions.Hook != 0)
            return
        UdpApiSubscriptions.LastCtx := UdpApiPermissions.GetActiveContext()
        UdpApiSubscriptions.TickFn := ObjBindMethod(UdpApiSubscriptions, "_Tick")
        cb := CallbackCreate((hHook, event, hwnd, idObj, idChild, thread, time) => UdpApiSubscriptions._OnWinEvent(), , 7)
        ; EVENT_SYSTEM_FOREGROUND = 3, WINEVENT_OUTOFCONTEXT = 0
        h := DllCall("SetWinEventHook", "UInt", 3, "UInt", 3, "Ptr", 0, "Ptr", cb, "UInt", 0, "UInt", 0, "UInt", 0, "Ptr")
        if (h == 0) {
            CallbackFree(cb)
            Logger.Error("UdpApiSubscriptions", "SetWinEventHook failed")
            return
        }
        UdpApiSubscriptions.Callback := cb
        UdpApiSubscriptions.Hook := h
    }

    static _OnWinEvent() {
        ; Внутри хука ничего не считаем: только (пере)запускаем таймер сглаживания,
        ; чтобы промежуточные окна при Alt+Tab не давали лишних событий.
        ms := UdpApiServerSettings.GetInt("ContextDebounceMs", 150)
        if (ms < 1)
            ms := 1
        try SetTimer(UdpApiSubscriptions.TickFn, -ms)
    }

    static _Tick() {
        UdpApiSubscriptions._Evaluate()
        UdpApiSubscriptions._MaybeUnhook()
    }

    static _Evaluate() {
        cur := UdpApiPermissions.GetActiveContext()
        prev := UdpApiSubscriptions.LastCtx
        if (cur == prev)
            return
        UdpApiSubscriptions.LastCtx := cur
        for hash, sess in UdpApi.Sessions {
            if !sess.HasOwnProp("subs")
                continue
            for sub in sess.subs {
                hit := false
                if (sub.mode == "all")
                    hit := true
                else if (sub.mode == "enter")
                    hit := (cur == sub.exe)
                else if (sub.mode == "leave")
                    hit := (prev == sub.exe)
                else if (sub.mode == "any")
                    hit := (cur == sub.exe || prev == sub.exe)
                if hit
                    UdpApiSubscriptions._Emit(sess, sub, prev, cur, 0)
            }
        }
    }

    static _Emit(sess, sub, fromCtx, toCtx, initial) {
        sub.seq++
        ev := Map("seq", sub.seq, "from", fromCtx, "to", toCtx, "initial", initial)
        ; Напрямую в сеть: UdpApi._Send запоминает LastResponse для дедупликации,
        ; а событие не должно подменять ответ на запрос.
        UdpApiNet.Send(sess.sock, sess.addr, "EVENT|context_changed|" UdpApiJson.Encode(ev))
    }

    static _MaybeUnhook() {
        if (UdpApiSubscriptions.Hook == 0)
            return
        for hash, sess in UdpApi.Sessions {
            if sess.HasOwnProp("subs") && sess.subs.Length > 0
                return
        }
        UdpApiSubscriptions.Reset()
    }

    ; Снять хук и забыть состояние (вызывается и при блокировке сервера).
    static Reset() {
        if (UdpApiSubscriptions.TickFn != 0)
            try SetTimer(UdpApiSubscriptions.TickFn, 0)
        if (UdpApiSubscriptions.Hook != 0) {
            DllCall("UnhookWinEvent", "Ptr", UdpApiSubscriptions.Hook)
            UdpApiSubscriptions.Hook := 0
        }
        if (UdpApiSubscriptions.Callback != 0) {
            CallbackFree(UdpApiSubscriptions.Callback)
            UdpApiSubscriptions.Callback := 0
        }
        UdpApiSubscriptions.LastCtx := ""
    }
}
