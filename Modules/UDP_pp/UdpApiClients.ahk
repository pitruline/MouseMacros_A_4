; ============================================================================
;  UdpApiClients.ahk — клиенты, права, порты, каталоги, лимиты скриншотов
; ============================================================================
class UdpApiClients {
    static Clients := []
    static FilePath := A_ScriptDir "\Clients\clients.bin"
    static Loaded := false

    static LoadWithPassword(password) {
        json := UdpApiCrypto.TryUnlockFile(password)
        if (json == "")
            return false
        return UdpApiClients._LoadFromJson(json)
    }

    static LoadWithCachedKey() {
        json := UdpApiCrypto.DecryptWithCachedKey()
        if (json == "")
            return false
        return UdpApiClients._LoadFromJson(json)
    }

    static _LoadFromJson(jsonText) {
        UdpApiClients.Clients := []
        parsed := UdpApiJson.Parse(jsonText)
        if !IsObject(parsed) || (Type(parsed) != "Array")
            return false
        for c in parsed {
            client := UdpApiClients._ParseClient(c)
            if (client != "")
                UdpApiClients.Clients.Push(client)
        }
        UdpApiClients.Loaded := true
        return true
    }

    static CreateNewEmpty(password) {
        UdpApiClients.Clients := []
        if !UdpApiCrypto.CreateNewKeyMaterial(password)
            return false
        UdpApiClients.Loaded := true
        return UdpApiClients.SaveClients()
    }

    static SaveClients() {
        if !UdpApiCrypto.HasCached
            return false
        try {
            arr := []
            for client in UdpApiClients.Clients
                arr.Push(UdpApiClients._ClientToMap(client))
            jsonText := UdpApiJson.Encode(arr)
            buf := UdpApiCrypto.SaveEncrypted(jsonText)
            if (buf.Size == 0)
                return false
            UdpApiCrypto.WriteBufferAtomic(UdpApiClients.FilePath, buf)
            return true
        } catch as e {
            if IsSet(Logger)
                Logger.Error("UdpApiClients", "Save error: " e.Message)
            return false
        }
    }

    static _ParseClient(obj) {
        if !IsObject(obj)
            return ""
        name := UdpApiClients._GetStr(obj, "name", "")
        token := UdpApiClients._GetStr(obj, "token", "")
        port := UdpApiClients._GetInt(obj, "port", 0)
        if (name == "" || token == "" || port == 0)
            return ""
        client := UdpApiClients._DefaultClient(name, token, port)

        client.priority := UdpApiClients._GetInt(obj, "priority", 0)
        client.priority_quota := UdpApiClients._GetInt(obj, "priority_quota", 0)
        client.dir := UdpApiClients._GetStr(obj, "dir", "Clients\" name)
        client.dir_cache_screen := UdpApiClients._GetStr(obj, "dir_cache_screen", "Clients\" name "\cache")
        client.session_timeout := UdpApiClients._GetInt(obj, "session_timeout", 3600)
        client.cache_screens := UdpApiClients._GetInt(obj, "cache_screens", 20)
        client.log_dir := UdpApiClients._GetStr(obj, "log_dir", "Clients\" name "\logs")
        client.allow_override_user := UdpApiClients._GetBool(obj, "allow_override_user", false)
        client.rate_limit := UdpApiClients._GetNum(obj, "rate_limit", 10)
        client.rate_burst := UdpApiClients._GetInt(obj, "rate_burst", 20)

        if obj.Has("permissions") && IsObject(obj["permissions"]) {
            client.permissions := []
            for p in obj["permissions"]
                client.permissions.Push(StrLower(String(p)))
        }
        if obj.Has("blocked_keys") && IsObject(obj["blocked_keys"]) {
            client.blocked_keys := []
            for k in obj["blocked_keys"]
                client.blocked_keys.Push(StrLower(String(k)))
        }

        client.context_mode := UdpApiClients._GetStr(obj, "context_mode", "open")
        if obj.Has("context_rules") && IsObject(obj["context_rules"]) {
            client.context_rules := []
            for rule in obj["context_rules"] {
                if IsObject(rule) {
                    client.context_rules.Push({
                        context: UdpApiClients._GetStr(rule, "context", ""),
                        enabled: UdpApiClients._GetBool(rule, "enabled", true)
                    })
                }
            }
        }

        ; Старое поле allowed_contexts -> whitelist-правила (одноразовая миграция).
        ; Остальные устаревшие поля (группы, расписание, гости, шифрование и т.п.)
        ; игнорируются и пропадают при следующем сохранении.
        if (client.context_mode == "open" && client.context_rules.Length == 0
            && obj.Has("allowed_contexts") && IsObject(obj["allowed_contexts"])) {
            for ctx in obj["allowed_contexts"] {
                ctx := StrLower(String(ctx))
                if (ctx == "")
                    continue
                client.context_mode := "whitelist"
                client.context_rules.Push({context: ctx, enabled: true})
            }
        }

        client.screenshot_cursor_max_width := UdpApiClients._GetInt(obj, "screenshot_cursor_max_width", 0)
        client.screenshot_cursor_max_height := UdpApiClients._GetInt(obj, "screenshot_cursor_max_height", 0)
        client.screenshot_cursor_width_unit := UdpApiClients._GetStr(obj, "screenshot_cursor_width_unit", "px")
        client.screenshot_cursor_height_unit := UdpApiClients._GetStr(obj, "screenshot_cursor_height_unit", "px")

        return client
    }

    static _DefaultClient(name, token, port) {
        return {
            name: name,
            token: token,
            port: port,
            priority: 50,
            priority_quota: 10,
            permissions: ["get_context", "get_cursor_pos"],
            blocked_keys: [],
            dir: "Clients\" name,
            dir_cache_screen: "Clients\" name "\cache",
            session_timeout: 3600,
            cache_screens: 20,
            log_dir: "Clients\" name "\logs",
            allow_override_user: false,
            rate_limit: 10,
            rate_burst: 20,
            context_mode: "open",
            context_rules: [],
            screenshot_cursor_max_width: 0,
            screenshot_cursor_max_height: 0,
            screenshot_cursor_width_unit: "px",
            screenshot_cursor_height_unit: "px"
        }
    }

    static _ClientToMap(client) {
        return Map(
            "name", client.name,
            "token", client.token,
            "port", client.port,
            "priority", client.priority,
            "priority_quota", client.priority_quota,
            "permissions", client.permissions,
            "blocked_keys", client.blocked_keys,
            "dir", client.dir,
            "dir_cache_screen", client.dir_cache_screen,
            "session_timeout", client.session_timeout,
            "cache_screens", client.cache_screens,
            "log_dir", client.log_dir,
            "allow_override_user", client.allow_override_user,
            "rate_limit", client.rate_limit,
            "rate_burst", client.rate_burst,
            "context_mode", client.context_mode,
            "context_rules", client.context_rules,
            "screenshot_cursor_max_width", client.screenshot_cursor_max_width,
            "screenshot_cursor_max_height", client.screenshot_cursor_max_height,
            "screenshot_cursor_width_unit", client.screenshot_cursor_width_unit,
            "screenshot_cursor_height_unit", client.screenshot_cursor_height_unit
        )
    }

    static Authenticate(name, token, port) {
        for client in UdpApiClients.Clients {
            if (client.name == name && client.token == token && client.port == port)
                return client
        }
        return ""
    }

    static FindByName(name) {
        for client in UdpApiClients.Clients {
            if (client.name == name)
                return client
        }
        return ""
    }

    static GetAllPorts() {
        ports := Map()
        for client in UdpApiClients.Clients
            ports[client.port] := true
        result := []
        for p, _ in ports
            result.Push(p)
        return result
    }

    static GetFreePort() {
        used := Map()
        for client in UdpApiClients.Clients
            used[client.port] := true
        p := 34600
        while used.Has(p)
            p++
        return p
    }

    static PortInUse(port, exceptIndex := -1) {
        for i, client in UdpApiClients.Clients {
            if (i == exceptIndex)
                continue
            if (client.port == port)
                return true
        }
        return false
    }

    static HasPermission(client, perm) {
        permLow := StrLower(perm)
        for p in client.permissions {
            if (p == permLow)
                return true
        }
        return false
    }

    static GetClientDir(client) {
        dir := PathUtil.Resolve(client.dir)
        return RTrim(dir, "\")
    }

    static GetClientCacheDir(client) {
        dir := PathUtil.Resolve(client.dir_cache_screen)
        return RTrim(dir, "\")
    }

    static GetClientLogDir(client) {
        dir := PathUtil.Resolve(client.log_dir)
        return RTrim(dir, "\")
    }

    static GetClientSettingsPath(client) {
        return UdpApiClients.GetClientDir(client) "\settings.ini"
    }

    static EnsureClientDirs(client) {
        dir := UdpApiClients.GetClientDir(client)
        cacheDir := UdpApiClients.GetClientCacheDir(client)
        logDir := UdpApiClients.GetClientLogDir(client)
        macrosDir := dir "\Macros"
        imagesDir := dir "\MouseImages"
        for d in [dir, cacheDir, logDir, macrosDir, imagesDir] {
            if !DirExist(d) {
                try DirCreate(d)
            }
        }
    }

    ; === нормализация имени контекста ===
    static NormalizeContextName(ctx) {
        ctx := Trim(ctx)
        ctx := StrLower(ctx)
        if (ctx == "")
            return ""
        if (ctx == "desktop" || ctx == "default")
            return ctx
        if (!InStr(ctx, ".exe"))
            ctx .= ".exe"
        return ctx
    }

    ; === получение лимитов скриншотов от курсора ===
    static GetScreenshotCursorLimits(client) {
        return {
            max_width: client.screenshot_cursor_max_width,
            max_height: client.screenshot_cursor_max_height,
            width_unit: client.screenshot_cursor_width_unit,
            height_unit: client.screenshot_cursor_height_unit
        }
    }

    ; === конвертация лимитов в пиксели ===
    static GetScreenshotCursorLimitsPx(client, monitorBounds) {
        limits := UdpApiClients.GetScreenshotCursorLimits(client)
        monW := 1
        monH := 1
        try monW := Max(1, Integer(monitorBounds.w))
        try monH := Max(1, Integer(monitorBounds.h))
        maxW := UdpApiClients._ConvertScreenshotLimitToPx(limits.max_width, limits.width_unit, monW)
        maxH := UdpApiClients._ConvertScreenshotLimitToPx(limits.max_height, limits.height_unit, monH)
        return {max_width: maxW, max_height: maxH}
    }

    static GetScreenshotCursorDefaultSize(client, monitorBounds) {
        limits := UdpApiClients.GetScreenshotCursorLimits(client)
        monW := 1
        monH := 1
        try monW := Max(1, Integer(monitorBounds.w))
        try monH := Max(1, Integer(monitorBounds.h))
        w := monW
        h := monH
        pctW := 100
        pctH := 100
        if (limits.max_width > 0) {
            w := UdpApiClients._ConvertScreenshotLimitToPx(limits.max_width, limits.width_unit, monW)
            pctW := (StrLower(limits.width_unit) == "pct") ? Number(limits.max_width) : 0
        }
        if (limits.max_height > 0) {
            h := UdpApiClients._ConvertScreenshotLimitToPx(limits.max_height, limits.height_unit, monH)
            pctH := (StrLower(limits.height_unit) == "pct") ? Number(limits.max_height) : 0
        }
        return {
            w: Max(1, Integer(w)),
            h: Max(1, Integer(h)),
            pct_w: pctW,
            pct_h: pctH
        }
    }

    static _ConvertScreenshotLimitToPx(value, unit, base) {
        if (value <= 0)
            return 0
        base := Max(1, Integer(base))
        u := StrLower(unit)
        if (u == "pct" || u == "percent") {
            pct := Number(value)
            if (pct <= 0)
                return 0
            return Max(1, Round(base * pct / 100))
        }
        return Max(1, Round(Number(value)))
    }

    static _GetStr(obj, key, default) {
        if !IsObject(obj) || !obj.Has(key)
            return default
        return String(obj[key])
    }

    static _GetInt(obj, key, default) {
        if !IsObject(obj) || !obj.Has(key)
            return default
        v := obj[key]
        if IsNumber(v)
            return Integer(v)
        return default
    }

    static _GetNum(obj, key, default) {
        if !IsObject(obj) || !obj.Has(key)
            return default
        v := obj[key]
        if IsNumber(v)
            return Number(v)
        return default
    }

    static _GetBool(obj, key, default) {
        if !IsObject(obj) || !obj.Has(key)
            return default
        v := obj[key]
        if (v == true || v == 1 || v == "1")
            return true
        if (v == false || v == 0 || v == "0")
            return false
        return default
    }
}