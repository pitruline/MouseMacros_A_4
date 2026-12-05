; ============================================================================
;  UdpApiCommands.ahk — маршрутизация команд
; ============================================================================
class UdpApiCommands {
    static MacroChunks := Map()
    static LastCommand := ""

    static Route(client, body, requestId, sock, addr) {
        try {
            UdpApiCommands.LastCommand := ""
            UdpApiCommands._RouteInner(client, body, requestId, sock, addr)
        } catch as e {
            Logger.Error("UdpApiCommands", "Route EXCEPTION: " e.Message)
            try UdpApi._Send(sock, addr, "ERR|" requestId "|internal_error|" e.Message)
        }
    }

    static _RouteInner(client, body, requestId, sock, addr) {
        body := RTrim(body, "`r`n")
        if (body == "")
            return
        cmdParts := StrSplit(body, "|", , 2)
        cmd := StrLower(Trim(cmdParts.Length > 0 ? cmdParts[1] : ""))
        args := (cmdParts.Length > 1) ? cmdParts[2] : ""
        UdpApiCommands.LastCommand := cmd
        if (cmd == "macro") {
            UdpApiCommands._HandleMacro(client, args, requestId, sock, addr, [])
        } else if (cmd == "exec_key_client") {
            UdpApiCommands._HandleExecKeyClient(client, args, requestId, sock, addr)
        } else if (cmd == "exec_key_main") {
            UdpApiCommands._HandleExecKeyMain(client, args, requestId, sock, addr)
        } else if (cmd == "exec_mmf") {
            UdpApiCommands._HandleExecMmf(client, args, requestId, sock, addr)
        } else if (cmd == "set_macro") {
            UdpApiCommands._HandleSetMacro(client, args, requestId, sock, addr)
        } else if (cmd == "set_binding") {
            UdpApiCommands._HandleSetBinding(client, args, requestId, sock, addr)
        } else if (cmd == "screenshot") {
            UdpApiCommands._HandleScreenshot(client, args, requestId, sock, addr)
        } else if (cmd == "save_area") {
            UdpApiCommands._HandleSaveArea(client, args, requestId, sock, addr)
        } else if (cmd == "stop") {
            UdpApiCommands._HandleStop(client, args, requestId, sock, addr)
        } else if (cmd == "queue_status") {
            UdpApiCommands._HandleQueueStatus(client, requestId, sock, addr)
        } else if (cmd == "get") {
            UdpApiCommands._HandleGet(client, args, requestId, sock, addr)
        } else if (cmd == "ping") {
            UdpApi._Send(sock, addr, "PONG|" requestId "|" FormatTime(, "yyyy-MM-dd HH:mm:ss"))
        } else if (cmd == "winapi") {
            UdpApiWinApi.Handle(client, args, requestId, sock, addr)
        } else if (cmd == "subscribe") {
            UdpApiSubscriptions.Handle(client, args, requestId, sock, addr, true)
        } else if (cmd == "unsubscribe") {
            UdpApiSubscriptions.Handle(client, args, requestId, sock, addr, false)
        } else if (cmd == "release") {
            UdpApiHold.HandleRelease(client, args, requestId, sock, addr)
        } else {
            UdpApi._Send(sock, addr, "ERR|" requestId "|unknown_command|Unknown command: " cmd)
        }
    }

    ; Проверка права. При отсутствии отправляет клиенту ERR|no_permission и возвращает false.
    static _Require(client, perm, requestId, sock, addr) {
        if UdpApiClients.HasPermission(client, perm)
            return true
        UdpApi._Send(sock, addr, "ERR|" requestId "|no_permission|" perm " required")
        return false
    }

    static _CheckPreConditions(client, cmd, args, requestId, sock, addr) {
        cmdKey := cmd
        if (cmd == "get" && args != "") {
            getParts := StrSplit(args, "|")
            what := (getParts.Length > 0) ? StrLower(getParts[1]) : ""
            cmdKey := "get|" what
        }
        for sc in UdpApiPermissions.SafeCommands {
            if (cmdKey == sc)
                return true
        }
        if !UdpApiPermissions.CheckEffectiveContext(client) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|context_not_allowed|Active window is not in allowed contexts")
            UdpApiLogs.LogPolicy(client.name, "context_not_allowed", "cmd=" cmd)
            return false
        }
        return true
    }

    static _DetectFileRun(macroText) {
        macroText := Trim(macroText)
        semiPos := InStr(macroText, ";")
        if (semiPos > 1)
            macroText := Trim(SubStr(macroText, 1, semiPos - 1))
        if RegExMatch(macroText, "^'([^']*)'\s*([01])?\s*$", &m) {
            path := Trim(m[1])
            suffix := ""
            try suffix := m[2]
            runMode := ""
            if (suffix == "1")
                runMode := "admin"
            else if (suffix == "0")
                runMode := "user"
            return {isFileRun: true, mixed: false, path: path, runMode: runMode}
        }
        if (InStr(macroText, "'") && InStr(macroText, ",")) {
            if RegExMatch(macroText, "'[^']*'")
                return {isFileRun: true, mixed: true, path: "", runMode: ""}
        }
        return {isFileRun: false, mixed: false, path: "", runMode: ""}
    }

    static _HandleMacro(client, macroText, requestId, sock, addr, macroArgs := []) {
        if !UdpApiCommands._CheckPreConditions(client, "macro", macroText, requestId, sock, addr)
            return
        if !UdpApiCommands._Require(client, "exec_raw_macro", requestId, sock, addr)
            return
        if !UdpApiPermissions.CheckUserConflict(client) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|user_active|User is active, macro rejected")
            return
        }
        macroText := UdpApiPermissions.SubstituteArgs(macroText, macroArgs)
        macroText := UdpApiCommands._ExtractAllTexts(macroText)
        frInfo := UdpApiCommands._DetectFileRun(macroText)
        if (frInfo.isFileRun) {
            if (frInfo.mixed) {
                UdpApi._Send(sock, addr, "ERR|" requestId "|filerun_mixed|FileRun cannot be combined with other steps")
                UdpApiLogs.LogError(client.name, "FILERUN_MIXED: " macroText, requestId)
                return
            }
            frFull := PathUtil.Resolve(frInfo.path)
            hash := FileHasher.Sha256(frFull)
            isTrusted := (hash != "") && TrustStore.IsTrusted(frFull, hash)
            if (!isTrusted) {
                UdpApi._Send(sock, addr, "ERR|" requestId "|untrusted_filerun|File not trusted")
                UdpApiLogs.LogError(client.name, "UNTRUSTED_FILERUN: " frInfo.path, requestId)
                return
            }
        }
        validation := UdpApiPermissions.ValidateMacro(client, macroText, frInfo.isFileRun)
        if !validation.ok {
            UdpApi._Send(sock, addr, "ERR|" requestId "|" validation.reason)
            UdpApiLogs.LogError(client.name, "VALIDATION: " validation.reason, requestId)
            return
        }
        if (validation.mouseStripped != "") {
            ; Нет mouse_click/mouse_drag: выполняем макрос без кнопок мыши (только перемещение).
            macroText := validation.mouseStripped
            UdpApiLogs.LogPolicy(client.name, "mouse_clicks_stripped", "req=" requestId)
        }
        if (validation.degraded == "filerun_no_admin")
            macroText := UdpApiPermissions.StripAdminFromFileRun(macroText)
        if !UdpApiPermissions.CheckMouseTargetAdmin(client, macroText) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|admin_window_at_point|Mouse target over elevated window")
            return
        }
        UdpApi.EnqueueMacro(client, macroText, requestId, sock, addr)
    }

    static _HandleExecKeyClient(client, args, requestId, sock, addr) {
        if !UdpApiCommands._CheckPreConditions(client, "exec_key_client", args, requestId, sock, addr)
            return
        if !UdpApiCommands._Require(client, "exec_client_key", requestId, sock, addr)
            return
        if !UdpApiPermissions.CheckUserConflict(client) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|user_active|User is active")
            return
        }
        parts := StrSplit(args, "|")
        keyName := (parts.Length > 0) ? parts[1] : ""
        macroArgs := []
        Loop parts.Length - 1 {
            ; Кавычки НЕ снимаем — они часть данных.
            ; "текст" → текстовый шаг после _ExtractAllTexts
            ; клавиша → клавиша/действие как есть
            macroArgs.Push(parts[A_Index + 1])
        }
        settingsPath := UdpApiClients.GetClientSettingsPath(client)
        if !FileExist(settingsPath) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|no_settings|Client settings.ini not found")
            return
        }
        value := UdpApiCommands._FindKeyInClientSettings(settingsPath, keyName)
        if (value == "") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|key_not_found|Key '" keyName "' not found")
            return
        }
        UdpApiCommands._HandleMacro(client, value, requestId, sock, addr, macroArgs)
    }

    static _HandleExecKeyMain(client, keyName, requestId, sock, addr) {
        if !UdpApiCommands._CheckPreConditions(client, "exec_key_main", keyName, requestId, sock, addr)
            return
        if !UdpApiCommands._Require(client, "exec_main_key", requestId, sock, addr)
            return
        if !UdpApiPermissions.CheckUserConflict(client) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|user_active|User is active")
            return
        }
        res := TargetResolver.Resolve(keyName)
        if (res.value == "") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|key_not_found|Key '" keyName "' not found")
            return
        }
        UdpApiCommands._HandleMacro(client, res.value, requestId, sock, addr, [])
    }

    static _HandleExecMmf(client, fileName, requestId, sock, addr) {
        if !UdpApiCommands._CheckPreConditions(client, "exec_mmf", fileName, requestId, sock, addr)
            return
        if !UdpApiCommands._Require(client, "exec_mmf", requestId, sock, addr)
            return
        if !UdpApiPermissions.CheckUserConflict(client) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|user_active|User is active")
            return
        }
        safeName := UdpApiPath.SafeFileName(fileName)
        if (safeName == "") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_name|Invalid file name")
            return
        }
        mmfDir := UdpApiClients.GetClientDir(client) "\Macros"
        filePath := mmfDir "\" safeName
        if !RegExMatch(safeName, "i)\.mmf$")
            filePath .= ".mmf"
        if !FileExist(filePath) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|file_not_found|MMF file not found: " safeName)
            return
        }
        try {
            content := FileRead(filePath, "UTF-8")
            macroInline := "MacroInline(" content ")"
            UdpApiCommands._HandleMacro(client, macroInline, requestId, sock, addr, [])
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|read_error|" e.Message)
        }
    }

    static _HandleSetMacro(client, args, requestId, sock, addr) {
        if !UdpApiClients.HasPermission(client, "write_folders") || !UdpApiClients.HasPermission(client, "exec_mmf") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|no_permission|write_folders+exec_mmf required")
            return
        }
        parts := StrSplit(args, "|", , 4)
        if (parts.Length < 4) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|SET_MACRO needs: name|chunk_id|total_chunks|data")
            return
        }
        fileName := UdpApiPath.SafeFileName(parts[1])
        if (fileName == "") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_name|Invalid file name")
            return
        }
        chunkId := 0
        totalChunks := 0
        chunkData := parts[4]
        if (!IsInteger(parts[2]) || !IsInteger(parts[3])) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|chunk_id and total_chunks must be integers")
            return
        }
        chunkId := Integer(parts[2])
        totalChunks := Integer(parts[3])
        if (chunkId < 1 || chunkId > totalChunks) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|chunk_id out of range")
            return
        }
        chunkKey := client.name "|" fileName
        if !UdpApiCommands.MacroChunks.Has(chunkKey)
            UdpApiCommands.MacroChunks[chunkKey] := Map()
        chunkMap := UdpApiCommands.MacroChunks[chunkKey]
        chunkMap[chunkId] := chunkData
        if (chunkMap.Count < totalChunks) {
            UdpApi._Send(sock, addr, "OK|" requestId "|chunk_received|" chunkId "/" totalChunks)
            return
        }
        fullContent := ""
        Loop totalChunks {
            if !chunkMap.Has(A_Index) {
                UdpApi._Send(sock, addr, "ERR|" requestId "|missing_chunk|Chunk " A_Index " missing")
                UdpApiCommands.MacroChunks.Delete(chunkKey)
                return
            }
            fullContent .= chunkMap[A_Index]
        }
        UdpApiCommands.MacroChunks.Delete(chunkKey)
        if (StrLen(fullContent) > UdpApi.Settings["MaxMmfSize"]) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|too_large|MMF content exceeds max size")
            return
        }
        mmfDir := UdpApiClients.GetClientDir(client) "\Macros"
        if !DirExist(mmfDir)
            DirCreate(mmfDir)
        filePath := mmfDir "\" fileName
        if !RegExMatch(fileName, "i)\.mmf$")
            filePath .= ".mmf"
        try {
            if FileExist(filePath)
                FileDelete(filePath)
            FileAppend(fullContent, filePath, "UTF-8")
            UdpApi._Send(sock, addr, "OK|" requestId "|saved|" filePath)
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|write_error|" e.Message)
        }
    }

    static _HandleSetBinding(client, args, requestId, sock, addr) {
        if !UdpApiCommands._Require(client, "write_client_bindings", requestId, sock, addr)
            return
        parts := StrSplit(args, "|", , 3)
        if (parts.Length < 3) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|SET_BINDING needs: section|key|value")
            return
        }
        settingsPath := UdpApiClients.GetClientSettingsPath(client)
        try {
            UdpApiCommands._WriteToClientSettings(settingsPath, parts[1], parts[2], parts[3])
            UdpApi._Send(sock, addr, "OK|" requestId "|binding_saved")
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|write_error|" e.Message)
        }
    }

    static _HandleScreenshot(client, args, requestId, sock, addr) {
        if !UdpApiCommands._CheckPreConditions(client, "screenshot", args, requestId, sock, addr)
            return
        parts := StrSplit(args, "|")
        mode := StrLower(parts.Length > 0 ? Trim(parts[1]) : "")
        cacheDir := UdpApiClients.GetClientCacheDir(client)
        if !DirExist(cacheDir)
            DirCreate(cacheDir)
        if (mode == "full") {
            access := UdpApiPermissions.CheckScreenshotMode(client, "full", "screen")
            if (!access.ok) {
                UdpApiCommands._DenyScreenshot(client, args, requestId, sock, addr, access.reason)
                return
            }
            b := UdpApiSystemInfo.GetVirtualScreenBounds()
            filePath := UdpApiCommands._CaptureScreenshotFile(client, cacheDir, b.x, b.y, b.w, b.h, "full")
            if (filePath != "")
                UdpApi._Send(sock, addr, "OK|" requestId "|" filePath)
            else
                UdpApi._Send(sock, addr, "ERR|" requestId "|capture_failed|Screenshot failed")
            return
        }
        if (mode == "window") {
            access := UdpApiPermissions.CheckScreenshotMode(client, "window", "window")
            if (!access.ok) {
                UdpApiCommands._DenyScreenshot(client, args, requestId, sock, addr, access.reason)
                return
            }
            bounds := UdpApiSystemInfo.GetActiveWindowBounds()
            if (bounds == "") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|no_active_window|No active window")
                return
            }
            filePath := UdpApiCommands._CaptureScreenshotFile(client, cacheDir, bounds.x, bounds.y, bounds.w, bounds.h, "window")
            if (filePath == "") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|capture_failed|Screenshot failed")
                return
            }
            UdpApiCommands._SendScreenshotExtended(
                sock, addr, requestId, filePath,
                "window", "window", 0,
                bounds.w "x" bounds.h,
                bounds.x, bounds.y, bounds.w, bounds.h,
                false, false
            )
            return
        }
        if (mode == "hwnd") {
            ; SCREENSHOT|hwnd|<hwnd>: любое окно без активации (PrintWindow)
            if (!IsSet(UdpApiWinExt) || parts.Length < 2) {
                UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|Use: SCREENSHOT|hwnd|<hwnd>")
                return
            }
            UdpApiWinExt.HandleWindowShot(client, parts[2], cacheDir, requestId, sock, addr)
            return
        }
        if (mode == "client") {
            access := UdpApiPermissions.CheckScreenshotMode(client, "client", "client")
            if (!access.ok) {
                UdpApiCommands._DenyScreenshot(client, args, requestId, sock, addr, access.reason)
                return
            }
            bounds := UdpApiSystemInfo.GetActiveClientAreaBounds()
            if (bounds == "") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|no_active_window|No active client area")
                return
            }
            filePath := UdpApiCommands._CaptureScreenshotFile(client, cacheDir, bounds.x, bounds.y, bounds.w, bounds.h, "client")
            if (filePath == "") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|capture_failed|Screenshot failed")
                return
            }
            UdpApiCommands._SendScreenshotExtended(
                sock, addr, requestId, filePath,
                "client", "client", 0,
                bounds.w "x" bounds.h,
                bounds.x, bounds.y, bounds.w, bounds.h,
                false, false
            )
            return
        }
        if (mode == "area") {
            if (parts.Length < 2) {
                UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|Use: SCREENSHOT|area|x1,y1,x2,y2")
                return
            }
            coords := Trim(parts[2])
            space := (parts.Length >= 3) ? StrLower(Trim(parts[3])) : "screen"
            if (space != "screen" && space != "window" && space != "client") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|space must be screen, window or client")
                return
            }
            access := UdpApiPermissions.CheckScreenshotMode(client, "area", space)
            if (!access.ok) {
                UdpApiCommands._DenyScreenshot(client, args, requestId, sock, addr, access.reason)
                return
            }
            if !RegExMatch(coords, "^(-?\d+),(-?\d+),(-?\d+),(-?\d+)$", &m) {
                UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|Coordinates must be x1,y1,x2,y2")
                return
            }
            x1 := Integer(m[1])
            y1 := Integer(m[2])
            x2 := Integer(m[3])
            y2 := Integer(m[4])
            w := Abs(x2 - x1)
            h := Abs(y2 - y1)
            if (w <= 0 || h <= 0) {
                UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|Area is empty")
                return
            }
            minX := Min(x1, x2)
            minY := Min(y1, y2)
            if (space == "screen") {
                if (parts.Length == 2) {
                    filePath := UdpApiCommands._CaptureScreenshotFile(client, cacheDir, minX, minY, w, h, "area")
                    if (filePath != "")
                        UdpApi._Send(sock, addr, "OK|" requestId "|" filePath)
                    else
                        UdpApi._Send(sock, addr, "ERR|" requestId "|capture_failed|Area capture failed")
                    return
                }
                bounds := UdpApiSystemInfo.GetVirtualScreenBounds()
                fit := UdpApiCommands._FitRectToSpace(minX, minY, w, h, bounds)
                filePath := UdpApiCommands._CaptureScreenshotFile(client, cacheDir, fit.x, fit.y, fit.w, fit.h, "area")
                if (filePath == "") {
                    UdpApi._Send(sock, addr, "ERR|" requestId "|capture_failed|Area capture failed")
                    return
                }
                UdpApiCommands._SendScreenshotExtended(
                    sock, addr, requestId, filePath,
                    "area", "screen", 0,
                    coords,
                    fit.x, fit.y, fit.w, fit.h,
                    fit.was_clipped, fit.was_shifted
                )
                return
            }
            bounds := ""
            if (space == "window")
                bounds := UdpApiSystemInfo.GetActiveWindowBounds()
            else
                bounds := UdpApiSystemInfo.GetActiveClientAreaBounds()
            if (bounds == "") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|no_active_window|No active window")
                return
            }
            screenX := bounds.x + minX
            screenY := bounds.y + minY
            fit := UdpApiCommands._FitRectToSpace(screenX, screenY, w, h, bounds)
            filePath := UdpApiCommands._CaptureScreenshotFile(client, cacheDir, fit.x, fit.y, fit.w, fit.h, "area")
            if (filePath == "") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|capture_failed|Area capture failed")
                return
            }
            UdpApiCommands._SendScreenshotExtended(
                sock, addr, requestId, filePath,
                "area", space, 0,
                coords,
                fit.x, fit.y, fit.w, fit.h,
                fit.was_clipped, fit.was_shifted
            )
            return
        }
        if (mode == "cursor") {
            anchorText := (parts.Length >= 2) ? Trim(parts[2]) : "0"
            if (anchorText == "")
                anchorText := "0"
            if !RegExMatch(anchorText, "^[0-4]$") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|anchor must be 0, 1, 2, 3 or 4")
                return
            }
            anchor := Integer(anchorText)
            sizeText := ""
            space := "screen"
            if (parts.Length >= 4) {
                sizeText := Trim(parts[3])
                space := StrLower(Trim(parts[4]))
            } else if (parts.Length == 3) {
                third := Trim(parts[3])
                if (third == "screen" || third == "window" || third == "client") {
                    space := third
                    sizeText := ""
                } else {
                    sizeText := third
                    space := "screen"
                }
            }
            if (space != "screen" && space != "window" && space != "client") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|space must be screen, window or client")
                return
            }
            access := UdpApiPermissions.CheckScreenshotMode(client, "cursor", space)
            if (!access.ok) {
                UdpApiCommands._DenyScreenshot(client, args, requestId, sock, addr, access.reason)
                return
            }
            cursor := UdpApiSystemInfo.GetCursorPos()
            monitorBounds := UdpApiSystemInfo.GetMonitorAtPoint(cursor.x, cursor.y)
            bounds := ""
            if (space == "screen") {
                spaceMode := StrLower(UdpApiServerSettings.GetString("ScreenshotCursorSpaceMode", "monitor"))
                if (spaceMode == "virtual")
                    bounds := UdpApiSystemInfo.GetVirtualScreenBounds()
                else
                    bounds := monitorBounds
            } else if (space == "window") {
                bounds := UdpApiSystemInfo.GetActiveWindowBounds()
            } else {
                bounds := UdpApiSystemInfo.GetActiveClientAreaBounds()
            }
            if (bounds == "") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|no_active_window|No active window")
                return
            }
            wasClipped := false
            reqW := 0
            reqH := 0
            pctW := 0
            pctH := 0
            requestedSize := ""
            if (sizeText == "") {
                def := UdpApiClients.GetScreenshotCursorDefaultSize(client, monitorBounds)
                reqW := def.w
                reqH := def.h
                pctW := def.pct_w
                pctH := def.pct_h
                requestedSize := "default"
            } else {
                parsed := UdpApiCommands._ParseCursorSize(sizeText, bounds)
                if (!parsed.ok) {
                    UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|Bad size format")
                    return
                }
                reqW := parsed.w
                reqH := parsed.h
                pctW := parsed.pct_w
                pctH := parsed.pct_h
                requestedSize := sizeText
            }
            limitsPx := UdpApiClients.GetScreenshotCursorLimitsPx(client, monitorBounds)
            if (limitsPx.max_width > 0 && reqW > limitsPx.max_width) {
                reqW := limitsPx.max_width
                wasClipped := true
            }
            if (limitsPx.max_height > 0 && reqH > limitsPx.max_height) {
                reqH := limitsPx.max_height
                wasClipped := true
            }
            serverW := UdpApiServerSettings.GetInt("ScreenshotCursorMaxWidth", 4096)
            serverH := UdpApiServerSettings.GetInt("ScreenshotCursorMaxHeight", 4096)
            serverPercent := UdpApiServerSettings.GetInt("ScreenshotCursorMaxPercent", 100)
            if (serverW > 0 && reqW > serverW) {
                reqW := serverW
                wasClipped := true
            }
            if (serverH > 0 && reqH > serverH) {
                reqH := serverH
                wasClipped := true
            }
            if (serverPercent > 0) {
                if (pctW > serverPercent) {
                    reqW := Max(1, Round(bounds.w * serverPercent / 100))
                    wasClipped := true
                }
                if (pctH > serverPercent) {
                    reqH := Max(1, Round(bounds.h * serverPercent / 100))
                    wasClipped := true
                }
            }
            reqW := Max(1, Integer(reqW))
            reqH := Max(1, Integer(reqH))
            pos := UdpApiCommands._CalcAnchorPos(anchor, cursor.x, cursor.y, reqW, reqH)
            fit := UdpApiCommands._FitRectToSpace(pos.x, pos.y, reqW, reqH, bounds)
            if (fit.was_clipped)
                wasClipped := true
            filePath := UdpApiCommands._CaptureScreenshotFile(client, cacheDir, fit.x, fit.y, fit.w, fit.h, "cursor")
            if (filePath == "") {
                UdpApi._Send(sock, addr, "ERR|" requestId "|capture_failed|Screenshot failed")
                return
            }
            UdpApiCommands._SendScreenshotExtended(
                sock, addr, requestId, filePath,
                "cursor", space, anchor,
                requestedSize,
                fit.x, fit.y, fit.w, fit.h,
                wasClipped, fit.was_shifted
            )
            return
        }
        UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|Use: SCREENSHOT|full | window | client | area|... | cursor|anchor|size|space")
    }

    static _ParseCursorSize(sizeStr, bounds) {
        s := Trim(sizeStr)
        if (s == "")
            return {ok: false}
        s := RegExReplace(s, "i)\s*x\s*", ",")
        s := StrReplace(s, " ", "")
        if !InStr(s, ",")
            s .= "," s
        arr := StrSplit(s, ",")
        if (arr.Length != 2)
            return {ok: false}
        baseW := Max(1, Integer(bounds.w))
        baseH := Max(1, Integer(bounds.h))
        wParse := UdpApiCommands._ParseSizeDimension(arr[1], baseW)
        if (!wParse.ok)
            return {ok: false}
        hParse := UdpApiCommands._ParseSizeDimension(arr[2], baseH)
        if (!hParse.ok)
            return {ok: false}
        return {
            ok: true,
            w: wParse.px,
            h: hParse.px,
            pct_w: wParse.pct,
            pct_h: hParse.pct
        }
    }

    static _ParseSizeDimension(token, base) {
        token := Trim(token)
        if (token == "")
            return {ok: false, px: 0, pct: 0}
        isPct := false
        if (SubStr(token, -1) == "%") {
            isPct := true
            token := SubStr(token, 1, StrLen(token) - 1)
        }
        if !IsNumber(token)
            return {ok: false, px: 0, pct: 0}
        val := Number(token)
        if (val <= 0)
            return {ok: false, px: 0, pct: 0}
        if (isPct) {
            px := Max(1, Round(base * val / 100))
            return {ok: true, px: px, pct: val}
        }
        return {ok: true, px: Max(1, Round(val)), pct: 0}
    }

    static _CalcAnchorPos(anchor, cx, cy, w, h) {
        cx := Integer(cx)
        cy := Integer(cy)
        w := Integer(w)
        h := Integer(h)
        if (anchor == 1)
            return {x: cx, y: cy}
        if (anchor == 2)
            return {x: cx - w, y: cy}
        if (anchor == 3)
            return {x: cx - w, y: cy - h}
        if (anchor == 4)
            return {x: cx, y: cy - h}
        return {x: Round(cx - w / 2), y: Round(cy - h / 2)}
    }

    static _FitRectToSpace(x, y, w, h, bounds) {
        x := Integer(x)
        y := Integer(y)
        w := Max(1, Integer(w))
        h := Max(1, Integer(h))
        bx := Integer(bounds.x)
        by := Integer(bounds.y)
        bw := Max(1, Integer(bounds.w))
        bh := Max(1, Integer(bounds.h))
        wasClipped := false
        wasShifted := false
        if (w > bw) {
            w := bw
            x := bx
            wasClipped := true
        }
        if (h > bh) {
            h := bh
            y := by
            wasClipped := true
        }
        oldX := x
        oldY := y
        if (x < bx)
            x := bx
        if (y < by)
            y := by
        if (x + w > bx + bw)
            x := bx + bw - w
        if (y + h > by + bh)
            y := by + bh - h
        if (x != oldX || y != oldY)
            wasShifted := true
        return {
            x: x,
            y: y,
            w: w,
            h: h,
            was_shifted: wasShifted,
            was_clipped: wasClipped
        }
    }

    static _CaptureScreenshotFile(client, cacheDir, x, y, w, h, tag := "") {
        x := Integer(x)
        y := Integer(y)
        w := Integer(w)
        h := Integer(h)
        if (w <= 0 || h <= 0)
            return ""
        stamp := FormatTime(, "yyyy-MM-dd_HHmmss")
        fileName := stamp
        if (tag != "")
            fileName .= "_" tag
        fileName .= "_" w "x" h ".png"
        filePath := cacheDir "\" fileName
        if ConditionalMacroScreen.Capture(x, y, w, h, filePath, UdpApiServerSettings.GetInt("ScreenshotCursor", 1) != 0) {
            ; Очистка кеша не должна влиять на ответ: путь возвращается всегда.
            try UdpApiCommands._CleanCache(client, cacheDir, filePath)
            catch as e
                try Logger.Error("UdpApi", "Очистка кеша скриншотов: " e.Message)
            return filePath
        }
        return ""
    }

    static _DenyScreenshot(client, args, requestId, sock, addr, reason) {
        UdpApi._Send(sock, addr, "ERR|" requestId "|" reason)
        code := StrSplit(reason, "|")[1]
        if (code == "context_restricted" || code == "context_not_allowed" || code == "no_permission" || code == "policy_denied")
            UdpApiLogs.LogPolicy(client.name, code, "SCREENSHOT|" args)
    }

    static _SendScreenshotExtended(sock, addr, requestId, filePath, mode, space, anchor, requestedSize, actualX, actualY, actualW, actualH, wasClipped, wasShifted) {
        json := Map(
            "path", filePath,
            "mode", mode,
            "space", space,
            "anchor", anchor,
            "requested_size", requestedSize,
            "actual_x", actualX,
            "actual_y", actualY,
            "actual_width", actualW,
            "actual_height", actualH,
            "was_clipped", wasClipped ? true : false,
            "was_shifted", wasShifted ? true : false
        )
        UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(json))
    }

    static _HandleSaveArea(client, args, requestId, sock, addr) {
        if !UdpApiClients.HasPermission(client, "screenshot") || !UdpApiClients.HasPermission(client, "write_folders") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|no_permission|screenshot+write_folders required")
            return
        }
        parts := StrSplit(args, "|")
        if (parts.Length < 2) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|SAVE_AREA needs: coords|name")
            return
        }
        if !RegExMatch(parts[1], "^(-?\d+),(-?\d+),(-?\d+),(-?\d+)$", &m) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_coords|Format: x1,y1,x2,y2")
            return
        }
        safeName := UdpApiPath.SafeFileName(parts[2])
        if (safeName == "") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_name|Invalid area name")
            return
        }
        imgDir := UdpApiClients.GetClientDir(client) "\MouseImages"
        if !DirExist(imgDir)
            DirCreate(imgDir)
        filePath := imgDir "\" safeName ".png"
        w := Abs(Integer(m[3]) - Integer(m[1]))
        h := Abs(Integer(m[4]) - Integer(m[2]))
        minX := Min(Integer(m[1]), Integer(m[3]))
        minY := Min(Integer(m[2]), Integer(m[4]))
        if ConditionalMacroScreen.Capture(minX, minY, w, h, filePath, UdpApiServerSettings.GetInt("ScreenshotCursor", 1) != 0) {
            UdpApi._Send(sock, addr, "OK|" requestId "|" filePath)
        } else {
            UdpApi._Send(sock, addr, "ERR|" requestId "|capture_failed|Area capture failed")
        }
    }

    static _HandleStop(client, args, requestId, sock, addr) {
        ; Остановка чужого макроса — это управление исполнением, поэтому нужно то же право, что и для запуска.
        if !UdpApiClients.HasPermission(client, "exec_raw_macro") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|no_permission|exec_raw_macro required")
            return
        }
        UdpApi.StopCurrentMacro()
        ; Свои зажатые клавиши/кнопки отпускаем сразу, не дожидаясь конца макроса.
        sess := UdpApi._FindSessionByName(client.name)
        if (sess != "")
            UdpApiHold.ReleaseSession(sess, "stop")
        UdpApi._Send(sock, addr, "OK|" requestId "|stopped")
    }

    static _HandleQueueStatus(client, requestId, sock, addr) {
        qs := UdpApi.GetQueueStatus()
        json := Map("queue_size", qs["queue_size"], "current", qs["current"])
        UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(json))
    }

    ; ========================================================================
    ;  GET
    ; ========================================================================
    static _HandleGet(client, args, requestId, sock, addr) {
        getParts := StrSplit(args, "|")
        what := (getParts.Length > 0) ? StrLower(getParts[1]) : ""
        sub := (getParts.Length > 1) ? getParts[2] : ""
        sub2 := (getParts.Length > 2) ? getParts[3] : ""
        if (what == "context") {
            if !UdpApiCommands._Require(client, "get_context", requestId, sock, addr)
                return
            UdpApiCommands._GetContext(client, requestId, sock, addr)
        } else if (what == "cursor_pos") {
            if !UdpApiCommands._Require(client, "get_cursor_pos", requestId, sock, addr)
                return
            UdpApiCommands._GetCursorPosAll(requestId, sock, addr)
        } else if (what == "permissions") {
            perms := StrJoin(client.permissions, ", ")
            UdpApi._Send(sock, addr, "OK|" requestId "|" perms)
        } else if (what == "folders") {
            if !UdpApiCommands._Require(client, "read_folders", requestId, sock, addr)
                return
            UdpApiCommands._GetFolders(client, sub, requestId, sock, addr)
        } else if (what == "mmf") {
            if !UdpApiCommands._Require(client, "read_folders", requestId, sock, addr)
                return
            UdpApiCommands._GetMmf(client, sub, requestId, sock, addr)
        } else if (what == "mmf_list") {
            if !UdpApiCommands._Require(client, "read_folders", requestId, sock, addr)
                return
            UdpApiCommands._GetMmfList(client, requestId, sock, addr)
        } else if (what == "logs") {
            UdpApiCommands._GetLogs(client, sub, sub2, requestId, sock, addr)
        } else if (what == "stats") {
            UdpApiCommands._GetStats(client, requestId, sock, addr)
        } else if (what == "held") {
            UdpApiHold.HandleGet(client, requestId, sock, addr)
        } else if (what == "api_version") {
            UdpApi._Send(sock, addr, "OK|" requestId '|{"api_version":"2.1","server":"MouseMacros UDP API"}')
        } else if (what == "capabilities") {
            caps := Map(
                "master_key", true,
                "semantic_keys", true,
                "cursor_screenshot", true,
                "screenshot_context_restrictions", true,
                "winapi", true,
                "context_subscriptions", true,
                "hold_keys", true,
                "macro_trace", true
            )
            ; Список winapi-операций, доступных именно этому клиенту (с описанием аргументов)
            if IsSet(UdpApiWinApi)
                caps["winapi_ops"] := UdpApiWinApi.OpsFor(client)
            UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(caps))
        } else if (what == "lock_state") {
            state := Map(
                "state", UdpApi.State,
                "has_clients_file", FileExist(UdpApiCrypto.FilePath) ? true : false,
                "format", UdpApiCrypto.GetFileState(),
                "clients_loaded", UdpApi.IsUnlocked()
            )
            UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(state))
        } else if (what == "server_info") {
            uptime := Round(A_TickCount / 1000)
            json := Map(
                "uptime_sec", uptime,
                "clients", UdpApiClients.Clients.Length,
                "sessions", UdpApi.Sessions.Count,
                "queue_size", UdpApi.Queue.Length,
                "state", UdpApi.State
            )
            UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(json))
        } else if (what == "animations") {
            if !UdpApiCommands._Require(client, "read_folders", requestId, sock, addr)
                return
            UdpApiCommands._GetAnimations(requestId, sock, addr)
        } else if (what == "client_bindings") {
            if !UdpApiCommands._Require(client, "read_client_bindings", requestId, sock, addr)
                return
            UdpApiCommands._GetClientBindings(client, sub, requestId, sock, addr)
        } else if (what == "main_bindings") {
            if !UdpApiCommands._Require(client, "read_main_bindings", requestId, sock, addr)
                return
            UdpApiCommands._GetMainBindings(sub, requestId, sock, addr)
        } else if (what == "clients") {
            if !UdpApiCommands._Require(client, "list_clients", requestId, sock, addr)
                return
            UdpApiCommands._GetClientsList(requestId, sock, addr)
        } else if (what == "processes") {
            UdpApiWinApi.SendProcessList(client, sub, requestId, sock, addr)
        } else if (what == "services") {
            UdpApiWinApi.SendServiceList(client, sub, requestId, sock, addr)
        } else if (what == "system_info") {
            UdpApiWinApi.SendSystemInfo(client, requestId, sock, addr)
        } else {
            UdpApi._Send(sock, addr, "ERR|" requestId "|unknown_get|Unknown GET target: " what)
        }
    }

    static _GetContext(client, requestId, sock, addr) {
        activeExe := ""
        try activeExe := WinGetProcessName("A")
        exeKey := StrLower(activeExe)
        subEntry := ContextResolver.FindMatchingSubProfileEntry(exeKey)
        subName := IsObject(subEntry) ? subEntry.match : ""
        rawContext := ""
        if Config.ContextRules.Has(exeKey) {
            rule := Config.ContextRules[exeKey]
            rawContext := ContextResolver._GetContextString(exeKey, rule)
        }
        hwnd := WinExist("A")
        json := Map(
            "window", activeExe,
            "profile", exeKey,
            "sub_profile", subName,
            "raw_context", rawContext,
            "hwnd", hwnd
        )
        UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(json))
    }

    static _GetCursorPosAll(requestId, sock, addr) {
        CoordMode("Mouse", "Screen")
        MouseGetPos(&mx, &my)
        sw := SysGet(78)
        sh := SysGet(79)
        sx := SysGet(76)
        sy := SysGet(77)
        scrRight := sx + sw
        scrBottom := sy + sh
        screenJson := Map(
            "x", mx,
            "y", my,
            "x_neg", mx - scrRight,
            "y_neg", my - scrBottom,
            "x_pct", Round((mx - sx) / sw * 100, 2),
            "y_pct", Round((my - sy) / sh * 100, 2)
        )
        windowJson := Map("x", 0, "y", 0, "x_neg", 0, "y_neg", 0, "x_pct", 0, "y_pct", 0)
        clientJson := Map("x", 0, "y", 0, "x_neg", 0, "y_neg", 0, "x_pct", 0, "y_pct", 0)
        hasWin := false
        try hasWin := WinExist("A") != 0
        if hasWin {
            try {
                CoordMode("Mouse", "Window")
                MouseGetPos(&wx, &wy)
                WinGetPos(, , &ww, &wh, "A")
                windowJson := Map(
                    "x", wx,
                    "y", wy,
                    "x_neg", wx - ww,
                    "y_neg", wy - wh,
                    "x_pct", Round(wx / ww * 100, 2),
                    "y_pct", Round(wy / wh * 100, 2)
                )
                CoordMode("Mouse", "Client")
                MouseGetPos(&cx, &cy)
                WinGetClientPos(, , &cw, &ch, "A")
                clientJson := Map(
                    "x", cx,
                    "y", cy,
                    "x_neg", cx - cw,
                    "y_neg", cy - ch,
                    "x_pct", Round(cx / cw * 100, 2),
                    "y_pct", Round(cy / ch * 100, 2)
                )
            } catch {
            }
        }
        CoordMode("Mouse", "Screen")
        activeExe := ""
        try activeExe := WinGetProcessName("A")
        json := Map(
            "screen", screenJson,
            "window", windowJson,
            "client", clientJson,
            "active_window", activeExe
        )
        UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(json))
    }

    static _GetFolders(client, subFolder, requestId, sock, addr) {
        dir := UdpApiClients.GetClientDir(client)
        files := []
        macrosDir := dir "\Macros"
        imagesDir := dir "\MouseImages"
        if (StrLower(subFolder) == "macros") {
            if DirExist(macrosDir) {
                Loop Files, macrosDir "\*", "R" {
                    relPath := SubStr(A_LoopFileFullPath, StrLen(macrosDir) + 2)
                    files.Push("Macros\" relPath)
                }
            }
        } else if (StrLower(subFolder) == "mouseimages") {
            if DirExist(imagesDir) {
                Loop Files, imagesDir "\*", "R" {
                    relPath := SubStr(A_LoopFileFullPath, StrLen(imagesDir) + 2)
                    files.Push("MouseImages\" relPath)
                }
            }
        } else {
            if DirExist(macrosDir) {
                Loop Files, macrosDir "\*", "R" {
                    relPath := SubStr(A_LoopFileFullPath, StrLen(macrosDir) + 2)
                    files.Push("Macros\" relPath)
                }
            }
            if DirExist(imagesDir) {
                Loop Files, imagesDir "\*", "R" {
                    relPath := SubStr(A_LoopFileFullPath, StrLen(imagesDir) + 2)
                    files.Push("MouseImages\" relPath)
                }
            }
        }
        UdpApi._Send(sock, addr, "OK|" requestId "|" StrJoin(files, "`n"))
    }

    static _GetMmf(client, fileName, requestId, sock, addr) {
        safeName := UdpApiPath.SafeFileName(fileName)
        if (safeName == "") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_name|Invalid file name")
            return
        }
        mmfDir := UdpApiClients.GetClientDir(client) "\Macros"
        filePath := mmfDir "\" safeName
        if !RegExMatch(safeName, "i)\.mmf$")
            filePath .= ".mmf"
        if !FileExist(filePath) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|file_not_found|MMF not found: " safeName)
            return
        }
        try {
            content := FileRead(filePath, "UTF-8")
            UdpApi._Send(sock, addr, "OK|" requestId "|" content)
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|read_error|" e.Message)
        }
    }

    static _GetMmfList(client, requestId, sock, addr) {
        mmfDir := UdpApiClients.GetClientDir(client) "\Macros"
        result := []
        if DirExist(mmfDir) {
            Loop Files, mmfDir "\*.mmf", "R" {
                relPath := SubStr(A_LoopFileFullPath, StrLen(mmfDir) + 2)
                size := FileGetSize(A_LoopFileFullPath)
                modTime := FileGetTime(A_LoopFileFullPath, "M")
                result.Push(Map(
                    "file", relPath,
                    "size", size,
                    "modified", FormatTime(modTime, "yyyy-MM-dd HH:mm:ss")
                ))
            }
        }
        UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(result))
    }

    static _GetLogs(client, logType, param, requestId, sock, addr) {
        if (logType == "") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|bad_args|GET|logs needs type")
            return
        }
        if (logType == "requests") {
            if !UdpApiCommands._Require(client, "read_logs", requestId, sock, addr)
                return
            logFile := UdpApiClients.GetClientLogDir(client) "\requests.log"
            UdpApiCommands._SendLogFile(logFile, param, requestId, sock, addr)
            return
        }
        if (logType == "errors") {
            if !UdpApiCommands._Require(client, "read_logs", requestId, sock, addr)
                return
            logFile := UdpApiClients.GetClientLogDir(client) "\errors.log"
            UdpApiCommands._SendLogFile(logFile, param, requestId, sock, addr)
            return
        }
        if (logType == "security" || logType == "unauthorized") {
            if !UdpApiCommands._Require(client, "read_security_logs", requestId, sock, addr)
                return
            logFile := UdpApiLogs.SecurityPath()
            UdpApiCommands._SendLogFile(logFile, param, requestId, sock, addr)
            return
        }
        UdpApi._Send(sock, addr, "ERR|" requestId "|unknown_log_type|Use: requests, errors, security")
    }

    static _SendLogFile(logFile, param, requestId, sock, addr) {
        if !FileExist(logFile) {
            UdpApi._Send(sock, addr, "OK|" requestId "|")
            return
        }
        try {
            content := FileRead(logFile, "UTF-8")
            lines := StrSplit(content, "`n", "`r")
            if (StrLower(param) == "all" || param == "") {
                if (lines.Length > 200)
                    UdpApi._Send(sock, addr, "OK|" requestId "|truncated=true`n" StrJoin(lines, "`n"))
                else
                    UdpApi._Send(sock, addr, "OK|" requestId "|" StrJoin(lines, "`n"))
            } else if RegExMatch(param, "i)^last_(\d+)$", &m) {
                count := Integer(m[1])
                startIdx := Max(1, lines.Length - count + 1)
                result := []
                Loop lines.Length - startIdx + 1
                    result.Push(lines[startIdx + A_Index - 1])
                UdpApi._Send(sock, addr, "OK|" requestId "|" StrJoin(result, "`n"))
            } else {
                filtered := []
                for line in lines {
                    if InStr(line, param)
                        filtered.Push(line)
                }
                if (filtered.Length > 200)
                    UdpApi._Send(sock, addr, "OK|" requestId "|truncated=true`n" StrJoin(filtered, "`n"))
                else
                    UdpApi._Send(sock, addr, "OK|" requestId "|" StrJoin(filtered, "`n"))
            }
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|read_error|" e.Message)
        }
    }

    static _GetStats(client, requestId, sock, addr) {
        sess := UdpApi._FindSessionByName(client.name)
        if (sess == "") {
            UdpApi._Send(sock, addr, "ERR|" requestId "|no_session|Session not found")
            return
        }
        elapsed := Round((A_TickCount - sess.created) / 1000)
        avgLatency := (sess.macros_executed > 0) ? Round(sess.total_latency_ms / sess.macros_executed, 1) : 0
        json := Map(
            "macros_executed", sess.macros_executed,
            "errors_count", sess.errors_count,
            "avg_latency_ms", avgLatency,
            "session_duration_sec", elapsed
        )
        UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(json))
    }

    static _GetClientsList(requestId, sock, addr) {
        result := []
        for c in UdpApiClients.Clients {
            result.Push(Map("name", c.name, "port", c.port))
        }
        UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(result))
    }

    static _GetAnimations(requestId, sock, addr) {
        animFolder := PathUtil.Resolve(Config.Settings["AnimFolder"])
        files := []
        if DirExist(animFolder) {
            Loop Files, animFolder "\*.anim", "R"
                files.Push(A_LoopFileName)
        }
        UdpApi._Send(sock, addr, "OK|" requestId "|" StrJoin(files, "`n"))
    }

    static _GetMainBindings(sub, requestId, sock, addr) {
        result := ""
        if (sub == "all") {
            reserved := Map("input", true, "settings", true, "programpaths", true, "contextrules", true)
            for sectionName in IniFile.GetSectionNames() {
                if reserved.Has(StrLower(sectionName))
                    continue
                lines := IniFile.GetLines(sectionName)
                bindings := UdpApiCommands._ExtractBindingsFromLines(lines)
                if (bindings != "")
                    result .= "[" sectionName "]`n" bindings "`n"
            }
        } else if (sub == "active") {
            activeExe := ""
            try activeExe := WinGetProcessName("A")
            exeKey := StrLower(activeExe)
            subEntry := ContextResolver.FindMatchingSubProfileEntry(exeKey)
            if IsObject(subEntry) {
                subLines := IniFile.GetLines(subEntry.sectionKey)
                subBindings := UdpApiCommands._ExtractBindingsFromLines(subLines)
                if (subBindings != "")
                    result .= "[" subEntry.sectionKey "]`n" subBindings "`n"
            }
            mainLines := IniFile.GetLines(exeKey)
            mainBindings := UdpApiCommands._ExtractBindingsFromLines(mainLines)
            if (mainBindings != "")
                result .= "[" exeKey "]`n" mainBindings "`n"
            defLines := IniFile.GetLines("default")
            defBindings := UdpApiCommands._ExtractBindingsFromLines(defLines)
            if (defBindings != "")
                result .= "[default]`n" defBindings "`n"
        } else {
            lines := IniFile.GetLines(sub)
            bindings := UdpApiCommands._ExtractBindingsFromLines(lines)
            if (bindings != "")
                result := "[" sub "]`n" bindings
        }
        UdpApi._Send(sock, addr, "OK|" requestId "|" result)
    }

    static _GetClientBindings(client, sub, requestId, sock, addr) {
        settingsPath := UdpApiClients.GetClientSettingsPath(client)
        if !FileExist(settingsPath) {
            UdpApi._Send(sock, addr, "ERR|" requestId "|no_settings|Client settings not found")
            return
        }
        result := ""
        try {
            content := FileRead(settingsPath, "UTF-8")
            allLines := StrSplit(content, "`n", "`r")
            if (sub == "all") {
                sections := UdpApiCommands._ParseSectionsFromLines(allLines)
                for secName, secLines in sections {
                    bindings := UdpApiCommands._ExtractBindingsFromLines(secLines)
                    if (bindings != "")
                        result .= "[" secName "]`n" bindings "`n"
                }
            } else if (sub == "active") {
                activeExe := ""
                try activeExe := WinGetProcessName("A")
                exeKey := StrLower(activeExe)
                subEntry := ContextResolver.FindMatchingSubProfileEntry(exeKey)
                searchOrder := []
                if IsObject(subEntry)
                    searchOrder.Push(StrLower(exeKey " : " subEntry.match))
                searchOrder.Push(exeKey)
                searchOrder.Push("default")
                sections := UdpApiCommands._ParseSectionsFromLines(allLines)
                for secKey in searchOrder {
                    if sections.Has(secKey) {
                        bindings := UdpApiCommands._ExtractBindingsFromLines(sections[secKey])
                        if (bindings != "")
                            result .= "[" secKey "]`n" bindings "`n"
                    }
                }
            } else {
                sections := UdpApiCommands._ParseSectionsFromLines(allLines)
                targetLow := StrLower(sub)
                if sections.Has(targetLow) {
                    bindings := UdpApiCommands._ExtractBindingsFromLines(sections[targetLow])
                    if (bindings != "")
                        result := "[" sub "]`n" bindings
                }
            }
        } catch as e {
            UdpApi._Send(sock, addr, "ERR|" requestId "|read_error|" e.Message)
            return
        }
        UdpApi._Send(sock, addr, "OK|" requestId "|" result)
    }

    static _ExtractBindingsFromLines(lines) {
        result := ""
        currentLogicalLine := ""
        for rawLine in lines {
            ; Привязки из зашифрованного модуля секретов наружу не отдаём.
            if IsSet(Secrets) && Secrets.IsSecretLine(rawLine)
                continue
            trimmed := Trim(rawLine)
            if (trimmed == "")
                continue
            if (SubStr(trimmed, 1, 1) == ";")
                continue
            if (SubStr(trimmed, 1, 1) == "[")
                continue
            hasSlash := (SubStr(trimmed, -1) == "\")
            piece := hasSlash ? Trim(SubStr(trimmed, 1, StrLen(trimmed) - 1)) : trimmed
            if (currentLogicalLine == "") {
                currentLogicalLine := piece
            } else {
                if (SubStr(currentLogicalLine, -1) != "," && SubStr(piece, 1, 1) != ",")
                    currentLogicalLine .= ","
                currentLogicalLine .= piece
            }
            if !hasSlash {
                if UdpApiCommands._IsBindingLine(currentLogicalLine)
                    result .= currentLogicalLine "`n"
                currentLogicalLine := ""
            }
        }
        if (currentLogicalLine != "" && UdpApiCommands._IsBindingLine(currentLogicalLine))
            result .= currentLogicalLine "`n"
        return result
    }

    static _IsBindingLine(line) {
        eqPos := InStr(line, "=")
        if (eqPos == 0)
            return false
        key := Trim(SubStr(line, 1, eqPos - 1))
        if (key == "")
            return false
        return !UdpApiCommands._IsServiceKey(key)
    }

    static _IsServiceKey(key) {
        serviceKeys := Map(
            "nodefaultprofiles", true,
            "nogesturedefaultprofiles", true,
            "textctrl_v", true,
            "keyupguard", true
        )
        return serviceKeys.Has(StrLower(key))
    }

    static _ParseSectionsFromLines(allLines) {
        sections := Map()
        currentSection := ""
        currentLines := []
        for rawLine in allLines {
            trimmed := Trim(rawLine)
            if (SubStr(trimmed, 1, 1) == "[" && SubStr(trimmed, -1) == "]") {
                if (currentSection != "")
                    sections[currentSection] := currentLines
                currentSection := StrLower(SubStr(trimmed, 2, StrLen(trimmed) - 2))
                currentLines := []
                continue
            }
            if (currentSection != "")
                currentLines.Push(rawLine)
        }
        if (currentSection != "")
            sections[currentSection] := currentLines
        return sections
    }

    static _ExtractAllTexts(line) {
        result := line
        Loop {
            p1 := InStr(result, '"')
            if (p1 == 0)
                break
            p2 := InStr(result, '"', , p1 + 1)
            if (p2 == 0)
                break
            textContent := SubStr(result, p1 + 1, p2 - p1 - 1)
            MacroTexts.Counter++
            marker := "__TXT_" MacroTexts.Counter "__"
            MacroTexts.Texts[MacroTexts.Counter] := textContent
            result := SubStr(result, 1, p1 - 1) marker SubStr(result, p2 + 1)
        }
        return result
    }

    static ExecuteMacroItem(item) {
        client := item.client
        macroText := item.macro
        requestId := item.requestId
        st := item.st
        waited := A_TickCount - item.enqueued
        if !UdpApiPermissions.CheckEffectiveContext(client) {
            UdpApi._Send(item.sock, item.addr, "ERR|" requestId "|context_not_allowed|Context changed during queue wait")
            UdpApiLogs.LogPolicy(client.name, "context_not_allowed", "queue_recheck")
            return
        }
        if !UdpApiClients.HasPermission(client, "exec_raw_macro") {
            UdpApi._Send(item.sock, item.addr, "ERR|" requestId "|policy_denied|Permission changed during queue wait")
            UdpApiLogs.LogPolicy(client.name, "policy_denied", "queue_recheck")
            return
        }
        frInfo := UdpApiCommands._DetectFileRun(macroText)
        frNote := ""
        if (frInfo.isFileRun && !frInfo.mixed) {
            st.fileRunPolicy := "trusted_only"
        }
        if !UdpApiPermissions.CheckUserConflict(client) {
            UdpApi._Send(item.sock, item.addr, "ERR|" requestId "|user_active|User became active during queue wait")
            return
        }
        timeoutMs := UdpApi.Settings["MacroTimeoutMs"]
        ; Зажатое живёт между макросами (UdpApiHold): макрос выполняется без
        ; отпускания в конце, а UdpApiHold.Finish решает, что держать дальше.
        UdpApiHold.Prepare(client, st)
        if IsSet(UdpApiTrace)
            UdpApiTrace.Begin(client, st)
        macroState := {done: false, error: ""}
        macroFn := () => UdpApiHold.RunMacro(macroText, st, macroState)
        SetTimer(macroFn, -1)
        startExec := A_TickCount
        finished := false
        try {
            while (!macroState.done) {
                Sleep(50)
                if (A_TickCount - startExec > timeoutMs) {
                    st.forceStop := true
                    Sleep(300)
                    UdpApiHold.Finish(client, st, true)
                    finished := true
                    UdpApiCommands._PublishTrace(item, st)
                    UdpApi._Send(item.sock, item.addr, "ERR|" requestId "|macro_timeout|Macro exceeded timeout")
                    UdpApiLogs.LogError(client.name, "MACRO_TIMEOUT", requestId)
                    UdpApiCommands._UpdateStats(client, item, false)
                    return
                }
            }
            if (macroState.error != "") {
                UdpApiHold.Finish(client, st, true)
                finished := true
                UdpApiCommands._PublishTrace(item, st)
                UdpApi._Send(item.sock, item.addr, "ERR|" requestId "|exec_error|" macroState.error)
                UdpApiLogs.LogError(client.name, "EXEC_ERROR: " macroState.error, requestId)
                UdpApiCommands._UpdateStats(client, item, false)
                return
            }
            ; Состояние зажатого обновляем ДО ответа, чтобы хвост @held в нём был верным.
            UdpApiHold.Finish(client, st, st.forceStop ? true : false)
            finished := true
            elapsed := A_TickCount - startExec
            response := "OK|" requestId "|done|elapsed=" elapsed "ms|waited=" waited "ms"
            if (frNote != "")
                response .= "|note:" frNote
            UdpApiCommands._PublishTrace(item, st)
            UdpApi._Send(item.sock, item.addr, response)
            UdpApiCommands._UpdateStats(client, item, true)
        } catch as e {
            if !finished {
                UdpApiHold.Finish(client, st, true)
                finished := true
            }
            UdpApiCommands._PublishTrace(item, st)
            UdpApi._Send(item.sock, item.addr, "ERR|" requestId "|exec_error|" e.Message)
            UdpApiLogs.LogError(client.name, "EXEC_ERROR: " e.Message, requestId)
            UdpApiCommands._UpdateStats(client, item, false)
        } finally {
            if !finished
                UdpApiHold.Finish(client, st, true)
            if IsSet(UdpApiTrace)
                UdpApiTrace.End(st)
        }
    }

    ; Отчёт по шагам: уйдёт хвостом "@trace=" в ближайшем ответе этому клиенту.
    static _PublishTrace(item, st) {
        if !IsSet(UdpApiTrace)
            return
        try UdpApiTrace.Publish(item.addr, UdpApiTrace.End(st))
    }

    static _UpdateStats(client, item, success) {
        sess := UdpApi._FindSessionByName(client.name)
        if (sess == "")
            return
        if success {
            sess.macros_executed++
            sess.total_latency_ms += (A_TickCount - item.enqueued)
        } else {
            sess.errors_count++
        }
    }

    static _FindKeyInClientSettings(settingsPath, keyName) {
        try {
            content := FileRead(settingsPath, "UTF-8")
            lines := StrSplit(content, "`n", "`r")
            activeExe := ""
            try activeExe := WinGetProcessName("A")
            exeKey := StrLower(activeExe)
            subEntry := ContextResolver.FindMatchingSubProfileEntry(exeKey)
            subKey := IsObject(subEntry) ? StrLower(exeKey " : " subEntry.match) : ""
            searchOrder := []
            if (subKey != "")
                searchOrder.Push(subKey)
            searchOrder.Push(exeKey)
            searchOrder.Push("default")
            keyLow := StrLower(keyName)
            for section in searchOrder {
                result := UdpApiCommands._FindKeyInSection(lines, section, keyLow)
                if (result != "")
                    return result
            }
        } catch {
        }
        return ""
    }

    static _FindKeyInSection(lines, sectionName, keyLow) {
        inSection := false
        targetLow := "[" StrLower(sectionName) "]"
        i := 1
        while (i <= lines.Length) {
            line := lines[i]
            trimmed := Trim(line)
            if (SubStr(trimmed, 1, 1) == "[") {
                if (StrLower(trimmed) == targetLow) {
                    inSection := true
                    i++
                    continue
                } else if inSection {
                    break
                }
                i++
                continue
            }
            if !inSection {
                i++
                continue
            }
            if (trimmed == "" || SubStr(trimmed, 1, 1) == ";") {
                i++
                continue
            }
            eqPos := InStr(trimmed, "=")
            if !eqPos {
                i++
                continue
            }
            k := Trim(SubStr(trimmed, 1, eqPos - 1))
            matched := false
            if RegExMatch(k, "i)^Key\s*\((.+)\)\s*$", &m) {
                if (StrLower(m[1]) == keyLow)
                    matched := true
            }
            if (!matched && StrLower(k) == keyLow)
                matched := true
            if !matched {
                i++
                continue
            }
            rawValue := Trim(SubStr(trimmed, eqPos + 1))
            semiPos := UdpApiCommands._FindUnquotedSemicolon(rawValue)
            if (semiPos > 0)
                rawValue := Trim(SubStr(rawValue, 1, semiPos - 1))
            currentLogicalLine := ""
            hasSlash := (SubStr(rawValue, -1) == "\")
            piece := hasSlash ? Trim(SubStr(rawValue, 1, StrLen(rawValue) - 1)) : rawValue
            currentLogicalLine := piece
            while (hasSlash) {
                i++
                if (i > lines.Length)
                    break
                nextLine := Trim(lines[i])
                if (nextLine == "" || SubStr(nextLine, 1, 1) == ";")
                    break
                semiPos := UdpApiCommands._FindUnquotedSemicolon(nextLine)
                if (semiPos > 0)
                    nextLine := Trim(SubStr(nextLine, 1, semiPos - 1))
                if (nextLine == "")
                    break
                hasSlash := (SubStr(nextLine, -1) == "\")
                nextPiece := hasSlash ? Trim(SubStr(nextLine, 1, StrLen(nextLine) - 1)) : nextLine
                if (SubStr(currentLogicalLine, -1) != "," && SubStr(nextPiece, 1, 1) != ",")
                    currentLogicalLine .= ","
                currentLogicalLine .= nextPiece
            }
            return currentLogicalLine
        }
        return ""
    }

    static _FindUnquotedSemicolon(text) {
        inQ := false
        Loop Parse, text {
            if (A_LoopField == '"')
                inQ := !inQ
            else if (A_LoopField == ";" && !inQ)
                return A_Index
        }
        return 0
    }

    static _WriteToClientSettings(settingsPath, section, key, value) {
        content := ""
        if FileExist(settingsPath) {
            try content := FileRead(settingsPath, "UTF-8")
        }
        lineEnd := InStr(content, "`r`n") ? "`r`n" : "`n"
        sectionHeader := "[" section "]"
        formattedValue := UdpApiCommands._FormatMacroForIni(value)
        newLine := key " = " formattedValue
        keyLow := StrLower(Trim(key))

        ; ==== СЕКЦИЯ НЕ НАЙДЕНА — создаём ====
        if !InStr(content, sectionHeader) {
            if (content != "" && !RegExMatch(content, "(`r`n|`n)$"))
                content .= lineEnd
            content .= sectionHeader lineEnd newLine lineEnd
            UdpApiCommands._WriteFile(settingsPath, content)
            return
        }

        ; ==== СЕКЦИЯ НАЙДЕНА — ищем ключ и заменяем/добавляем ====
        lines := StrSplit(content, "`n", "`r")
        newLines := []
        inSection := false
        keyReplaced := false
        keyAdded := false

        i := 1
        while (i <= lines.Length) {
            line := lines[i]
            trimmed := Trim(line)

            ; Начало/конец секции
            if (SubStr(trimmed, 1, 1) == "[") {
                if (StrLower(trimmed) == StrLower(sectionHeader)) {
                    inSection := true
                    newLines.Push(line)
                    i++
                    continue
                } else if inSection {
                    ; Секция закончилась. Если ключ не найден и не добавлен — добавляем
                    if (!keyReplaced && !keyAdded) {
                        newLines.Push(newLine)
                        keyAdded := true
                    }
                    inSection := false
                    newLines.Push(line)
                    i++
                    continue
                }
                newLines.Push(line)
                i++
                continue
            }

            if !inSection {
                newLines.Push(line)
                i++
                continue
            }

            ; Внутри целевой секции
            if (trimmed == "" || SubStr(trimmed, 1, 1) == ";") {
                newLines.Push(line)
                i++
                continue
            }

            ; Проверяем: это наш ключ?
            eqPos := InStr(trimmed, "=")
            if (eqPos > 0) {
                k := Trim(SubStr(trimmed, 1, eqPos - 1))
                if (StrLower(k) == keyLow) {
                    ; Ключ найден — ЗАМЕНЯЕМ значение
                    newLines.Push(newLine)
                    keyReplaced := true
                    ; Пропускаем многострочное продолжение через \
                    i++
                    while (i <= lines.Length) {
                        nextTrimmed := Trim(lines[i])
                        if (SubStr(nextTrimmed, -1) == "\") {
                            i++
                            continue
                        }
                        break
                    }
                    continue
                }
            }

            ; Проверяем: это многострочное продолжение предыдущей строки?
            ; (строка начинается с пробела/таба и предыдущая заканчивалась на \)
            if (newLines.Length > 0) {
                prevLine := newLines[newLines.Length]
                prevTrimmed := Trim(prevLine)
                if (SubStr(prevTrimmed, -1) == "\") {
                    ; Это продолжение — проверяем не наш ли это ключ
                    ; Если ключ уже заменён — пропускаем продолжение
                    if keyReplaced {
                        i++
                        continue
                    }
                }
            }

            newLines.Push(line)
            i++
        }

        ; Если секция была последней и ключ не добавлен
        if (inSection && !keyReplaced && !keyAdded) {
            newLines.Push(newLine)
            keyAdded := true
        }

        content := StrJoin(newLines, lineEnd)
        UdpApiCommands._WriteFile(settingsPath, content)
    }

    ; ==== ВСПОМОГАТЕЛЬНЫЙ: запись файла ====
    static _WriteFile(path, content) {
        parentDir := SubStr(path, 1, InStr(path, "\", , -1) - 1)
        if !DirExist(parentDir) {
            try DirCreate(parentDir)
        }
        if FileExist(path)
            FileDelete(path)
        FileAppend(content, path, "UTF-8")
    }

    static _FormatMacroForIni(value) {
        value := Trim(value)
        if (value == "")
            return value
        if (!InStr(value, ",") && !InStr(value, '"'))
            return value
        parts := MacroEngine.SplitString(value)
        if (parts.Length <= 5 && !InStr(value, '"'))
            return value
        output := ""
        currentLine := ""
        stepCount := 0
        textStepCount := 0
        for i, part in parts {
            isTextStep := (InStr(part, '"') > 0)
            needBreak := false
            if (isTextStep) {
                textStepCount++
                if (textStepCount > 1)
                    needBreak := true
            } else {
                stepCount++
                if (stepCount >= 5 && !isTextStep) {
                    needBreak := true
                    stepCount := 0
                }
            }
            if (currentLine == "") {
                currentLine := part
            } else {
                currentLine .= ", " part
            }
            if (needBreak && i < parts.Length) {
                if (output != "")
                    output .= "`n"
                output .= currentLine " \"
                output .= "`n    "
                currentLine := ""
                stepCount := 0
            }
        }
        if (currentLine != "") {
            if (output != "")
                output .= "`n"
            output .= currentLine
        }
        return output
    }

    ; Удаляет самые старые .png сверх лимита cache_screens. Только что созданный
    ; файл (keepPath) не трогается. Любые ошибки внутри гасятся.
    static _CleanCache(client, cacheDir, keepPath := "") {
        maxFiles := client.cache_screens
        if (maxFiles <= 0)
            return
        files := []
        Loop Files, cacheDir "\*.png" {
            t := ""
            try t := FileGetTime(A_LoopFileFullPath, "M")
            if (t == "")
                t := "00000000000000"
            files.Push({path: A_LoopFileFullPath, time: t})
        }
        if (files.Length <= maxFiles)
            return
        ; Сортировка вставками: старые первыми (по времени, затем по имени).
        ; Встроенный Sort() в AHK v2 работает со строками, не с массивами.
        Loop files.Length - 1 {
            cur := files[A_Index + 1]
            j := A_Index
            while (j >= 1 && (files[j].time > cur.time
                || (files[j].time == cur.time && StrCompare(files[j].path, cur.path) > 0))) {
                files[j + 1] := files[j]
                j--
            }
            files[j + 1] := cur
        }
        toDelete := files.Length - maxFiles
        for f in files {
            if (toDelete <= 0)
                break
            if (keepPath != "" && f.path = keepPath)
                continue
            try {
                FileDelete(f.path)
                toDelete--
            }
        }
    }
}
