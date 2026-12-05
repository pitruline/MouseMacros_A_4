; ============================================================================
;  UdpApiPermissions.ahk — права, категории, WinAPI, проверки контекста,
;  мышь, валидация макросов, скриншотные права
; ============================================================================
class UdpApiPermissions {
    ; ------------------------------------------------------------------------
    ; Единая таблица прав: категория, имя, риск (low | mid | high), описание.
    ; Всё остальное (Categories, AllPermissions, цвета и описания в админке)
    ; строится из неё. Порядок строк = порядок в интерфейсе.
    ; ------------------------------------------------------------------------
    static Table := [
        ["Выполнение макросов", "exec_raw_macro", "high", "Выполнение произвольных макросов — высокий риск"],
        ["Выполнение макросов", "exec_client_key", "mid", "Выполнение привязанных клавиш клиента"],
        ["Выполнение макросов", "exec_main_key", "high", "Выполнение привязок главного профиля"],
        ["Выполнение макросов", "exec_mmf", "high", "Выполнение кода через MMF"],
        ["Выполнение макросов", "system_commands", "high", "Выполнение системных команд ОС"],
        ["Выполнение макросов", "filerun_admin", "high", "Запуск файлов с правами администратора"],
        ["Выполнение макросов", "allow_override_user", "high", "Работа поверх пользователя без подтверждений"],
        ["Выполнение макросов", "interact_admin_windows", "high", "Взаимодействие с окнами повышенного уровня"],
        ["Выполнение макросов", "hold_keys", "high", "Держать клавиши и кнопки мыши зажатыми между макросами (до MaxHoldMs)"],
        ["Мышь", "mouse_move", "mid", "Перемещение курсора мыши"],
        ["Мышь", "mouse_click", "mid", "Клики мышью"],
        ["Мышь", "mouse_drag", "mid", "Перетаскивание мышью"],
        ["Файлы и скриншоты", "screenshot", "low", "Создание снимков экрана"],
        ["Файлы и скриншоты", "screenshot_screen", "low", "Снимок всего экрана"],
        ["Файлы и скриншоты", "screenshot_window", "low", "Снимок окна целиком"],
        ["Файлы и скриншоты", "screenshot_client", "low", "Снимок клиентской области окна"],
        ["Файлы и скриншоты", "read_folders", "low", "Просмотр содержимого разрешённых папок"],
        ["Файлы и скриншоты", "write_folders", "mid", "Запись файлов в разрешённые папки"],
        ["Привязки и настройки", "read_client_bindings", "low", "Чтение привязок клавиш этого клиента"],
        ["Привязки и настройки", "write_client_bindings", "mid", "Изменение привязок клавиш клиента"],
        ["Привязки и настройки", "read_main_bindings", "low", "Чтение привязок клавиш главного профиля"],
        ["Информация о системе", "get_context", "low", "Просмотр активного окна/процесса клиента"],
        ["Информация о системе", "get_cursor_pos", "low", "Получение текущей позиции курсора мыши"],
        ["Информация о системе", "get_processes", "low", "Список запущенных процессов"],
        ["Информация о системе", "get_services", "low", "Список служб Windows"],
        ["Информация о системе", "get_system_info", "low", "Общая информация о системе (ОС, ресурсы)"],
        ["Информация о системе", "subscribe_context", "mid", "Подписка на смену активного приложения (видно, чем занят пользователь)"],
        ["WinAPI", "winapi_window_read", "low", "Чтение состояния окон (WinAPI)"],
        ["WinAPI", "winapi_window_control", "mid", "Управление окнами (WinAPI)"],
        ["WinAPI", "winapi_message", "mid", "Отправка сообщений окнам (WinAPI)"],
        ["WinAPI", "winapi_process_kill", "high", "Принудительное завершение процессов (WinAPI)"],
        ["WinAPI", "winapi_commands", "high", "Произвольные команды WinAPI"],
        ["Администрирование", "list_clients", "low", "Просмотр списка клиентов сервера"],
        ["Администрирование", "read_logs", "low", "Чтение обычных логов сервера"],
        ["Администрирование", "read_security_logs", "low", "Чтение журналов безопасности"]
    ]

    static RiskColors := Map("low", "1E7A34", "mid", "AD6A00", "high", "C62828")

    static _cats := 0
    static _catOrder := 0
    static _all := 0
    static _info := 0

    static _Build() {
        if IsObject(UdpApiPermissions._info)
            return
        cats := Map()
        order := []
        all := []
        info := Map()
        for row in UdpApiPermissions.Table {
            cat := row[1]
            if !cats.Has(cat) {
                cats[cat] := []
                order.Push(cat)
            }
            cats[cat].Push(row[2])
            all.Push(row[2])
            info[row[2]] := {category: cat, risk: row[3], desc: row[4]}
        }
        UdpApiPermissions._cats := cats
        UdpApiPermissions._catOrder := order
        UdpApiPermissions._all := all
        UdpApiPermissions._info := info
    }

    ; Map: категория -> массив прав (перебор Map идёт по алфавиту; для порядка см. CategoryOrder)
    static Categories {
        get {
            UdpApiPermissions._Build()
            return UdpApiPermissions._cats
        }
    }

    static CategoryOrder {
        get {
            UdpApiPermissions._Build()
            return UdpApiPermissions._catOrder
        }
    }

    static AllPermissions {
        get {
            UdpApiPermissions._Build()
            return UdpApiPermissions._all
        }
    }

    ; Цвет риска (RRGGBB) или "" для неизвестного права.
    static RiskColor(perm) {
        UdpApiPermissions._Build()
        info := UdpApiPermissions._info
        return info.Has(perm) ? UdpApiPermissions.RiskColors[info[perm].risk] : ""
    }

    static Describe(perm) {
        UdpApiPermissions._Build()
        info := UdpApiPermissions._info
        return info.Has(perm) ? info[perm].desc : "Описание для этого разрешения отсутствует."
    }

    static SafeCommands := ["ping", "queue_status", "get|lock_state", "get|api_version", "get|capabilities", "get|server_info"]
    static EffectiveCache := Map()

    ; ------------------------------------------------------------------------
    ; Базовые проверки прав
    ; ------------------------------------------------------------------------
    static CheckPermission(client, perm) {
        return UdpApiClients.HasPermission(client, perm)
    }

    static CheckEffectivePermission(client, perm) {
        return UdpApiClients.HasPermission(client, perm)
    }

    static Has(client, perm) {
        return UdpApiClients.HasPermission(client, perm)
    }

    ; ------------------------------------------------------------------------
    ; Файловые права
    ; ------------------------------------------------------------------------
    ; ------------------------------------------------------------------------
    ; WinAPI права
    ; ------------------------------------------------------------------------
    static CheckWinApi(client, cmd) {
        c := StrLower(cmd)

        if (c == "kill_process") {
            return UdpApiClients.HasPermission(client, "winapi_process_kill")
                || (UdpApiClients.HasPermission(client, "winapi_commands") && UdpApiClients.HasPermission(client, "interact_admin_windows"))
        }

        windowControl := Map(
            "window_activate", true,
            "window_minimize", true,
            "window_maximize", true,
            "window_restore", true,
            "window_close", true,
            "window_move", true,
            "window_resize", true
        )

        windowRead := Map(
            "get_window_info", true,
            "get_window_list", true,
            "get_window_at_point", true,
            "get_foreground_window", true,
            "get_window_text", true
        )

        message := Map(
            "send_message", true,
            "post_message", true
        )

        processRead := Map(
            "get_processes", true,
            "get_process_list", true,
            "get_process_info", true
        )

        serviceRead := Map(
            "get_services", true,
            "get_service_list", true,
            "get_service_info", true,
            "get_service_status", true
        )

        systemRead := Map(
            "get_system_info", true
        )

        if (IsSet(UdpApiWinExt)) {
            pc := UdpApiWinExt.PermClass(c)
            if (pc == "read")
                return UdpApiClients.HasPermission(client, "winapi_window_read") || UdpApiClients.HasPermission(client, "winapi_commands")
            if (pc == "control")
                return UdpApiClients.HasPermission(client, "winapi_window_control") || UdpApiClients.HasPermission(client, "winapi_commands")
            if (pc == "message")
                return UdpApiClients.HasPermission(client, "winapi_message") || UdpApiClients.HasPermission(client, "winapi_commands")
            if (pc == "process")
                return UdpApiClients.HasPermission(client, "get_processes") || UdpApiClients.HasPermission(client, "winapi_commands")
        }

        if windowControl.Has(c) {
            return UdpApiClients.HasPermission(client, "winapi_window_control")
                || UdpApiClients.HasPermission(client, "winapi_commands")
        }

        if windowRead.Has(c) {
            return UdpApiClients.HasPermission(client, "winapi_window_read")
                || UdpApiClients.HasPermission(client, "winapi_commands")
        }

        if message.Has(c) {
            return UdpApiClients.HasPermission(client, "winapi_message")
                || UdpApiClients.HasPermission(client, "winapi_commands")
        }

        if processRead.Has(c) {
            return UdpApiClients.HasPermission(client, "get_processes")
                || UdpApiClients.HasPermission(client, "winapi_commands")
        }

        if serviceRead.Has(c) {
            return UdpApiClients.HasPermission(client, "get_services")
                || UdpApiClients.HasPermission(client, "winapi_commands")
        }

        if systemRead.Has(c) {
            return UdpApiClients.HasPermission(client, "get_system_info")
                || UdpApiClients.HasPermission(client, "winapi_commands")
        }

        return false
    }

    ; ------------------------------------------------------------------------
    ; Пользователь, время, контекст
    ; ------------------------------------------------------------------------
    static CheckUserConflict(client) {
        if UdpApiClients.HasPermission(client, "allow_override_user")
            return true

        if UdpApi.IsUserActive()
            return false

        return true
    }

    ; ------------------------------------------------------------------------
    ; Контекст и эффективные права
    ; ------------------------------------------------------------------------
    static GetActiveContext() {
        hwnd := 0
        try hwnd := WinExist("A")

        if (hwnd == 0)
            return "desktop"

        cls := ""
        try cls := WinGetClass("ahk_id " hwnd)

        desktopClasses := UdpApiServerSettings.GetString("DesktopWindowClasses", "Progman,WorkerW")
        for dc in StrSplit(desktopClasses, ",") {
            if (Trim(dc) == cls)
                return "desktop"
        }

        exe := ""
        try exe := WinGetProcessName("ahk_id " hwnd)

        return StrLower(exe)
    }

    static GetActiveSubContext(exe) {
        try {
            if IsSet(ContextResolver) {
                entry := ContextResolver.FindMatchingSubProfileEntry(exe)
                if IsObject(entry)
                    return entry.match
            }
        }
        return ""
    }

    static CheckEffectiveContext(client) {
        if (client.context_mode == "open")
            return true

        activeContext := UdpApiPermissions.GetActiveContext()

        for rule in client.context_rules {
            if (rule.enabled && rule.context == activeContext)
                return true
        }

        if (activeContext == "default")
            return true

        return false
    }

    static InvalidateCache(clientName := "") {
        if (clientName == "")
            UdpApiPermissions.EffectiveCache := Map()
        else if UdpApiPermissions.EffectiveCache.Has(clientName)
            UdpApiPermissions.EffectiveCache.Delete(clientName)
    }

    ; ------------------------------------------------------------------------
    ; Права скриншотов
    ; ------------------------------------------------------------------------
    static CheckScreenshotContextRestriction(client) {
        mode := "open"
        try mode := client.context_mode
        return (mode == "whitelist")
    }

    static CheckScreenshotMode(client, mode, space) {
        if !UdpApiPermissions.CheckEffectivePermission(client, "screenshot")
            return {ok: false, reason: "no_permission|screenshot required"}

        if !UdpApiPermissions.CheckEffectiveContext(client)
            return {ok: false, reason: "context_restricted|Active context not allowed"}

        restricted := UdpApiPermissions.CheckScreenshotContextRestriction(client)

        requestedSpace := StrLower(space)

        if (mode == "full")
            requestedSpace := "screen"
        else if (mode == "window")
            requestedSpace := "window"
        else if (mode == "client")
            requestedSpace := "client"

        if (requestedSpace == "")
            requestedSpace := "screen"

        if (restricted && requestedSpace == "screen")
            return {ok: false, reason: "context_restricted|Screen capture is not allowed for context-restricted client"}

        hasAnyModePermission := UdpApiPermissions.CheckEffectivePermission(client, "screenshot_screen")
            || UdpApiPermissions.CheckEffectivePermission(client, "screenshot_window")
            || UdpApiPermissions.CheckEffectivePermission(client, "screenshot_client")

        if (hasAnyModePermission) {
            if (requestedSpace == "screen" && !UdpApiPermissions.CheckEffectivePermission(client, "screenshot_screen"))
                return {ok: false, reason: "no_permission|screenshot_screen required"}

            if (requestedSpace == "window" && !UdpApiPermissions.CheckEffectivePermission(client, "screenshot_window"))
                return {ok: false, reason: "no_permission|screenshot_window required"}

            if (requestedSpace == "client" && !UdpApiPermissions.CheckEffectivePermission(client, "screenshot_client"))
                return {ok: false, reason: "no_permission|screenshot_client required"}
        }

        if (requestedSpace == "window" || requestedSpace == "client") {
            if (WinExist("A") == 0)
                return {ok: false, reason: "no_active_window|No active window"}
        }

        return {ok: true, reason: ""}
    }

    ; ------------------------------------------------------------------------
    ; Мышь
    ; ------------------------------------------------------------------------
    static CheckMousePermission(client, macroText) {
        if !RegExMatch(macroText, "i)Mouse\s*\(")
            return {ok: true, degraded: ""}

        hasMove := UdpApiClients.HasPermission(client, "mouse_move")
        hasClick := UdpApiClients.HasPermission(client, "mouse_click")
        hasDrag := UdpApiClients.HasPermission(client, "mouse_drag")

        if (!hasMove && !hasClick && !hasDrag)
            return {ok: false, degraded: ""}

        hasButton := RegExMatch(macroText, "i)Mouse\s*\([^)]*,\s*(LButton|RButton|MButton|XButton1|XButton2)\s*[,)]")
        hasDownUp := RegExMatch(macroText, "i)\b(down|up)\b")

        if (hasDownUp && !hasDrag)
            return {ok: false, degraded: ""}

        if (hasButton && !hasClick && !hasDrag) {
            stripped := RegExReplace(
                macroText,
                "i)Mouse\s*\(([^,]+),([^,]+),\s*(LButton|RButton|MButton|XButton1|XButton2)\s*([,)])",
                "Mouse($1,$2$4"
            )
            return {ok: true, degraded: stripped}
        }

        return {ok: true, degraded: ""}
    }

    static SubstituteArgs(macroText, args) {
        if (args.Length == 0)
            return macroText

        result := macroText

        if (args.Length >= 1) {
            result := StrReplace(result, "{arg}", args[1])
            result := StrReplace(result, "{arg1}", args[1])
        }

        Loop 9 {
            idx := A_Index
            if (idx <= args.Length)
                result := StrReplace(result, "{arg" idx "}", args[idx])
        }

        return result
    }

    ; ------------------------------------------------------------------------
    ; Валидация макросов
    ; ------------------------------------------------------------------------
    static ValidateMacro(client, macroText, isPureFileRun := false) {
        result := {ok: true, reason: "", degraded: "", mouseStripped: ""}

        if UdpApiPermissions._HasForbiddenLoop(macroText) {
            result.ok := false
            result.reason := "forbidden_loop|Markers [Nx-1], [Nx0], [0] at end are forbidden"
            return result
        }

        if UdpApiPermissions._HasBlockedKey(client, macroText) {
            blocked := UdpApiPermissions._FindBlockedKey(client, macroText)
            result.ok := false
            result.reason := "blocked_key|Key '" blocked "' is blocked for this client"
            return result
        }

        mouseCheck := UdpApiPermissions.CheckMousePermission(client, macroText)
        if (!mouseCheck.ok) {
            result.ok := false
            result.reason := "no_permission|mouse_move/mouse_click/mouse_drag required"
            return result
        }

        if (mouseCheck.degraded != "") {
            result.degraded := "mouse_stripped"
            result.mouseStripped := mouseCheck.degraded
        }

        if UdpApiPermissions._HasFileRunAdmin(macroText) {
            if !UdpApiClients.HasPermission(client, "filerun_admin")
                result.degraded := "filerun_no_admin"
        }

        if UdpApiPermissions._HasSystemCommand(macroText) {
            if !UdpApiClients.HasPermission(client, "system_commands") {
                result.ok := false
                result.reason := "no_permission|system_commands permission required"
                return result
            }
        }

        if (!isPureFileRun) {
            adminCheck := UdpApiPermissions._CheckAdminWindows(client)
            if !adminCheck {
                result.ok := false
                result.reason := "admin_window|Active window is elevated"
                return result
            }
        }

        return result
    }

    static _HasForbiddenLoop(macroText) {
        if RegExMatch(macroText, "i)\[\d+x-1\]\s*$")
            return true
        if RegExMatch(macroText, "i)\[\d+x0\]\s*$")
            return true
        if RegExMatch(macroText, "i)\[0\]\s*$")
            return true
        if RegExMatch(macroText, "i)\[-1\]\s*$")
            return true
        return false
    }

    static _HasBlockedKey(client, macroText) {
        if (client.blocked_keys.Length == 0)
            return false

        return (UdpApiPermissions._FindBlockedKey(client, macroText) != "")
    }

    static _FindBlockedKey(client, macroText) {
        parts := MacroEngine.SplitString(macroText)

        for part in parts {
            partLow := StrLower(Trim(part))
            for blocked in client.blocked_keys {
                if InStr(partLow, blocked)
                    return blocked
            }
        }

        return ""
    }

    static _HasFileRunAdmin(macroText) {
        return RegExMatch(macroText, "i)'[^']+'\s*1")
    }

    static _HasSystemCommand(macroText) {
        sysCmds := ["HotkeyReload", "HotkeyOpenSettings", "AddNewProfile", "AddNewSubProfile"]
        parts := MacroEngine.SplitString(macroText)

        for part in parts {
            partTrimmed := Trim(part)
            for cmd in sysCmds {
                if (partTrimmed == cmd)
                    return true
            }
        }

        return false
    }

    static _CheckAdminWindows(client) {
        if UdpApiClients.HasPermission(client, "interact_admin_windows")
            return true

        hwnd := WinExist("A")
        if (hwnd == 0)
            return true

        return !UdpApiPermissions._IsProcessElevated(hwnd)
    }

    static _IsProcessElevated(hwnd) {
        pid := 0
        try pid := WinGetPID("ahk_id " hwnd)
        catch
            return false

        if (pid == 0)
            return false

        return UdpApiPermissions._IsPidElevated(pid)
    }

    static _IsPidElevated(pid) {
        hProcess := DllCall("OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")
        if (hProcess == 0)
            return false

        hToken := 0
        if (DllCall("advapi32\OpenProcessToken", "Ptr", hProcess, "UInt", 0x0008, "Ptr*", &hToken) == 0) {
            DllCall("CloseHandle", "Ptr", hProcess)
            return false
        }

        elevation := Buffer(4, 0)
        retLen := 0
        res := DllCall("advapi32\GetTokenInformation", "Ptr", hToken, "Int", 20, "Ptr", elevation, "UInt", 4, "UInt*", &retLen)

        elevated := false
        if (res != 0)
            elevated := (NumGet(elevation, 0, "UInt") != 0)

        DllCall("CloseHandle", "Ptr", hToken)
        DllCall("CloseHandle", "Ptr", hProcess)

        return elevated
    }

    static _IsPointOverAdminWindow(x, y) {
        pt := Buffer(8, 0)
        NumPut("Int", x, pt, 0)
        NumPut("Int", y, pt, 4)

        hwnd := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")
        if (hwnd == 0)
            return false

        return UdpApiPermissions._IsProcessElevated(hwnd)
    }

    static CheckMouseTargetAdmin(client, macroText) {
        if UdpApiClients.HasPermission(client, "interact_admin_windows")
            return true

        if !RegExMatch(macroText, "i)Mouse\s*\(\s*(-?\d+)\s*,\s*(-?\d+)", &m)
            return true

        mx := Integer(m[1])
        my := Integer(m[2])

        if UdpApiPermissions._IsPointOverAdminWindow(mx, my)
            return false

        return true
    }

    static StripAdminFromFileRun(macroText) {
        return RegExReplace(macroText, "i)('[^']*')\s*1", "$1 0")
    }
}
