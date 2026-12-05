; ============================================================================
;  UdpApiServerSettings.ahk — внутренние настройки UDP-сервера
; ============================================================================
class UdpApiServerSettings {
    static S := Map()
    static Loaded := false

    static _Path() {
        return A_ScriptDir "\Clients\udp_server.json"
    }

    static Defaults() {
        return Map(
            "QueueMax", 10,
            "QueueDelayMs", 100,
            "QueueTimeoutMs", 30000,
            "MacroTimeoutMs", 30000,
            "UserIdleMs", 500,
            "MaxPacketSize", 8192,
            "AuthRateLimitPerMin", 60,
            "MaxMmfSize", 1048576,
            "KeyIterations", 100000,
            "AutoLockMinutes", 0,
            "SecurityLogMaxMb", 10,
            "LogDir", "",
            "DesktopWindowClasses", "Progman,WorkerW",
            "ContextDebounceMs", 150,
            "MaxSubscriptionsPerClient", 10,
            "MaxHoldMs", 180000,
            "TraceLevel", 2,
            "ScreenshotCursor", 1,
            "ScreenshotCursorMaxWidth", 4096,
            "ScreenshotCursorMaxHeight", 4096,
            "ScreenshotCursorMaxPercent", 100,
            "ScreenshotCursorSpaceMode", "monitor",
            "GuiAlwaysOnTop", 0,
            "GuiWinX", "",
            "GuiWinY", "",
            "GuiWinW", 0,
            "GuiWinH", 0
        )
    }

    static Load() {
        if UdpApiServerSettings.Loaded
            return
        UdpApiServerSettings.S := UdpApiServerSettings.Defaults()
        UdpApiServerSettings.Loaded := true
        path := UdpApiServerSettings._Path()
        if !FileExist(path) {
            UdpApiServerSettings.MigrateFromMainIni()
            UdpApiServerSettings.Save()
            UdpApiServerSettings._CleanupMainIniIfNeeded()
            return
        }
        try {
            content := FileRead(path, "UTF-8")
            parsed := UdpApiJson.Parse(content)
            if IsObject(parsed) && (Type(parsed) == "Map") {
                for k, v in UdpApiServerSettings.S {
                    if parsed.Has(k)
                        UdpApiServerSettings.S[k] := parsed[k]
                }
            }
        } catch as e {
            try FileMove(path, path ".corrupt.bak", 1)
            UdpApiServerSettings.S := UdpApiServerSettings.Defaults()
            UdpApiServerSettings.Save()
        }
        UdpApiServerSettings._CleanupMainIniIfNeeded()
    }

    static MigrateFromMainIni() {
        if !IsSet(IniFile)
            return
        mapping := Map(
            "UdpApiQueueMax", "QueueMax",
            "UdpApiQueueDelayMs", "QueueDelayMs",
            "UdpApiQueueTimeoutMs", "QueueTimeoutMs",
            "UdpApiMacroTimeoutMs", "MacroTimeoutMs",
            "UdpApiUserIdleMs", "UserIdleMs",
            "UdpApiMaxPacketSize", "MaxPacketSize",
            "UdpApiMaxMmfSize", "MaxMmfSize"
        )
        found := false
        for oldKey, newKey in mapping {
            raw := Trim(IniFile.GetValue("Settings", oldKey, ""))
            if (raw != "") {
                UdpApiServerSettings.S[newKey] := raw
                found := true
            }
        }
        if found
            UdpApiServerSettings._CleanupMainIni()
    }

    static _CleanupMainIniIfNeeded() {
        iniPath := A_ScriptDir "\settings.ini"
        if !FileExist(iniPath)
            return
        dirty := false
        try {
            content := FileRead(iniPath, "UTF-8")
            lines := StrSplit(content, "`n", "`r")
            inSettings := false
            for line in lines {
                trimmed := Trim(line)
                if (SubStr(trimmed, 1, 1) == "[") {
                    inSettings := (StrLower(trimmed) == "[settings]")
                    continue
                }
                if inSettings {
                    if RegExMatch(trimmed, "i)^UdpApiEnabled\s*=")
                        continue
                    if RegExMatch(trimmed, "i)^UdpApi") {
                        dirty := true
                        break
                    }
                }
            }
        } catch {
            return
        }
        if dirty
            UdpApiServerSettings._CleanupMainIni()
    }

    static _CleanupMainIni() {
        iniPath := A_ScriptDir "\settings.ini"
        if !FileExist(iniPath)
            return
        try {
            content := FileRead(iniPath, "UTF-8")
            lines := StrSplit(content, "`n", "`r")
            out := []
            inSettings := false
            for line in lines {
                trimmed := Trim(line)
                if (SubStr(trimmed, 1, 1) == "[") {
                    inSettings := (StrLower(trimmed) == "[settings]")
                    out.Push(line)
                    continue
                }
                if inSettings {
                    if RegExMatch(trimmed, "i)^UdpApiEnabled\s*=") {
                        out.Push(line)
                        continue
                    }
                    if RegExMatch(trimmed, "i)^UdpApi")
                        continue
                }
                out.Push(line)
            }
            tempPath := iniPath ".udp_clean.tmp"
            if FileExist(tempPath)
                FileDelete(tempPath)
            FileAppend(StrJoin(out, "`r`n"), tempPath, "UTF-8")
            FileMove(tempPath, iniPath, 1)
        } catch {
        }
    }

    static Save() {
        UdpApiServerSettings.Load()
        dir := A_ScriptDir "\Clients"
        if !DirExist(dir) {
            try DirCreate(dir)
        }
        json := UdpApiJson.Encode(UdpApiServerSettings.S)
        path := UdpApiServerSettings._Path()
        temp := path ".tmp"
        if FileExist(temp) {
            try FileDelete(temp)
        }
        FileAppend(json, temp, "UTF-8")
        if FileExist(path) {
            try FileCopy(path, path ".bak", 1)
        }
        FileMove(temp, path, 1)
    }

    static Get(key, default := "") {
        UdpApiServerSettings.Load()
        if UdpApiServerSettings.S.Has(key)
            return UdpApiServerSettings.S[key]
        return default
    }

    static GetInt(key, default := 0) {
        v := UdpApiServerSettings.Get(key, default)
        if IsInteger(v)
            return Integer(v)
        if IsNumber(v)
            return Integer(v)
        if (Type(v) == "String" && IsInteger(Trim(v)))
            return Integer(Trim(v))
        return default
    }

    static GetString(key, default := "") {
        v := UdpApiServerSettings.Get(key, default)
        return String(v)
    }

    static GetBool(key, default := false) {
        v := UdpApiServerSettings.Get(key, default)
        if (v == true || v == 1 || v == "1")
            return true
        if (v == false || v == 0 || v == "0")
            return false
        return default
    }

    static Set(key, value) {
        UdpApiServerSettings.Load()
        UdpApiServerSettings.S[key] := value
    }
}
