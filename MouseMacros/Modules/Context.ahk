#Warn All, Off
; ============================================================================
;  Context.ahk
; ============================================================================

class UdpContext {
    static Sockets := Map()
    static Values := Map()
    static SocketToPort := Map()
    static MsgId := 0x8001
    static _wsaStarted := false
    static _msgRegistered := false
    static _callback := 0

    static Start(port) {
        if UdpContext.Sockets.Has(port)
            return

        if !UdpContext._wsaStarted {
            wsaData := Buffer(512, 0)
            if DllCall("ws2_32\WSAStartup", "UShort", 0x0202, "Ptr", wsaData) != 0 {
                UiDialog.MsgBox("WSAStartup не удался — UDP-контекст недоступен.", "MouseMacros", "Iconx")
                return
            }
            UdpContext._wsaStarted := true
        }

        sock := DllCall("ws2_32\socket", "Int", 2, "Int", 2, "Int", 17, "Ptr")
        if (sock = -1 || sock = 0) {
            UiDialog.MsgBox("Не удалось создать UDP-сокет на порту " port, "MouseMacros", "Iconx")
            return
        }

        sockaddr := Buffer(16, 0)
        NumPut("UShort", 2, sockaddr, 0)
        NumPut("UShort", DllCall("ws2_32\htons", "UShort", port, "UShort"), sockaddr, 2)
        NumPut("UInt", 0x0100007F, sockaddr, 4)

        if (DllCall("ws2_32\bind", "Ptr", sock, "Ptr", sockaddr, "Int", 16) = -1) {
            UiDialog.MsgBox("Не удалось привязаться к 127.0.0.1:" port " (порт занят?)", "MouseMacros", "Iconx")
            DllCall("ws2_32\closesocket", "Ptr", sock)
            return
        }

        if (DllCall("ws2_32\WSAAsyncSelect", "Ptr", sock, "Ptr", A_ScriptHwnd, "UInt", UdpContext.MsgId, "Int", 1) = -1) {
            UiDialog.MsgBox("WSAAsyncSelect не удался для порта " port, "MouseMacros", "Iconx")
            DllCall("ws2_32\closesocket", "Ptr", sock)
            return
        }

        UdpContext.Sockets[port] := sock
        UdpContext.Values[port] := ""
        UdpContext.SocketToPort[sock] := port

        if !UdpContext._msgRegistered {
            UdpContext._callback := (wParam, lParam, msg, hwnd) => UdpContext._OnData(wParam, lParam, msg, hwnd)
            OnMessage(UdpContext.MsgId, UdpContext._callback)
            UdpContext._msgRegistered := true
        }
    }

    static _OnData(wParam, lParam, msg, hwnd) {
        sock := wParam
        if !UdpContext.SocketToPort.Has(sock)
            return

        port := UdpContext.SocketToPort[sock]
        buf := Buffer(1024, 0)

        Loop {
            n := DllCall("ws2_32\recvfrom", "Ptr", sock, "Ptr", buf, "Int", 1024, "Int", 0, "Ptr", 0, "Ptr", 0, "Int")
            if (n <= 0)
                break
            UdpContext.Values[port] := StrGet(buf, n, "UTF-8")
        }
    }

    static Get(port) => UdpContext.Values.Has(port) ? UdpContext.Values[port] : ""

    static Shutdown() {
        for port, sock in UdpContext.Sockets
            DllCall("ws2_32\closesocket", "Ptr", sock)

        if UdpContext._wsaStarted
            DllCall("ws2_32\WSACleanup")
    }
}

class UrlContext {
    static _cache := Map()

    static AllowedBrowserClasses := [
        "MozillaWindowClass",
        "Chrome_WidgetWin_1",
        "Chrome_WidgetWin_2"
    ]

    static DialogClasses := [
        "#32770",
        "MozillaDialogClass",
        "CabinetWClass",
        "WTL_Dialog",
        "WTL_DialogWindow"
    ]

    static Get(exeKey) {
        hwnd := WinExist("A")
        if !hwnd
            return ""

        if !UrlContext.IsSafeForUrlContext(hwnd, exeKey)
            return ""

        cached := UrlContext._cache.Has(exeKey) ? UrlContext._cache[exeKey] : ""

        if (cached != "" && cached.hwnd == hwnd) {
            browser := cached.browser
        } else {
            try {
                browser := UIA_Browser("ahk_id " hwnd)
            } catch {
                UrlContext._cache.Delete(exeKey)
                return ""
            }
            UrlContext._cache[exeKey] := {hwnd: hwnd, browser: browser}
        }

        try {
            url := browser.GetCurrentURL(false)
            if (url == "") {
                UrlContext._cache.Delete(exeKey)
                return ""
            }
            return url
        } catch {
            UrlContext._cache.Delete(exeKey)
            return ""
        }
    }

    static ExtractDomain(url) {
        if (url == "")
            return ""

        if RegExMatch(url, "i)^[a-z]+:\/\/([^\/]+)", &m)
            return StrLower(m[1])

        return StrLower(url)
    }

    static IsSafeForUrlContext(hwnd, exeKey) {
        cls := ""
        try cls := WinGetClass("ahk_id " hwnd)
        catch
            return false

        if (cls == "")
            return false

        if UrlContext.IsDialogClass(cls)
            return false

        if !UrlContext.IsAllowedBrowserClass(cls)
            return false

        if UrlContext.BrowserHasVisibleDialog(exeKey)
            return false

        return true
    }

    static IsDialogClass(cls) {
        for dlgCls in UrlContext.DialogClasses {
            if (cls == dlgCls)
                return true
        }

        if RegExMatch(cls, "i)dialog")
            return true

        return false
    }

    static IsAllowedBrowserClass(cls) {
        for allowedCls in UrlContext.AllowedBrowserClasses {
            if (cls == allowedCls)
                return true
        }
        return false
    }

    static BrowserHasVisibleDialog(exeName) {
        if (exeName == "")
            return false

        WS_VISIBLE := 0x10000000

        try {
            hwnds := WinGetList("ahk_exe " exeName)
        } catch {
            return false
        }

        for hwnd in hwnds {
            cls := ""
            style := 0

            try cls := WinGetClass("ahk_id " hwnd)
            catch
                continue

            if !UrlContext.IsDialogClass(cls)
                continue

            try style := WinGetStyle("ahk_id " hwnd)
            catch
                continue

            if (style & WS_VISIBLE)
                return true
        }

        return false
    }
}

class ContextResolver {
    static _KeyUpGuardCache := {hwnd: 0, value: -1}

    ; Все подпрофили exe, чей match входит в текущую контекстную строку.
    static FindMatchingSubProfileEntries(exeKey) {
        result := []
        if !ProfileStore.SubProfiles.Has(exeKey) || !Config.ContextRules.Has(exeKey)
            return result
        ctx := ContextResolver._GetContextString(exeKey, Config.ContextRules[exeKey])
        if (ctx == "")
            return result
        ctxLower := StrLower(ctx)
        for entry in ProfileStore.SubProfiles[exeKey] {
            if InStr(ctxLower, entry.match)
                result.Push(entry)
        }
        return result
    }

    ; Первый подходящий подпрофиль или "".
    static FindMatchingSubProfileEntry(exeKey) {
        entries := ContextResolver.FindMatchingSubProfileEntries(exeKey)
        return entries.Length ? entries[1] : ""
    }

    static FindMatchingSubProfile(exeKey) {
        entry := ContextResolver.FindMatchingSubProfileEntry(exeKey)
        return IsObject(entry) ? entry.profile : ""
    }

    static GetCurrentOptions() {
        activeExe := ""
        try activeExe := WinGetProcessName("A")

        exeKey := StrLower(activeExe)
        subEntry := ContextResolver.FindMatchingSubProfileEntry(exeKey)
        subKey := IsObject(subEntry) ? subEntry.sectionKey : ""

        return ProfileStore.GetEffectiveOptions(exeKey, subKey)
    }
    
    ; Возвращает эффективный KeyUpGuard:
    ; подпрофиль → профиль → глобальный [Settings].
    ; Кэш по hwnd активного окна, чтобы не дёргать GetCurrentOptions
    ; на каждый up (для url-контекста это дорого).
    static GetEffectiveKeyUpGuard() {
        hwnd := WinExist("A")
        if (ContextResolver._KeyUpGuardCache.hwnd == hwnd && ContextResolver._KeyUpGuardCache.value >= 0)
            return ContextResolver._KeyUpGuardCache.value
        val := Timing.KEY_UP_GUARD_MS
        try {
            options := ContextResolver.GetCurrentOptions()
            if (options.KeyUpGuard != "")
                val := options.KeyUpGuard
        }
        ContextResolver._KeyUpGuardCache := {hwnd: hwnd, value: val}
        return val
    }

    static IsDefaultDisabledForCurrentInput() {
        options := ContextResolver.GetCurrentOptions()
        policy := options.NoDefault

        if policy.all
            return true

        if !Layers.AnyActive()
            return policy.noLayer

        for letter in Layers.TriggersList {
            state := Layers.States[letter]
            if (state.level > 0) {
                suffix := Layers.SuffixFor(letter, state.level)
                if !ProfileStore.IsPolicyDisabledForSuffix(policy, suffix)
                    return false
            }
        }

        return true
    }

    static _GetContextString(exeKey, rule) {
        if (rule.type == "url")
            return UrlContext.ExtractDomain(UrlContext.Get(exeKey))

        if (rule.type == "udp")
            return UdpContext.Get(rule.port)

        if (rule.type == "class") {
            cls := ""
            try cls := WinGetClass("A")
            return cls
        }

        return ""
    }
}

class TargetResolver {
    static Resolve(buttonName) {
        profile := ProfileStore.GetActive()
        activeExe := ""
        try activeExe := WinGetProcessName("A")
        activeExeKey := StrLower(activeExe)
        subEntries := ContextResolver.FindMatchingSubProfileEntries(activeExeKey)
        ; Для опций используем первый совпавший подпрофиль (как раньше)
        firstEntry := (subEntries.Length > 0) ? subEntries[1] : ""
        options := ProfileStore.GetEffectiveOptions(activeExeKey, IsObject(firstEntry) ? firstEntry.sectionKey : "")
        noDefaultPolicy := options.NoDefault
        defProfile := ProfileStore.GetDefault()
        layerActive := false
        for letter in Layers.TriggersList {
            state := Layers.States[letter]
            if (state.level > 0) {
                layerActive := true
                lvl := state.level
                suffix := Layers.SuffixFor(letter, lvl)
                fnKey := buttonName . suffix
                ; Перебираем все совпавшие подпрофили
                for subEntry in subEntries {
                    if (subEntry.profile.Has(fnKey))
                        return {value: ActionCycler.Resolve(subEntry.profile[fnKey], fnKey, activeExeKey), letter: letter, lvl: lvl}
                }
                if profile.Has(fnKey)
                    return {value: ActionCycler.Resolve(profile[fnKey], fnKey, activeExeKey), letter: letter, lvl: lvl}
                if !ProfileStore.IsPolicyDisabledForSuffix(noDefaultPolicy, suffix) {
                    if defProfile.Has(fnKey)
                        return {value: ActionCycler.Resolve(defProfile[fnKey], fnKey, activeExeKey), letter: letter, lvl: lvl}
                }
            }
        }
        if layerActive
            return {value: "", letter: "", lvl: 0}
        ; Перебираем все совпавшие подпрофили
        for subEntry in subEntries {
            if (subEntry.profile.Has(buttonName))
                return {value: ActionCycler.Resolve(subEntry.profile[buttonName], buttonName, activeExeKey), letter: "", lvl: 0}
        }
        if profile.Has(buttonName)
            return {value: ActionCycler.Resolve(profile[buttonName], buttonName, activeExeKey), letter: "", lvl: 0}
        if !ProfileStore.IsPolicyDisabledForSuffix(noDefaultPolicy, "") {
            if defProfile.Has(buttonName)
                return {value: ActionCycler.Resolve(defProfile[buttonName], buttonName, activeExeKey), letter: "", lvl: 0}
        }
        return {value: "", letter: "", lvl: 0}
    }

    static BuildHeldModifierPrefix() {
        p := ""

        if GetKeyState("Ctrl")
            p .= "Ctrl+"
        if GetKeyState("Alt")
            p .= "Alt+"
        if GetKeyState("Shift")
            p .= "Shift+"
        if (GetKeyState("LWin") || GetKeyState("RWin"))
            p .= "Win+"

        return p
    }

    static ParseSpec(raw) {
        raw := Trim(raw)

        if (raw == "")
            return {mode: Mode.Click, value: ""}

        if (IsSet(ConditionalMacroSpec) && ConditionalMacroSpec.LooksLikeConditional(raw))
            return {mode: Mode.ConditionalMacro, value: raw}

        if RegExMatch(raw, "^__TXT_(\d+)__$", &m)
            return {mode: Mode.TypeText, value: MacroTexts.Get(Integer(m[1]))}

        if InStr(raw, "__TXT_")
            return {mode: Mode.Macro, value: raw}

        if (StrLen(raw) >= 3 && SubStr(raw, 1, 1) == "'") {
            closePos := InStr(raw, "'", , 2)
            if (closePos > 0) {
                inner := Trim(SubStr(raw, 2, closePos - 2))
                suffix := Trim(SubStr(raw, closePos + 1))
                runMode := ""
                ; суффикс: 'путь' 1  или  'путь', 1  (0 = от пользователя, 1 = от администратора)
                if RegExMatch(suffix, "^,?\s*([01])$", &sm)
                    runMode := (sm[1] == "1") ? "admin" : "user"
                return {mode: Mode.FileRun, value: inner, runMode: runMode}
            }
        }

        if MouseClickSpec.IsSingleMouseCommand(raw)
            return {mode: Mode.MouseClick, value: raw}

        isMacro := false
        isLoneComma := (raw == "," || raw == "(,)")

        if isLoneComma {
        } else if InStr(raw, ",")
            isMacro := true
        else if RegExMatch(raw, "i)^\(.*\s+\d+\)")
            isMacro := true
        else if RegExMatch(raw, "i)\[[0-9]+\]\s*$")
            isMacro := true
        else if RegExMatch(raw, "i)\s+\d+\s*\[\d+\]")
            isMacro := true
        else if RegExMatch(raw, "i)\s*\[\d+\]\s*\d*")
            isMacro := true

        if isMacro
            return {mode: Mode.Macro, value: raw}

        if (SubStr(raw, 1, 1) == "(" && SubStr(raw, -1) == ")") {
            inner := Trim(SubStr(raw, 2, StrLen(raw) - 2))
            return {mode: Mode.Hold, value: inner}
        }

        return {mode: Mode.Click, value: raw}
    }
}