; ============================================================================
;  UdpApiCore.ahk — ядро UDP API
;  Сокеты, AUTH/SESS, сессии, rate limit, очередь
; ============================================================================
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiJson.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiPath.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiNet.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiServerSettings.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiCrypto.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiClients.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiPermissions.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiSystemInfo.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiWinApi.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiWinExt.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiCommands.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiLogs.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiKeyDialog.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiGui.ahk
; Без *i: если файла нет, AutoHotkey скажет об этом сразу при запуске, а не упадёт позже.
#Include %A_ScriptDir%\Modules\UDP_pp\UdpApiSubscriptions.ahk
#Include %A_ScriptDir%\Modules\UDP_pp\UdpApiHold.ahk
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiTrace.ahk

class UdpApi {
    static State := "disabled" ; disabled | locked | unlocked | no_clients | unsupported
    static Started := false
    static CommonInitialized := false
    static Sockets := Map()
    static Sessions := Map()
    static Queue := []
    static QueueRunning := false
    static QueueCurrent := ""
    static LastUserInputTick := 0
    static LastUnlockTick := 0
    static WsaStarted := false
    static MsgRegistered := false
    static MsgId := 0x8002
    static CallbackFn := 0
    static QueueTimerFn := 0
    static SessionTimerFn := 0
    static AutoLockTimerFn := 0
    static UserInputHooked := false
    static _quotaCounter := 0
    static RequestHistory := Map()
    static RequestOrder := []
    static MaxHistory := 200
    static LastResponse := ""
    static RateBuckets := Map()
    static AuthBuckets := Map()

    static Settings := Map(
        "Enabled", 1,
        "QueueMax", 10,
        "QueueDelayMs", 100,
        "QueueTimeoutMs", 30000,
        "MacroTimeoutMs", 30000,
        "UserIdleMs", 500,
        "MaxPacketSize", 8192,
        "MaxMmfSize", 1048576
    )

    static IsEnabled() {
        raw := "1"
        if IsSet(IniFile)
            raw := Trim(IniFile.GetValue("Settings", "UdpApiEnabled", "1"))
        return (raw != "0")
    }

    static IsUnlocked() {
        return (UdpApi.State == "unlocked")
    }

    static Startup() {
        if UdpApi.Started
            return
        UdpApi.Started := true
        UdpApiServerSettings.Load()
        UdpApi.ApplySettings()
        UdpApi._InitCommon()

        fileState := UdpApiCrypto.GetFileState()
        if (fileState == "none") {
            UdpApi.State := "no_clients"
            UdpApiClients.Loaded := true
        } else if (fileState == "unsupported") {
            UdpApi.State := "unsupported"
            choice := UdpApiKeyDialog.UnsupportedPrompt()
            if (choice == "create") {
                pwd := UdpApiKeyDialog.ShowGenerateKey()
                if (pwd != "") {
                    UdpApi.CreateNewAndUnlock(pwd)
                } else {
                    UdpApi.State := "locked"
                }
            } else {
                UdpApi.State := "locked"
            }
        } else {
            UdpApi.State := "locked"
            if UdpApiKeyDialog.StartupPrompt() {
                UdpApi.State := "unlocked"
                UdpApi._AfterUnlock()
            }
        }

        if IsSet(UdpApiGui)
            UdpApiGui.AddTrayItem()
    }

    static _InitCommon() {
        if UdpApi.CommonInitialized
            return
        UdpApi.CommonInitialized := true
        UdpApiLogs.Init()
        UdpApi._HookUserInput()
        UdpApi._StartSessionTimer()
        UdpApi._StartQueueTimer()
        UdpApi._StartAutoLockTimer()
    }

    static ApplySettings() {
        UdpApi.Settings["QueueMax"] := UdpApiServerSettings.GetInt("QueueMax", 10)
        UdpApi.Settings["QueueDelayMs"] := UdpApiServerSettings.GetInt("QueueDelayMs", 100)
        UdpApi.Settings["QueueTimeoutMs"] := UdpApiServerSettings.GetInt("QueueTimeoutMs", 30000)
        UdpApi.Settings["MacroTimeoutMs"] := UdpApiServerSettings.GetInt("MacroTimeoutMs", 30000)
        UdpApi.Settings["UserIdleMs"] := UdpApiServerSettings.GetInt("UserIdleMs", 500)
        UdpApi.Settings["MaxPacketSize"] := UdpApiServerSettings.GetInt("MaxPacketSize", 8192)
        UdpApi.Settings["MaxMmfSize"] := UdpApiServerSettings.GetInt("MaxMmfSize", 1048576)
    }

    static Unlock(password) {
        fileState := UdpApiCrypto.GetFileState()
        if (fileState != "mmcb")
            return false
        if !UdpApiClients.LoadWithPassword(password)
            return false
        UdpApi.State := "unlocked"
        UdpApi._AfterUnlock()
        return true
    }

    static UnlockWithCached() {
        fileState := UdpApiCrypto.GetFileState()
        if (fileState != "mmcb")
            return false
        if !UdpApiClients.LoadWithCachedKey()
            return false
        UdpApi.State := "unlocked"
        UdpApi._AfterUnlock()
        return true
    }

    static CreateNewAndUnlock(password) {
        if !UdpApiClients.CreateNewEmpty(password)
            return false
        UdpApi.State := "unlocked"
        UdpApi._AfterUnlock()
        return true
    }

    static _AfterUnlock() {
        UdpApi.LastUnlockTick := A_TickCount
        for client in UdpApiClients.Clients
            UdpApiClients.EnsureClientDirs(client)
        UdpApi._OpenSockets()
    }

    static Lock() {
        if (UdpApi.State == "locked")
            return
        UdpApi.StopCurrentMacro()
        UdpApi.Queue := []
        UdpApiHold.ReleaseAll("server_lock")
        UdpApi._CloseAllSockets()
        UdpApiSubscriptions.Reset()
        UdpApi.Sessions := Map()
        UdpApi.RateBuckets := Map()
        UdpApi.AuthBuckets := Map()
        UdpApiClients.Clients := []
        UdpApiClients.Loaded := false
        UdpApiCrypto.ClearCachedKey()
        UdpApiPermissions.InvalidateCache()
        UdpApi.State := "locked"
    }

    static ReloadClients() {
        if !UdpApi.IsUnlocked()
            return false
        json := UdpApiCrypto.DecryptWithCachedKey()
        if (json == "")
            return false
        parsed := UdpApiJson.Parse(json)
        if !IsObject(parsed) || (Type(parsed) != "Array")
            return false
        temp := []
        for c in parsed {
            client := UdpApiClients._ParseClient(c)
            if (client != "")
                temp.Push(client)
        }
        UdpApiHold.ReleaseAll("clients_reloaded")
        UdpApi._CloseAllSockets()
        UdpApi.Sessions := Map()
        UdpApiClients.Clients := temp
        UdpApiClients.Loaded := true
        for client in UdpApiClients.Clients
            UdpApiClients.EnsureClientDirs(client)
        UdpApi._OpenSockets()
        UdpApi.LastUnlockTick := A_TickCount
        UdpApiPermissions.InvalidateCache()
        return true
    }

    static Stop() {
        UdpApiHold.ReleaseAll("server_stop")
        UdpApi._CloseAllSockets()
        UdpApi.Started := false
    }

    static _CloseAllSockets() {
        for port, sock in UdpApi.Sockets {
            try {
                DllCall("ws2_32\WSAAsyncSelect", "Ptr", sock, "Ptr", A_ScriptHwnd, "UInt", UdpApi.MsgId, "Int", 0)
                DllCall("ws2_32\closesocket", "Ptr", sock)
            }
        }
        UdpApi.Sockets := Map()
    }

    static _OpenSockets() {
        if !UdpApi.IsUnlocked()
            return
        if !UdpApi.WsaStarted {
            wsaData := Buffer(512, 0)
            if DllCall("ws2_32\WSAStartup", "UShort", 0x0202, "Ptr", wsaData) != 0 {
                Logger.Error("UdpApi", "WSAStartup failed")
                return
            }
            UdpApi.WsaStarted := true
        }
        ports := UdpApiClients.GetAllPorts()
        for port in ports
            UdpApi._OpenSocket(port)
    }

    static _CloseSocket(port) {
        if !UdpApi.Sockets.Has(port)
            return
        sock := UdpApi.Sockets[port]
        try {
            DllCall("ws2_32\WSAAsyncSelect", "Ptr", sock, "Ptr", A_ScriptHwnd, "UInt", UdpApi.MsgId, "Int", 0)
            DllCall("ws2_32\closesocket", "Ptr", sock)
        }
        UdpApi.Sockets.Delete(port)
    }

    static _OpenSocket(port) {
        if UdpApi.Sockets.Has(port)
            return
        sock := DllCall("ws2_32\socket", "Int", 2, "Int", 2, "Int", 17, "Ptr")
        if (sock == -1 || sock == 0)
            return
        sockaddr := Buffer(16, 0)
        NumPut("UShort", 2, sockaddr, 0)
        NumPut("UShort", DllCall("ws2_32\htons", "UShort", port, "UShort"), sockaddr, 2)
        ; только loopback 127.0.0.1
        NumPut("UInt", 0x0100007F, sockaddr, 4)
        if (DllCall("ws2_32\bind", "Ptr", sock, "Ptr", sockaddr, "Int", 16) == -1) {
            DllCall("ws2_32\closesocket", "Ptr", sock)
            Logger.Error("UdpApi", "bind failed on port " port)
            return
        }
        if (DllCall("ws2_32\WSAAsyncSelect", "Ptr", sock, "Ptr", A_ScriptHwnd, "UInt", UdpApi.MsgId, "Int", 1) == -1) {
            DllCall("ws2_32\closesocket", "Ptr", sock)
            Logger.Error("UdpApi", "WSAAsyncSelect failed on port " port)
            return
        }
        UdpApi.Sockets[port] := sock
        if !UdpApi.MsgRegistered {
            UdpApi.CallbackFn := (wParam, lParam, msg, hwnd) => UdpApi._OnData(wParam, lParam, msg, hwnd)
            OnMessage(UdpApi.MsgId, UdpApi.CallbackFn)
            UdpApi.MsgRegistered := true
        }
    }

    static _OnData(wParam, lParam, msg, hwnd) {
        sock := wParam
        port := 0
        for p, s in UdpApi.Sockets {
            if (s == sock) {
                port := p
                break
            }
        }
        if (port == 0)
            return
        maxBuf := UdpApi.Settings["MaxPacketSize"] + 100
        buf := Buffer(maxBuf, 0)
        senderAddr := Buffer(16, 0)
        addrLen := Buffer(4, 0)
        NumPut("Int", 16, addrLen, 0)
        Loop {
            n := DllCall("ws2_32\recvfrom", "Ptr", sock, "Ptr", buf, "Int", maxBuf, "Int", 0, "Ptr", senderAddr, "Ptr", addrLen, "Int")
            if (n <= 0)
                break
            if (n > UdpApi.Settings["MaxPacketSize"]) {
                UdpApiLogs.LogUnauthorized(port, "packet_too_large")
                continue
            }
            data := StrGet(buf, n, "UTF-8")
            try {
                UdpApi._HandlePacket(data, port, senderAddr, sock)
            } catch as e {
                Logger.Error("UdpApi", "_HandlePacket EXCEPTION: " e.Message)
            }
        }
    }

    static _HandlePacket(data, port, senderAddr, sock) {
        if !UdpApi.IsUnlocked() {
            UdpApiLogs.LogUnauthorized(port, "server_locked_packet")
            return
        }
        nlPos := InStr(data, "`n")
        if (nlPos == 0) {
            header := Trim(data)
            body := ""
        } else {
            header := Trim(SubStr(data, 1, nlPos - 1))
            body := SubStr(data, nlPos + 1)
        }
        hParts := StrSplit(header, "|")
        if (hParts.Length < 3) {
            UdpApiLogs.LogUnauthorized(port, "bad_header")
            return
        }
        cmdType := StrLower(hParts[1])
        if (cmdType == "auth") {
            UdpApi._HandleAuth(hParts, port, senderAddr, sock)
            return
        }
        if (cmdType == "sess") {
            UdpApi._HandleSession(hParts, body, port, senderAddr, sock)
            return
        }
        UdpApiLogs.LogUnauthorized(port, "unknown_type")
    }

    static _HandleAuth(hParts, port, senderAddr, sock) {
        if !UdpApi.IsUnlocked()
            return
        if (hParts.Length != 6) {
            UdpApiLogs.LogUnauthorized(port, "auth_wrong_field_count")
            return
        }
        name := hParts[2]
        token := hParts[3]
        reqPort := hParts[4]
        requestId := hParts[5]
        version := hParts[6]
        src := UdpApiNet.AddrToString(senderAddr)
        if !UdpApi._CheckAuthRateLimit(src, port)
            return
        if (version != "1") {
            UdpApiLogs.LogUnauthorized(port, "unsupported_version", "name=" name)
            return
        }
        if (!IsInteger(reqPort) || Integer(reqPort) != port) {
            UdpApiLogs.LogUnauthorized(port, "port_mismatch", "name=" name)
            return
        }
        client := UdpApiClients.Authenticate(name, token, port)
        if (client == "") {
            UdpApiLogs.LogUnauthorized(port, "auth_failed", "name=" name)
            return
        }

        UdpApi._RemoveSessionsForClient(name)
        sessHash := UdpApi._GenerateSessionHash(name, token, port)
        UdpApi.Sessions[sessHash] := {
            client: client,
            created: A_TickCount,
            lastActive: A_TickCount,
            addr: UdpApiNet.CopyAddr(senderAddr),
            sock: sock,
            sessionId: sessHash,
            subs: [],
            macros_executed: 0,
            errors_count: 0,
            total_latency_ms: 0
        }
        UdpApi.LastUnlockTick := A_TickCount
        UdpApi._Send(sock, senderAddr, "OK|" requestId "|session|" sessHash)
        UdpApiLogs.LogRequest(client.name, "AUTH", "OK")
    }

    static _CheckAuthRateLimit(src, port) {
        limit := UdpApiServerSettings.GetInt("AuthRateLimitPerMin", 60)
        if (limit <= 0)
            return true
        key := src
        now := A_TickCount
        if !UdpApi.AuthBuckets.Has(key)
            UdpApi.AuthBuckets[key] := {count: 0, windowStart: now}
        b := UdpApi.AuthBuckets[key]
        if (now - b.windowStart > 60000) {
            b.count := 0
            b.windowStart := now
        }
        b.count++
        if (b.count > limit) {
            UdpApiLogs.LogUnauthorized(port, "auth_rate_limited", "src=" src)
            return false
        }
        return true
    }

    static _HandleSession(hParts, body, port, senderAddr, sock) {
        try {
            if !UdpApi.IsUnlocked()
                return
            if (hParts.Length < 4) {
                UdpApiLogs.LogUnauthorized(port, "sess_incomplete")
                return
            }
            sessHash := hParts[2]
            requestId := hParts[3]
            version := hParts[4]
            if !UdpApi.Sessions.Has(sessHash) {
                UdpApiLogs.LogUnauthorized(port, "invalid_session")
                return
            }
            sess := UdpApi.Sessions[sessHash]
            client := sess.client
            now := A_TickCount
            if (now - sess.lastActive > client.session_timeout * 1000) {
                UdpApiHold.ReleaseSession(sess, "session_expired")
                UdpApi.Sessions.Delete(sessHash)
                UdpApiLogs.LogUnauthorized(port, "session_expired", "client=" client.name)
                return
            }

            sess.lastActive := now
            sess.addr := UdpApiNet.CopyAddr(senderAddr)
            sess.sock := sock
            UdpApi.LastUnlockTick := now

            rl := UdpApi._CheckRateLimit(client)
            if (!rl.allowed) {
                UdpApi._Send(sock, senderAddr, "ERR|" requestId "|rate_limited|retry_after=" rl.retryAfterMs "ms")
                return
            }

            dedupKey := sessHash "|" requestId
            cached := UdpApi._CheckDedup(dedupKey)
            if (cached != "") {
                UdpApi._Send(sock, senderAddr, cached)
                return
            }

            UdpApi.LastResponse := ""
            UdpApiCommands.Route(client, body, requestId, sock, senderAddr)
            if (UdpApi.LastResponse != "")
                UdpApi._RecordRequest(dedupKey, UdpApi.LastResponse)
        } catch as e {
            Logger.Error("UdpApi", "_HandleSession EXCEPTION: " e.Message)
            try UdpApi._Send(sock, senderAddr, "ERR|" hParts[3] "|internal_error|" e.Message)
        }
    }

    static _CheckRateLimit(client) {
        if (client.rate_limit <= 0)
            return {allowed: true, retryAfterMs: 0}
        key := client.name
        now := A_TickCount
        if !UdpApi.RateBuckets.Has(key)
            UdpApi.RateBuckets[key] := {tokens: Number(client.rate_burst), last: now}
        b := UdpApi.RateBuckets[key]
        elapsed := (now - b.last) / 1000.0
        b.tokens := Min(Number(client.rate_burst), b.tokens + elapsed * client.rate_limit)
        b.last := now
        if (b.tokens >= 1) {
            b.tokens -= 1
            return {allowed: true, retryAfterMs: 0}
        }
        needed := 1 - b.tokens
        retryMs := Ceil(needed / client.rate_limit * 1000)
        return {allowed: false, retryAfterMs: retryMs}
    }

    static _GenerateSessionHash(name, token, port) {
        randomHex := UdpApi._CryptRandomHex(32)
        raw := name "|" token "|" port "|" randomHex
        return UdpApi._Sha256Hex(raw)
    }

    static _Sha256Hex(text) {
        data := Buffer(StrPut(text, "UTF-8"))
        StrPut(text, data, "UTF-8")
        hProv := 0
        if (DllCall("advapi32\CryptAcquireContextW", "Ptr*", &hProv, "Ptr", 0, "Ptr", 0, "UInt", 24, "UInt", 0xF0000000) == 0)
            return ""
        hHash := 0
        if (DllCall("advapi32\CryptCreateHash", "Ptr", hProv, "UInt", 0x800e, "UInt", 0, "UInt", 0, "Ptr*", &hHash) == 0) {
            DllCall("advapi32\CryptReleaseContext", "Ptr", hProv, "UInt", 0)
            return ""
        }
        DllCall("advapi32\CryptHashData", "Ptr", hHash, "Ptr", data, "UInt", data.Size, "UInt", 0)
        sizeLen := 4
        DllCall("advapi32\CryptGetHashParam", "Ptr", hHash, "UInt", 2, "Ptr", 0, "UInt*", &sizeLen, "UInt", 0)
        hashBuf := Buffer(sizeLen)
        DllCall("advapi32\CryptGetHashParam", "Ptr", hHash, "UInt", 2, "Ptr", hashBuf, "UInt*", &sizeLen, "UInt", 0)
        hex := ""
        Loop sizeLen
            hex .= Format("{:02x}", NumGet(hashBuf, A_Index - 1, "UChar"))
        DllCall("advapi32\CryptDestroyHash", "Ptr", hHash)
        DllCall("advapi32\CryptReleaseContext", "Ptr", hProv, "UInt", 0)
        return hex
    }

    static _CryptRandomHex(numBytes) {
        hProv := 0
        if (DllCall("advapi32\CryptAcquireContextW", "Ptr*", &hProv, "Ptr", 0, "Ptr", 0, "UInt", 24, "UInt", 0xF0000000) == 0)
            return ""
        buf := Buffer(numBytes)
        if (DllCall("advapi32\CryptGenRandom", "Ptr", hProv, "UInt", numBytes, "Ptr", buf) == 0) {
            DllCall("advapi32\CryptReleaseContext", "Ptr", hProv, "UInt", 0)
            return ""
        }
        hex := ""
        Loop numBytes
            hex .= Format("{:02x}", NumGet(buf, A_Index - 1, "UChar"))
        DllCall("advapi32\CryptReleaseContext", "Ptr", hProv, "UInt", 0)
        return hex
    }

    ; ========================================================================
    ; Отправка
    ; ========================================================================
    static _Send(sock, addr, text) {
        ; В LastResponse (кэш дедупликации) — без хвоста: при повторе хвост
        ; @held пересчитывается заново, а не берётся устаревший.
        UdpApi.LastResponse := text
        UdpApiNet.Send(sock, addr, text UdpApiHold.Trailer(addr) (IsSet(UdpApiTrace) ? UdpApiTrace.Trailer(addr) : ""))
    }

    ; ========================================================================
    ; Дедупликация
    ; ========================================================================
    static _CheckDedup(key) {
        if UdpApi.RequestHistory.Has(key)
            return UdpApi.RequestHistory[key]
        return ""
    }

    static _RecordRequest(key, response) {
        UdpApi.RequestHistory[key] := response
        UdpApi.RequestOrder.Push(key)
        if (UdpApi.RequestOrder.Length > UdpApi.MaxHistory) {
            oldest := UdpApi.RequestOrder.RemoveAt(1)
            UdpApi.RequestHistory.Delete(oldest)
        }
    }

    static _FindSessionByName(clientName) {
        for hash, sess in UdpApi.Sessions {
            if (sess.client.name == clientName)
                return sess
        }
        return ""
    }

    static _RemoveSessionsForClient(clientName) {
        toRemove := []
        for hash, sess in UdpApi.Sessions {
            if (sess.client.name == clientName)
                toRemove.Push(hash)
        }
        for hash in toRemove {
            sess := UdpApi.Sessions[hash]
            UdpApiHold.ReleaseSession(sess, "session_replaced")
            UdpApi.Sessions.Delete(hash)
        }
    }

    static _HookUserInput() {
        if UdpApi.UserInputHooked
            return
        UdpApi.UserInputHooked := true
        UdpApi.LastUserInputTick := A_TickCount
        SetTimer(() => UdpApi._CheckUserInput(), 100)
    }

    static _CheckUserInput() {
        info := Buffer(8, 0)
        NumPut("UInt", 8, info, 0)
        if DllCall("GetLastInputInfo", "Ptr", info) {
            lastInput := NumGet(info, 4, "UInt")
            idleMs := A_TickCount - lastInput
            if (idleMs < 500)
                UdpApi.LastUserInputTick := A_TickCount
        }
    }

    static IsUserActive() {
        idleThreshold := UdpApi.Settings["UserIdleMs"]
        if (idleThreshold <= 0)
            return false
        return (A_TickCount - UdpApi.LastUserInputTick) < idleThreshold
    }

    static _StartSessionTimer() {
        UdpApi.SessionTimerFn := () => UdpApi._CleanSessions()
        SetTimer(UdpApi.SessionTimerFn, 5000)
    }

    static _CleanSessions() {
        toRemove := []
        for hash, sess in UdpApi.Sessions {
            client := sess.client
            if (A_TickCount - sess.lastActive > client.session_timeout * 1000)
                toRemove.Push(hash)
        }
        for hash in toRemove {
            sess := UdpApi.Sessions[hash]
            UdpApiHold.ReleaseSession(sess, "session_expired")
            UdpApi.Sessions.Delete(hash)
        }
    }

    static _StartQueueTimer() {
        UdpApi.QueueTimerFn := () => UdpApi._ProcessQueue()
        SetTimer(UdpApi.QueueTimerFn, 100)
    }

    static _StartAutoLockTimer() {
        UdpApi.AutoLockTimerFn := () => UdpApi._AutoLockTick()
        SetTimer(UdpApi.AutoLockTimerFn, 30000)
    }

    static _AutoLockTick() {
        minutes := UdpApiServerSettings.GetInt("AutoLockMinutes", 0)
        if (minutes <= 0)
            return
        if !UdpApi.IsUnlocked()
            return
        if !FileExist(UdpApiCrypto.FilePath)
            return
        if UdpApi.QueueRunning
            return
        if (UdpApi.Queue.Length > 0)
            return
        if IsSet(UdpApiGui) && UdpApiGui.GuiActive
            return
        if (A_TickCount - UdpApi.LastUnlockTick > minutes * 60000)
            UdpApi.Lock()
    }

    static _ProcessQueue() {
        if UdpApi.QueueRunning
            return
        if (UdpApi.Queue.Length == 0)
            return
        UdpApi._CleanExpiredQueue()
        if (UdpApi.Queue.Length == 0)
            return
        item := UdpApi._PickNextFromQueue()
        if (item == "")
            return
        UdpApi.QueueRunning := true
        UdpApi.QueueCurrent := item
        fn := () => UdpApi._ExecuteQueueItem(item)
        SetTimer(fn, -1)
    }

    static _CleanExpiredQueue() {
        newQueue := []
        timeoutMs := UdpApi.Settings["QueueTimeoutMs"]
        for item in UdpApi.Queue {
            if (A_TickCount - item.enqueued > timeoutMs) {
                UdpApi._Send(item.sock, item.addr, "ERR|" item.requestId "|queue_timeout|Queue wait timeout")
                UdpApiLogs.LogError(item.client.name, "QUEUE_TIMEOUT", item.requestId)
            } else {
                newQueue.Push(item)
            }
        }
        UdpApi.Queue := newQueue
    }

    static _PickNextFromQueue() {
        if (UdpApi.Queue.Length == 0)
            return ""
        UdpApi._quotaCounter++
        lowIdx := []
        for i, item in UdpApi.Queue {
            if (item.client.priority == 0 && item.client.priority_quota > 0)
                lowIdx.Push(i)
        }
        if (lowIdx.Length > 0) {
            minQuota := 100
            for i in lowIdx {
                q := UdpApi.Queue[i].client.priority_quota
                if (q < minQuota)
                    minQuota := q
            }
            quotaInterval := Max(1, Floor(100 / minQuota))
            if (Mod(UdpApi._quotaCounter, quotaInterval) == 0) {
                pickIdx := lowIdx[1]
                item := UdpApi.Queue[pickIdx]
                UdpApi.Queue.RemoveAt(pickIdx)
                return item
            }
        }
        bestIdx := 1
        bestPriority := UdpApi.Queue[1].client.priority
        for i, item in UdpApi.Queue {
            if (item.client.priority > bestPriority) {
                bestPriority := item.client.priority
                bestIdx := i
            }
        }
        item := UdpApi.Queue[bestIdx]
        UdpApi.Queue.RemoveAt(bestIdx)
        return item
    }

    static _ExecuteQueueItem(item) {
        try {
            UdpApiCommands.ExecuteMacroItem(item)
        } catch as e {
            UdpApi._Send(item.sock, item.addr, "ERR|" item.requestId "|exec_error|" e.Message)
            UdpApiLogs.LogError(item.client.name, "EXEC_ERROR: " e.Message, item.requestId)
        } finally {
            UdpApi.QueueRunning := false
            UdpApi.QueueCurrent := ""
            delayMs := UdpApi.Settings["QueueDelayMs"]
            if (delayMs > 0)
                Sleep(delayMs)
        }
    }

    static EnqueueMacro(client, macroText, requestId, sock, addr) {
        if (UdpApi.Queue.Length >= UdpApi.Settings["QueueMax"]) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|queue_full|Queue is full")
            return false
        }
        st := {forceStop: false, held: false}
        UdpApi.Queue.Push({
            client: client,
            macro: macroText,
            requestId: requestId,
            sock: sock,
            addr: UdpApiNet.CopyAddr(addr),
            enqueued: A_TickCount,
            st: st
        })
        return true
    }

    static StopCurrentMacro() {
        if (UdpApi.QueueCurrent != "") {
            try UdpApi.QueueCurrent.st.forceStop := true
        }
    }

    static GetQueueStatus() {
        result := Map("queue_size", UdpApi.Queue.Length)
        if (UdpApi.QueueCurrent != "")
            result["current"] := UdpApi.QueueCurrent.client.name
        else
            result["current"] := ""
        return result
    }
}

StrJoin(arr, sep) {
    out := ""
    for i, v in arr
        out .= (i > 1 ? sep : "") v
    return out
}