; ============================================================================
;  UdpApiWinApi.ahk — WinAPI команды: окна, процессы, службы, система
; ============================================================================
class UdpApiWinApi {
    static AllowedMessages := Map(
        0x0010, true,
        0x0112, true,
        0x000C, true,
        0x000E, true,
        0x000F, true,
        0x0085, true,
        0x0086, true
    )

    static Handle(client, body, requestId, sock, addr) {
        parts := StrSplit(body, "|")
        cmd := StrLower(parts[1])

        arg1 := (parts.Length > 1) ? parts[2] : ""
        arg2 := (parts.Length > 2) ? parts[3] : ""
        arg3 := (parts.Length > 3) ? parts[4] : ""
        arg4 := (parts.Length > 4) ? parts[5] : ""

        if !UdpApiPermissions.CheckWinApi(client, cmd) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|no_permission|winapi permission required for " cmd)
            return
        }

        switch cmd {
            case "window_activate": UdpApiWinApi._WindowActivate(arg1, requestId, sock, addr)
            case "window_minimize": UdpApiWinApi._WindowMinMax(arg1, "Minimize", requestId, sock, addr)
            case "window_maximize": UdpApiWinApi._WindowMinMax(arg1, "Maximize", requestId, sock, addr)
            case "window_restore": UdpApiWinApi._WindowMinMax(arg1, "Restore", requestId, sock, addr)
            case "window_close": UdpApiWinApi._WindowClose(arg1, requestId, sock, addr)
            case "window_move": UdpApiWinApi._WindowMove(arg1, arg2, arg3, requestId, sock, addr)
            case "window_resize": UdpApiWinApi._WindowResize(arg1, arg2, arg3, requestId, sock, addr)

            case "get_window_info": UdpApiWinApi._GetWindowInfo(arg1, requestId, sock, addr)
            case "get_window_list": UdpApiWinApi._GetWindowList(requestId, sock, addr)
            case "get_window_at_point": UdpApiWinApi._GetWindowAtPoint(arg1, arg2, requestId, sock, addr)
            case "get_foreground_window": UdpApiWinApi._GetForegroundWindow(requestId, sock, addr)
            case "get_window_text": UdpApiWinApi._GetWindowText(arg1, requestId, sock, addr)

            case "send_message": UdpApiWinApi._SendMessage(arg1, arg2, arg3, arg4, requestId, sock, addr)
            case "post_message": UdpApiWinApi._PostMessage(arg1, arg2, arg3, arg4, requestId, sock, addr)

            case "get_processes": UdpApiWinApi.SendProcessList(client, arg1, requestId, sock, addr)
            case "get_process_list": UdpApiWinApi.SendProcessList(client, arg1, requestId, sock, addr, arg2, arg3)
            case "get_process_info": UdpApiWinApi._SendProcessInfo(arg1, requestId, sock, addr)

            case "get_services": UdpApiWinApi.SendServiceList(client, arg1, requestId, sock, addr)
            case "get_service_list": UdpApiWinApi.SendServiceList(client, arg1, requestId, sock, addr, arg2, arg3)
            case "get_service_info": UdpApiWinApi._SendServiceInfo(arg1, requestId, sock, addr)
            case "get_service_status": UdpApiWinApi._SendServiceStatus(arg1, requestId, sock, addr)

            case "get_system_info": UdpApiWinApi.SendSystemInfo(client, requestId, sock, addr)

            case "kill_process": UdpApiWinApi._KillProcess(arg1, requestId, sock, addr)

            default:
                if (IsSet(UdpApiWinExt) && UdpApiWinExt.Handle(client, parts, requestId, sock, addr))
                    return
                UdpApi._Send(sock, addr, "ERR|" requestId "|unknown_winapi|Unknown: " cmd ". Список доступных: GET|capabilities -> winapi_ops")
        }
    }

    ; Базовые операции: имя -> аргументы (для GET|capabilities -> winapi_ops)
    static BaseUsage := Map(
        "window_activate", "hwnd",
        "window_minimize", "hwnd",
        "window_maximize", "hwnd",
        "window_restore", "hwnd",
        "window_close", "hwnd",
        "window_move", "hwnd|x|y",
        "window_resize", "hwnd|w|h",
        "get_window_info", "hwnd: окно, состояние, z, covered_by (что его перекрывает), center_hit (кто получит клик в центре)",
        "get_window_list", "все окна верхнего уровня с заголовком (до ~17 КБ); для обычных задач лучше get_windows",
        "get_window_at_point", "x|y",
        "get_foreground_window", "",
        "get_window_text", "hwnd",
        "send_message", "hwnd|msg|wParam|lParam; только 0x0010 0x0112 0x000C 0x000E 0x000F 0x0085 0x0086",
        "post_message", "hwnd|msg|wParam|lParam; тот же белый список",
        "get_process_list", "[фильтр|limit|offset]",
        "get_process_info", "pid",
        "get_service_list", "[фильтр|limit|offset]",
        "get_service_info", "имя",
        "get_service_status", "имя",
        "get_system_info", "",
        "kill_process", "pid"
    )

    ; Операции, доступные клиенту, с описанием аргументов.
    static OpsFor(client) {
        out := Map()
        for name, usage in UdpApiWinApi.BaseUsage {
            if UdpApiPermissions.CheckWinApi(client, name)
                out[name] := usage
        }
        if IsSet(UdpApiWinExt) {
            for name, info in UdpApiWinExt.Catalog {
                if UdpApiPermissions.CheckWinApi(client, name)
                    out[name] := info[2]
            }
        }
        return out
    }

    static _SendJson(sock, addr, requestId, obj) {
        UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(obj))
    }

    static _WindowActivate(hwnd, requestId, sock, addr) {
        try {
            WinActivate("ahk_id " hwnd)
            UdpApi._Send(sock, addr, "OK|" requestId "|activated")
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
    }

    static _WindowMinMax(hwnd, action, requestId, sock, addr) {
        try {
            switch action {
                case "Minimize": WinMinimize("ahk_id " hwnd)
                case "Maximize": WinMaximize("ahk_id " hwnd)
                case "Restore": WinRestore("ahk_id " hwnd)
            }

            UdpApi._Send(sock, addr, "OK|" requestId "|" StrLower(action))
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
    }

    static _WindowClose(hwnd, requestId, sock, addr) {
        try {
            WinClose("ahk_id " hwnd)
            UdpApi._Send(sock, addr, "OK|" requestId "|closed")
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
    }

    static _WindowMove(hwnd, x, y, requestId, sock, addr) {
        try {
            WinGetPos(, , &w, &h, "ahk_id " hwnd)
            WinMove(Integer(x), Integer(y), w, h, "ahk_id " hwnd)
            UdpApi._Send(sock, addr, "OK|" requestId "|moved")
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
    }

    static _WindowResize(hwnd, w, h, requestId, sock, addr) {
        try {
            WinGetPos(&x, &y, , , "ahk_id " hwnd)
            WinMove(x, y, Integer(w), Integer(h), "ahk_id " hwnd)
            UdpApi._Send(sock, addr, "OK|" requestId "|resized")
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
    }

    static _GetWindowInfo(hwnd, requestId, sock, addr) {
        try {
            title := WinGetTitle("ahk_id " hwnd)
            cls := WinGetClass("ahk_id " hwnd)
            pid := WinGetPID("ahk_id " hwnd)
            exe := WinGetProcessName("ahk_id " hwnd)

            WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
            minMax := WinGetMinMax("ahk_id " hwnd)

            obj := Map(
                "hwnd", hwnd,
                "title", title,
                "class", cls,
                "pid", pid,
                "exe", exe,
                "x", x,
                "y", y,
                "width", w,
                "height", h,
                "minimized", (minMax == -1),
                "maximized", (minMax == 1)
            )

            if IsSet(UdpApiWinExt)
                UdpApiWinExt.AddInfo(obj, Integer(hwnd))
            UdpApiWinApi._SendJson(sock, addr, requestId, obj)
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
    }

    static _GetWindowList(requestId, sock, addr) {
        result := []

        try {
            hwnds := WinGetList()

            for hwnd in hwnds {
                try {
                    title := WinGetTitle("ahk_id " hwnd)
                    if (title == "")
                        continue

                    exe := WinGetProcessName("ahk_id " hwnd)

                    result.Push(Map(
                        "hwnd", hwnd,
                        "exe", exe,
                        "title", title
                    ))
                } catch {
                    continue
                }
            }
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
            return
        }

        UdpApiWinApi._SendJson(sock, addr, requestId, result)
    }

    static _GetWindowAtPoint(x, y, requestId, sock, addr) {
        try {
            pt := Buffer(8, 0)
            NumPut("Int", Integer(x), pt, 0)
            NumPut("Int", Integer(y), pt, 4)

            hwnd := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")

            if (hwnd == 0) {
                UdpApiWinApi._SendJson(sock, addr, requestId, Map("hwnd", 0))
                return
            }

            title := WinGetTitle("ahk_id " hwnd)
            exe := WinGetProcessName("ahk_id " hwnd)

            UdpApiWinApi._SendJson(sock, addr, requestId, Map("hwnd", hwnd, "exe", exe, "title", title))
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
    }

    static _GetForegroundWindow(requestId, sock, addr) {
        try {
            hwnd := WinExist("A")

            if (hwnd == 0) {
                UdpApiWinApi._SendJson(sock, addr, requestId, Map("hwnd", 0))
                return
            }

            title := WinGetTitle("ahk_id " hwnd)
            exe := WinGetProcessName("ahk_id " hwnd)

            UdpApiWinApi._SendJson(sock, addr, requestId, Map("hwnd", hwnd, "exe", exe, "title", title))
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
    }

    static _GetWindowText(hwnd, requestId, sock, addr) {
        try {
            title := WinGetTitle("ahk_id " hwnd)
            UdpApiWinApi._SendJson(sock, addr, requestId, Map("hwnd", hwnd, "title", title))
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
    }

    static _SendMessage(hwnd, msg, wparam, lparam, requestId, sock, addr) {
        msgNum := Integer(msg)

        if !UdpApiWinApi.AllowedMessages.Has(msgNum) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|blocked_message|Message " msg " not in whitelist")
            return
        }

        try {
            result := SendMessage(msgNum, Integer(wparam), Integer(lparam), , "ahk_id " hwnd)
            UdpApi._Send(sock, addr, "OK|" requestId "|result=" result)
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
    }

    static _PostMessage(hwnd, msg, wparam, lparam, requestId, sock, addr) {
        msgNum := Integer(msg)

        if !UdpApiWinApi.AllowedMessages.Has(msgNum) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|blocked_message|Message " msg " not in whitelist")
            return
        }

        try {
            PostMessage(msgNum, Integer(wparam), Integer(lparam), , "ahk_id " hwnd)
            UdpApi._Send(sock, addr, "OK|" requestId "|posted")
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
    }

    static SendProcessList(client, filter, requestId, sock, addr, limitText := "", offsetText := "") {
        if !UdpApiPermissions.CheckWinApi(client, "get_process_list") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|no_permission|get_processes or winapi_commands required")
            return
        }

        limit := 200
        offset := 0

        if (limitText != "" && IsInteger(limitText))
            limit := Integer(limitText)

        if (offsetText != "" && IsInteger(offsetText))
            offset := Integer(offsetText)

        if (limit <= 0 || limit > 1000)
            limit := 200

        if (offset < 0)
            offset := 0

        data := UdpApiSystemInfo.GetProcessList(filter, limit, offset)
        UdpApiWinApi._SendJson(sock, addr, requestId, data)
    }

    static _SendProcessInfo(pid, requestId, sock, addr) {
        if !IsInteger(pid) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|pid must be integer")
            return
        }

        data := UdpApiSystemInfo.GetProcessInfo(Integer(pid))
        UdpApiWinApi._SendJson(sock, addr, requestId, data)
    }

    static SendServiceList(client, filter, requestId, sock, addr, limitText := "", offsetText := "") {
        if !UdpApiPermissions.CheckWinApi(client, "get_service_list") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|no_permission|get_services or winapi_commands required")
            return
        }

        limit := 200
        offset := 0

        if (limitText != "" && IsInteger(limitText))
            limit := Integer(limitText)

        if (offsetText != "" && IsInteger(offsetText))
            offset := Integer(offsetText)

        if (limit <= 0 || limit > 1000)
            limit := 200

        if (offset < 0)
            offset := 0

        data := UdpApiSystemInfo.GetServiceList(filter, limit, offset)
        UdpApiWinApi._SendJson(sock, addr, requestId, data)
    }

    static _SendServiceInfo(name, requestId, sock, addr) {
        data := UdpApiSystemInfo.GetServiceInfo(name)
        UdpApiWinApi._SendJson(sock, addr, requestId, data)
    }

    static _SendServiceStatus(name, requestId, sock, addr) {
        status := UdpApiSystemInfo.GetServiceStatus(name)
        UdpApiWinApi._SendJson(sock, addr, requestId, Map("name", name, "status", status))
    }

    static SendSystemInfo(client, requestId, sock, addr) {
        if !UdpApiPermissions.CheckWinApi(client, "get_system_info") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|no_permission|get_system_info or winapi_commands required")
            return
        }

        data := UdpApiSystemInfo.GetSystemInfo()
        UdpApiWinApi._SendJson(sock, addr, requestId, data)
    }

    static _KillProcess(pid, requestId, sock, addr) {
        try {
            ProcessClose(Integer(pid))
            UdpApi._Send(sock, addr, "OK|" requestId "|killed")
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
    }
}