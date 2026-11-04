; ============================================================================
;  UdpApiSystemInfo.ahk — процессы, службы, система, мониторы, окна
; ============================================================================
class UdpApiSystemInfo {
    static _EscapeFilter(s) {
        return RegExReplace(s, "[^A-Za-z0-9_.\- ]", "")
    }

    static GetProcessList(filter := "", limit := 200, offset := 0) {
        out := []
        try {
            wmi := ComObjGet("winmgmts:{impersonationLevel=impersonate}!\\.\root\cimv2")
            sql := "SELECT ProcessId, Name, ExecutablePath, ParentProcessId, WorkingSetSize, SessionId FROM Win32_Process"
            cleanFilter := UdpApiSystemInfo._EscapeFilter(filter)
            if (cleanFilter != "")
                sql .= " WHERE Name LIKE '%" cleanFilter "%'"

            idx := 0
            for proc in wmi.ExecQuery(sql) {
                idx++
                if (idx <= offset)
                    continue

                pid := 0
                try pid := Integer(proc.ProcessId)

                name := ""
                try name := String(proc.Name)

                path := ""
                try path := String(proc.ExecutablePath)

                parent := 0
                try parent := Integer(proc.ParentProcessId)

                memKb := 0
                try memKb := Integer(proc.WorkingSetSize)

                sessionId := 0
                try sessionId := Integer(proc.SessionId)

                elevated := false
                try elevated := UdpApiPermissions._IsPidElevated(pid)

                out.Push(Map(
                    "pid", pid,
                    "name", name,
                    "path", path,
                    "memory_kb", Round(memKb / 1024),
                    "elevated", elevated,
                    "parent_pid", parent,
                    "session_id", sessionId
                ))

                if (out.Length >= limit)
                    break
            }
        } catch {
        }

        return out
    }

    static GetProcessInfo(pid) {
        try {
            wmi := ComObjGet("winmgmts:{impersonationLevel=impersonate}!\\.\root\cimv2")
            q := wmi.ExecQuery("SELECT ProcessId, Name, ExecutablePath, ParentProcessId, WorkingSetSize, SessionId FROM Win32_Process WHERE ProcessId=" Integer(pid))

            for proc in q {
                name := ""
                path := ""
                parent := 0
                memKb := 0
                sessionId := 0

                try name := String(proc.Name)
                try path := String(proc.ExecutablePath)
                try parent := Integer(proc.ParentProcessId)
                try memKb := Integer(proc.WorkingSetSize)
                try sessionId := Integer(proc.SessionId)

                elevated := false
                try elevated := UdpApiPermissions._IsPidElevated(Integer(pid))

                return Map(
                    "pid", Integer(pid),
                    "name", name,
                    "path", path,
                    "memory_kb", Round(memKb / 1024),
                    "elevated", elevated,
                    "parent_pid", parent,
                    "session_id", sessionId
                )
            }
        } catch {
        }

        return Map("pid", Integer(pid), "error", "not_found")
    }

    static GetServiceList(filter := "", limit := 200, offset := 0) {
        out := []
        try {
            wmi := ComObjGet("winmgmts:{impersonationLevel=impersonate}!\\.\root\cimv2")
            sql := "SELECT Name, DisplayName, State, StartMode, ProcessId FROM Win32_Service"
            cleanFilter := UdpApiSystemInfo._EscapeFilter(filter)
            if (cleanFilter != "")
                sql .= " WHERE Name LIKE '%" cleanFilter "%' OR DisplayName LIKE '%" cleanFilter "%'"

            idx := 0
            for svc in wmi.ExecQuery(sql) {
                idx++
                if (idx <= offset)
                    continue

                name := ""
                displayName := ""
                state := ""
                startMode := ""
                pid := 0

                try name := String(svc.Name)
                try displayName := String(svc.DisplayName)
                try state := UdpApiSystemInfo._NormalizeServiceState(String(svc.State))
                try startMode := UdpApiSystemInfo._NormalizeStartMode(String(svc.StartMode))
                try pid := Integer(svc.ProcessId)

                out.Push(Map(
                    "name", name,
                    "display_name", displayName,
                    "status", state,
                    "start_type", startMode,
                    "pid", pid
                ))

                if (out.Length >= limit)
                    break
            }
        } catch {
        }

        return out
    }

    static GetServiceInfo(name) {
        cleanName := UdpApiSystemInfo._EscapeFilter(name)
        if (cleanName == "")
            return Map("error", "bad_name")

        try {
            wmi := ComObjGet("winmgmts:{impersonationLevel=impersonate}!\\.\root\cimv2")
            q := wmi.ExecQuery("SELECT Name, DisplayName, State, StartMode, ProcessId FROM Win32_Service WHERE Name='" cleanName "'")

            for svc in q {
                displayName := ""
                state := ""
                startMode := ""
                pid := 0

                try displayName := String(svc.DisplayName)
                try state := UdpApiSystemInfo._NormalizeServiceState(String(svc.State))
                try startMode := UdpApiSystemInfo._NormalizeStartMode(String(svc.StartMode))
                try pid := Integer(svc.ProcessId)

                return Map(
                    "name", cleanName,
                    "display_name", displayName,
                    "status", state,
                    "start_type", startMode,
                    "pid", pid
                )
            }
        } catch {
        }

        return Map("name", cleanName, "error", "not_found")
    }

    static GetServiceStatus(name) {
        cleanName := UdpApiSystemInfo._EscapeFilter(name)
        if (cleanName == "")
            return "UNKNOWN"

        try {
            wmi := ComObjGet("winmgmts:{impersonationLevel=impersonate}!\\.\root\cimv2")
            q := wmi.ExecQuery("SELECT State FROM Win32_Service WHERE Name='" cleanName "'")
            for svc in q {
                try return UdpApiSystemInfo._NormalizeServiceState(String(svc.State))
            }
        } catch {
        }

        return "UNKNOWN"
    }

    static _NormalizeServiceState(state) {
        s := StrUpper(StrReplace(state, " ", "_"))
        if (s == "")
            return "UNKNOWN"
        return s
    }

    static _NormalizeStartMode(mode) {
        m := StrLower(mode)
        if (m == "auto")
            return "AUTO_START"
        if (m == "manual")
            return "MANUAL_START"
        if (m == "disabled")
            return "DISABLED"
        return StrUpper(mode)
    }

    static GetSystemInfo() {
        uptimeSec := Round(A_TickCount / 1000)

        totalMb := 0
        availMb := 0
        try {
            mem := Buffer(64, 0)
            NumPut("UInt", 64, mem, 0)
            if DllCall("GlobalMemoryStatusEx", "Ptr", mem) {
                totalMb := Round(NumGet(mem, 8, "UInt64") / 1024)
                availMb := Round(NumGet(mem, 16, "UInt64") / 1024)
            }
        }

        cpuCount := 0
        try cpuCount := Integer(EnvGet("NUMBER_OF_PROCESSORS"))

        screenW := SysGet(78)
        screenH := SysGet(79)

        userActive := false
        if IsSet(UdpApi)
            userActive := UdpApi.IsUserActive()

        return Map(
            "uptime_sec", uptimeSec,
            "memory_total_mb", totalMb,
            "memory_available_mb", availMb,
            "cpu_count", cpuCount,
            "screen_width", screenW,
            "screen_height", screenH,
            "user_active", userActive
        )
    }

    ; ========================================================================
    ; Скриншоты от курсора
    ; ========================================================================
    static GetCursorPos() {
        CoordMode("Mouse", "Screen")
        MouseGetPos(&mx, &my)
        return {x: Integer(mx), y: Integer(my)}
    }

    static GetMonitorAtPoint(x, y) {
        pt := Buffer(8, 0)
        NumPut("Int", Integer(x), pt, 0)
        NumPut("Int", Integer(y), pt, 4)

        hMon := DllCall("MonitorFromPoint", "Int64", NumGet(pt, 0, "Int64"), "UInt", 2, "Ptr")
        if (hMon == 0)
            return UdpApiSystemInfo.GetVirtualScreenBounds()

        monInfo := Buffer(40, 0)
        NumPut("UInt", 40, monInfo, 0)

        if !DllCall("GetMonitorInfoW", "Ptr", hMon, "Ptr", monInfo)
            return UdpApiSystemInfo.GetVirtualScreenBounds()

        left := NumGet(monInfo, 4, "Int")
        top := NumGet(monInfo, 8, "Int")
        right := NumGet(monInfo, 12, "Int")
        bottom := NumGet(monInfo, 16, "Int")

        return {
            x: left,
            y: top,
            w: Max(1, right - left),
            h: Max(1, bottom - top)
        }
    }

    static GetVirtualScreenBounds() {
        return {
            x: SysGet(76),
            y: SysGet(77),
            w: Max(1, SysGet(78)),
            h: Max(1, SysGet(79))
        }
    }

    static GetActiveWindowBounds() {
        hwnd := WinExist("A")
        if (hwnd == 0)
            return ""

        rect := Buffer(16, 0)
        if !DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rect)
            return ""

        left := NumGet(rect, 0, "Int")
        top := NumGet(rect, 4, "Int")
        right := NumGet(rect, 8, "Int")
        bottom := NumGet(rect, 12, "Int")

        w := right - left
        h := bottom - top
        if (w <= 0 || h <= 0)
            return ""

        return {x: left, y: top, w: w, h: h, hwnd: hwnd}
    }

    static GetActiveClientAreaBounds() {
        hwnd := WinExist("A")
        if (hwnd == 0)
            return ""

        rect := Buffer(16, 0)
        if !DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rect)
            return ""

        left := NumGet(rect, 0, "Int")
        top := NumGet(rect, 4, "Int")
        right := NumGet(rect, 8, "Int")
        bottom := NumGet(rect, 12, "Int")

        w := right - left
        h := bottom - top
        if (w <= 0 || h <= 0)
            return ""

        pt := Buffer(8, 0)
        NumPut("Int", left, pt, 0)
        NumPut("Int", top, pt, 4)

        if !DllCall("ClientToScreen", "Ptr", hwnd, "Ptr", pt)
            return ""

        x := NumGet(pt, 0, "Int")
        y := NumGet(pt, 4, "Int")

        return {x: x, y: y, w: w, h: h, hwnd: hwnd}
    }
}