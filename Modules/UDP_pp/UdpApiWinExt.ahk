; ============================================================================
;  UdpApiWinExt.ahk — расширенный WinAPI для UDP-сервера (необязательный модуль)
;
;  Подключается из UdpApiWinApi (#Include *i). Если файла нет, работают только
;  базовые операции, а новые отвечают unknown_winapi.
;
;  Операции (WINAPI|имя|аргументы):
;    get_windows [фильтр|лимит]           видимые окна верхнего уровня, сверху вниз по Z
;    get_windows_by_pid pid[,pid…]|exe    все окна процесса, включая скрытые
;    get_monitors                         мониторы, рабочие области, DPI
;    get_window_children hwnd [k=v…]      дерево элементов (UI Automation) или контролов Win32
;    element_at_point x|y                 элемент под точкой экрана
;    wait_window spec|appear/close|мс     дождаться появления/закрытия окна (без блокировки сервера)
;    control_list hwnd                    контролы Win32 с ClassNN, текстом и координатами
;    control_get_text / control_set_text / control_click / control_focus
;    window_topmost hwnd[|1/0/toggle]     поверх всех окон
;    window_bring_to_top hwnd             поднять в Z-порядке без активации
;    get_process_cpu pid[,pid…][|мс]      загрузка ЦП процесса за интервал
;  и SCREENSHOT|hwnd|<hwnd> — снимок окна без активации (PrintWindow).
; ============================================================================
class UdpApiWinExt {
    static Uia := 0
    static UiaWalker := 0
    static Waits := []
    static WaitTimerOn := false
    static WaitFn := 0

    static TypeNames := Map(
        50000, "Button", 50001, "Calendar", 50002, "CheckBox", 50003, "ComboBox", 50004, "Edit"
        , 50005, "Hyperlink", 50006, "Image", 50007, "ListItem", 50008, "List", 50009, "Menu"
        , 50010, "MenuBar", 50011, "MenuItem", 50012, "ProgressBar", 50013, "RadioButton"
        , 50014, "ScrollBar", 50015, "Slider", 50016, "Spinner", 50017, "StatusBar", 50018, "Tab"
        , 50019, "TabItem", 50020, "Text", 50021, "ToolBar", 50022, "ToolTip", 50023, "Tree"
        , 50024, "TreeItem", 50025, "Custom", 50026, "Group", 50027, "Thumb", 50028, "DataGrid"
        , 50029, "DataItem", 50030, "Document", 50031, "SplitButton", 50032, "Window", 50033, "Pane"
        , 50034, "Header", 50035, "HeaderItem", 50036, "Table", 50037, "TitleBar", 50038, "Separator"
    )

    ; имя -> [класс прав, описание]. Классы: read, control, message, process.
    static Catalog := Map(
        "get_windows", ["read", "[фильтр[|лимит]]: видимые окна верхнего уровня (как на панели задач), сверху вниз по Z; фильтр — часть заголовка или exe"],
        "get_windows_by_pid", ["read", "pid[,pid…] или имя.exe: все окна процесса, включая скрытые"],
        "get_monitors", ["read", "мониторы: координаты, рабочая область, DPI, масштаб, общий виртуальный экран"],
        "get_window_children", ["read", "hwnd[|depth=5|max=250|filter=Button,OK|all=1|mode=uia/win32]: дерево элементов с текстом и координатами (ctr — центр для клика)"],
        "element_at_point", ["read", "x|y: элемент UI Automation под точкой экрана"],
        "wait_window", ["read", "exe=a.exe;title=часть;class=…;pid=…[;hidden=1]|appear/close|таймаут_мс: ждёт без блокировки сервера"],
        "control_list", ["read", "hwnd: контролы Win32 (ClassNN, текст, координаты)"],
        "control_get_text", ["read", "hwnd|ClassNN или hwnd контрола: текст контрола Win32"],
        "control_set_text", ["message", "hwnd|ClassNN|текст: записать текст в контрол Win32"],
        "control_click", ["message", "hwnd|ClassNN: нажать контрол Win32 без активации окна"],
        "control_focus", ["message", "hwnd|ClassNN: передать фокус контролу Win32"],
        "window_topmost", ["control", "hwnd[|1/0/toggle]: окно поверх всех"],
        "window_bring_to_top", ["control", "hwnd: поднять окно в Z-порядке без активации"],
        "get_process_cpu", ["process", "pid[,pid…][|интервал_мс=300]: загрузка ЦП процесса"]
    )

    static PermClass(op) {
        return UdpApiWinExt.Catalog.Has(op) ? UdpApiWinExt.Catalog[op][1] : ""
    }

    ; ------------------------------------------------------------------------
    ; Диспетчер: true, если операция принадлежит модулю.
    ; ------------------------------------------------------------------------
    static Handle(client, parts, requestId, sock, addr) {
        cmd := StrLower(parts[1])
        if !UdpApiWinExt.Catalog.Has(cmd)
            return false
        try {
            switch cmd {
                case "get_windows": UdpApiWinExt._GetWindows(parts, requestId, sock, addr)
                case "get_windows_by_pid": UdpApiWinExt._GetWindowsByPid(parts, requestId, sock, addr)
                case "get_monitors": UdpApiWinExt._GetMonitors(requestId, sock, addr)
                case "get_window_children": UdpApiWinExt._GetChildren(client, parts, requestId, sock, addr)
                case "element_at_point": UdpApiWinExt._ElementAtPoint(parts, requestId, sock, addr)
                case "wait_window": UdpApiWinExt._WaitWindow(parts, requestId, sock, addr)
                case "control_list": UdpApiWinExt._ControlList(client, parts, requestId, sock, addr)
                case "control_get_text", "control_set_text", "control_click", "control_focus":
                    UdpApiWinExt._ControlOp(client, cmd, parts, requestId, sock, addr)
                case "window_topmost": UdpApiWinExt._Topmost(client, parts, requestId, sock, addr)
                case "window_bring_to_top": UdpApiWinExt._BringToTop(client, parts, requestId, sock, addr)
                case "get_process_cpu": UdpApiWinExt._ProcessCpu(parts, requestId, sock, addr)
            }
        } catch as e {
            try Logger.Error("UdpApiWinExt", cmd ": " e.Message)
            UdpApi._Send(sock, addr, "ERR|" requestId "|winapi_error|" e.Message)
        }
        return true
    }

    ; ------------------------------------------------------------------------
    ; Вспомогательное
    ; ------------------------------------------------------------------------
    static _Arg(parts, i) => (parts.Length >= i) ? Trim(parts[i]) : ""

    static _Reply(sock, addr, requestId, obj) {
        UdpApi._Send(sock, addr, "OK|" requestId "|" UdpApiJson.Encode(obj))
    }

    static _Err(sock, addr, requestId, code, msg) {
        UdpApi._Send(sock, addr, "ERR|" requestId "|" code "|" msg)
    }

    ; hwnd из текста; 0, если окна нет.
    static _Hwnd(text) {
        text := Trim(text)
        if !IsInteger(text)
            return 0
        h := Integer(text)
        return DllCall("IsWindow", "Ptr", h, "Int") ? h : 0
    }

    ; Клиенту с белым списком контекстов можно трогать только окно с фокусом.
    static _TargetAllowed(client, hwnd) {
        mode := "open"
        try mode := client.context_mode
        if (mode != "whitelist")
            return true
        fg := DllCall("GetForegroundWindow", "Ptr")
        a := DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")
        b := DllCall("GetAncestor", "Ptr", fg, "UInt", 2, "Ptr")
        return (a && a == b)
    }

    ; Возвращает hwnd или 0 (ответ об ошибке уже отправлен).
    static _TargetOrErr(client, text, requestId, sock, addr) {
        h := UdpApiWinExt._Hwnd(text)
        if !h {
            UdpApiWinExt._Err(sock, addr, requestId, "no_window", "Окно не найдено: " text)
            return 0
        }
        if !UdpApiWinExt._TargetAllowed(client, h) {
            UdpApiWinExt._Err(sock, addr, requestId, "context_restricted", "Клиенту разрешено работать только с окном, находящимся в фокусе")
            return 0
        }
        return h
    }

    static _Kv(parts, from) {
        kv := Map()
        i := from
        while (i <= parts.Length) {
            p := Trim(parts[i])
            eq := InStr(p, "=")
            if (eq > 1)
                kv[StrLower(Trim(SubStr(p, 1, eq - 1)))] := Trim(SubStr(p, eq + 1))
            else if (p != "" && !kv.Has("_pos"))
                kv["_pos"] := p
            i++
        }
        return kv
    }

    static _Num(kv, key, def, lo, hi) {
        if kv.Has(key) && IsInteger(kv[key])
            return Max(lo, Min(hi, Integer(kv[key])))
        return def
    }

    static _Clip(s, n := 80) {
        s := StrReplace(StrReplace(s, "`r", " "), "`n", " ")
        return (StrLen(s) > n) ? SubStr(s, 1, n) "…" : s
    }

    static _Rect(hwnd) {
        buf := Buffer(16, 0)
        if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 9, "Ptr", buf, "UInt", 16, "Int") != 0)
            DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", buf)
        x := NumGet(buf, 0, "Int")
        y := NumGet(buf, 4, "Int")
        return {x: x, y: y, w: NumGet(buf, 8, "Int") - x, h: NumGet(buf, 12, "Int") - y}
    }

    static _IsCloaked(hwnd) {
        b := Buffer(4, 0)
        if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "Ptr", b, "UInt", 4, "Int") == 0)
            return NumGet(b, 0, "UInt") != 0
        return false
    }

    static _ExStyle(hwnd) => DllCall("GetWindowLongPtr", "Ptr", hwnd, "Int", -20, "Ptr")
    static _Style(hwnd) => DllCall("GetWindowLongPtr", "Ptr", hwnd, "Int", -16, "Ptr")

    static _Monitors() {
        mons := []
        n := MonitorGetCount()
        prim := MonitorGetPrimary()
        Loop n {
            i := A_Index
            MonitorGet(i, &l, &t, &r, &b)
            MonitorGetWorkArea(i, &wl, &wt, &wr, &wb)
            dpi := 96
            try {
                pt := Buffer(8, 0)
                NumPut("Int", l + 1, pt, 0)
                NumPut("Int", t + 1, pt, 4)
                hm := DllCall("MonitorFromPoint", "Int64", NumGet(pt, 0, "Int64"), "UInt", 2, "Ptr")
                dx := 0
                dy := 0
                if (DllCall("shcore\GetDpiForMonitor", "Ptr", hm, "Int", 0, "UInt*", &dx, "UInt*", &dy, "Int") == 0 && dx > 0)
                    dpi := dx
            }
            nm := ""
            try nm := MonitorGetName(i)
            mons.Push({i: i, primary: (i == prim), x: l, y: t, w: r - l, h: b - t
                , wx: wl, wy: wt, ww: wr - wl, wh: wb - wt, dpi: dpi, name: nm})
        }
        return mons
    }

    static _MonOf(mons, cx, cy) {
        for m in mons {
            if (cx >= m.x && cx < m.x + m.w && cy >= m.y && cy < m.y + m.h)
                return m.i
        }
        return 0
    }

    static _WinBrief(hwnd) {
        o := Map("hwnd", hwnd)
        try o["exe"] := WinGetProcessName("ahk_id " hwnd)
        try o["pid"] := WinGetPID("ahk_id " hwnd)
        try o["title"] := UdpApiWinExt._Clip(WinGetTitle("ahk_id " hwnd), 100)
        try o["class"] := WinGetClass("ahk_id " hwnd)
        try {
            rc := UdpApiWinExt._Rect(hwnd)
            o["r"] := [rc.x, rc.y, rc.w, rc.h]
        }
        return o
    }

    ; ------------------------------------------------------------------------
    ; get_windows
    ; ------------------------------------------------------------------------
    static _GetWindows(parts, requestId, sock, addr) {
        filt := StrLower(UdpApiWinExt._Arg(parts, 2))
        limit := 100
        lim := UdpApiWinExt._Arg(parts, 3)
        if IsInteger(lim)
            limit := Max(1, Min(500, Integer(lim)))
        mons := UdpApiWinExt._Monitors()
        fg := DllCall("GetForegroundWindow", "Ptr")
        out := []
        total := 0
        z := 0
        for hwnd in WinGetList() {
            try {
                if !DllCall("IsWindowVisible", "Ptr", hwnd, "Int")
                    continue
                if UdpApiWinExt._IsCloaked(hwnd)
                    continue
                ex := UdpApiWinExt._ExStyle(hwnd)
                title := WinGetTitle("ahk_id " hwnd)
                z++
                if (title == "")
                    continue
                if ((ex & 0x80) && !(ex & 0x40000))
                    continue
                exe := WinGetProcessName("ahk_id " hwnd)
                if (filt != "" && !InStr(title, filt) && !InStr(exe, filt))
                    continue
                total++
                if (out.Length >= limit)
                    continue
                rc := UdpApiWinExt._Rect(hwnd)
                mm := WinGetMinMax("ahk_id " hwnd)
                o := Map("hwnd", hwnd, "z", z, "exe", exe, "pid", WinGetPID("ahk_id " hwnd)
                    , "title", UdpApiWinExt._Clip(title, 100), "class", WinGetClass("ahk_id " hwnd)
                    , "r", [rc.x, rc.y, rc.w, rc.h], "mon", UdpApiWinExt._MonOf(mons, rc.x + rc.w // 2, rc.y + rc.h // 2))
                if (mm == -1)
                    o["state"] := "min"
                else if (mm == 1)
                    o["state"] := "max"
                if (hwnd == fg)
                    o["fg"] := 1
                if (ex & 0x8)
                    o["topmost"] := 1
                out.Push(o)
            }
        }
        res := Map("total", total, "windows", out)
        if (total > out.Length)
            res["truncated"] := 1
        UdpApiWinExt._ReplyFit(sock, addr, requestId, res, "windows")
    }

    ; Ответ не должен превышать датаграмму: лишнее отрезается с конца списка.
    static _ReplyFit(sock, addr, requestId, obj, listKey) {
        json := UdpApiJson.Encode(obj)
        list := obj[listKey]
        while (StrLen(json) > 58000 && list.Length > 1) {
            list.Length := list.Length * 3 // 4
            obj["truncated"] := 1
            json := UdpApiJson.Encode(obj)
        }
        UdpApi._Send(sock, addr, "OK|" requestId "|" json)
    }

    ; ------------------------------------------------------------------------
    ; get_windows_by_pid
    ; ------------------------------------------------------------------------
    static _GetWindowsByPid(parts, requestId, sock, addr) {
        spec := UdpApiWinExt._Arg(parts, 2)
        if (spec == "") {
            UdpApiWinExt._Err(sock, addr, requestId, "bad_args", "Use: get_windows_by_pid|pid[,pid]|exe.name")
            return
        }
        crit := []
        for tok in StrSplit(spec, ",") {
            tok := Trim(tok)
            if (tok == "")
                continue
            crit.Push(IsInteger(tok) ? "ahk_pid " Integer(tok) : "ahk_exe " tok)
        }
        prev := A_DetectHiddenWindows
        DetectHiddenWindows(true)
        out := []
        seen := Map()
        try {
            for c in crit {
                try {
                    for hwnd in WinGetList(c) {
                        if seen.Has(hwnd)
                            continue
                        seen[hwnd] := true
                        o := Map("hwnd", hwnd)
                        try o["pid"] := WinGetPID("ahk_id " hwnd)
                        try o["exe"] := WinGetProcessName("ahk_id " hwnd)
                        try o["title"] := UdpApiWinExt._Clip(WinGetTitle("ahk_id " hwnd), 100)
                        try o["class"] := WinGetClass("ahk_id " hwnd)
                        o["visible"] := DllCall("IsWindowVisible", "Ptr", hwnd, "Int") ? 1 : 0
                        try {
                            if (WinGetMinMax("ahk_id " hwnd) == -1)
                                o["state"] := "min"
                        }
                        out.Push(o)
                    }
                }
            }
        } finally {
            DetectHiddenWindows(prev)
        }
        res := Map("count", out.Length, "windows", out)
        pids := []
        for c in crit {
            if (SubStr(c, 1, 8) == "ahk_pid ") {
                p := Integer(SubStr(c, 9))
                pids.Push(Map("pid", p, "running", ProcessExist(p) ? 1 : 0))
            }
        }
        if (pids.Length)
            res["processes"] := pids
        UdpApiWinExt._ReplyFit(sock, addr, requestId, res, "windows")
    }

    ; ------------------------------------------------------------------------
    ; get_monitors
    ; ------------------------------------------------------------------------
    static _GetMonitors(requestId, sock, addr) {
        mons := UdpApiWinExt._Monitors()
        list := []
        for m in mons {
            o := Map("i", m.i, "x", m.x, "y", m.y, "w", m.w, "h", m.h
                , "work", [m.wx, m.wy, m.ww, m.wh], "dpi", m.dpi, "scale", Round(m.dpi * 100 / 96))
            if m.primary
                o["primary"] := 1
            if (m.name != "")
                o["name"] := m.name
            list.Push(o)
        }
        res := Map("count", list.Length, "monitors", list
            , "virtual", [SysGet(76), SysGet(77), SysGet(78), SysGet(79)])
        try {
            ctx := DllCall("GetThreadDpiAwarenessContext", "Ptr")
            res["dpi_awareness"] := DllCall("GetAwarenessFromDpiAwarenessContext", "Ptr", ctx, "Int")
        }
        UdpApiWinExt._Reply(sock, addr, requestId, res)
    }

    ; ------------------------------------------------------------------------
    ; Дополнение к get_window_info: Z-порядок, перекрытие, куда попадёт клик
    ; ------------------------------------------------------------------------
    static AddInfo(obj, hwnd) {
        try {
            ex := UdpApiWinExt._ExStyle(hwnd)
            obj["visible"] := DllCall("IsWindowVisible", "Ptr", hwnd, "Int") ? 1 : 0
            obj["enabled"] := DllCall("IsWindowEnabled", "Ptr", hwnd, "Int") ? 1 : 0
            if (ex & 0x8)
                obj["topmost"] := 1
            if UdpApiWinExt._IsCloaked(hwnd)
                obj["cloaked"] := 1
            if DllCall("IsHungAppWindow", "Ptr", hwnd, "Int")
                obj["hung"] := 1
            owner := DllCall("GetWindow", "Ptr", hwnd, "UInt", 4, "Ptr")
            if owner
                obj["owner"] := owner
            fg := DllCall("GetForegroundWindow", "Ptr")
            obj["foreground"] := (DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") == DllCall("GetAncestor", "Ptr", fg, "UInt", 2, "Ptr")) ? 1 : 0
            rc := UdpApiWinExt._Rect(hwnd)
            mons := UdpApiWinExt._Monitors()
            obj["monitor"] := UdpApiWinExt._MonOf(mons, rc.x + rc.w // 2, rc.y + rc.h // 2)
            for m in mons {
                if (m.i == obj["monitor"])
                    obj["dpi"] := m.dpi
            }
            if (obj.Has("minimized") && obj["minimized"])
                return
            ; Z-порядок и перекрытие: окна выше целевого в списке WinGetList (сверху вниз)
            area := Max(1, rc.w * rc.h)
            z := 0
            above := []
            found := false
            ownPid := ProcessExist()
            for h in WinGetList() {
                if !DllCall("IsWindowVisible", "Ptr", h, "Int")
                    continue
                z++
                if (h == hwnd) {
                    found := true
                    break
                }
                if (UdpApiWinExt._IsCloaked(h) || DllCall("IsIconic", "Ptr", h, "Int"))
                    continue
                if (WinGetPID("ahk_id " h) == ownPid)
                    continue
                r2 := UdpApiWinExt._Rect(h)
                ix := Min(rc.x + rc.w, r2.x + r2.w) - Max(rc.x, r2.x)
                iy := Min(rc.y + rc.h, r2.y + r2.h) - Max(rc.y, r2.y)
                if (ix <= 0 || iy <= 0)
                    continue
                pct := Round(ix * iy * 100 / area)
                if (pct < 2)
                    continue
                if (above.Length < 6) {
                    o := Map("hwnd", h, "pct", pct)
                    try o["exe"] := WinGetProcessName("ahk_id " h)
                    try o["title"] := UdpApiWinExt._Clip(WinGetTitle("ahk_id " h), 60)
                    above.Push(o)
                }
            }
            if found
                obj["z"] := z
            if (above.Length)
                obj["covered_by"] := above
            ; какое окно получит клик в центре
            pt := Buffer(8, 0)
            NumPut("Int", rc.x + rc.w // 2, pt, 0)
            NumPut("Int", rc.y + rc.h // 2, pt, 4)
            hit := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")
            if hit {
                root := DllCall("GetAncestor", "Ptr", hit, "UInt", 2, "Ptr")
                ch := Map("hwnd", root, "ok", (root == DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")) ? 1 : 0)
                if !ch["ok"] {
                    try ch["exe"] := WinGetProcessName("ahk_id " root)
                    try ch["title"] := UdpApiWinExt._Clip(WinGetTitle("ahk_id " root), 60)
                }
                obj["center_hit"] := ch
            }
        }
    }

    ; ------------------------------------------------------------------------
    ; UI Automation
    ; ------------------------------------------------------------------------
    static _UiaInit() {
        if UdpApiWinExt.UiaWalker
            return true
        try {
            uia := ComObject("{ff48dba4-60ef-4201-aa87-54103eef594e}", "{30cbe57d-d9d0-452a-ab13-7ac5ac4825ee}")
            w := 0
            ComCall(14, uia, "Ptr*", &w)         ; get_ControlViewWalker
            if !w
                return false
            UdpApiWinExt.Uia := uia
            UdpApiWinExt.UiaWalker := w
            return true
        } catch as e {
            try Logger.Error("UdpApiWinExt", "UI Automation недоступна: " e.Message)
        }
        return false
    }

    static _UiaStr(el, idx) {
        p := 0
        try ComCall(idx, el, "Ptr*", &p)
        if !p
            return ""
        s := StrGet(p, "UTF-16")
        DllCall("oleaut32\SysFreeString", "Ptr", p)
        return s
    }

    static _UiaInt(el, idx, def := 0) {
        v := def
        try ComCall(idx, el, "Int*", &v)
        return v
    }

    ; Сведения об элементе: Map или "" (если нечего показать).
    static _UiaNode(el, all) {
        rb := Buffer(16, 0)
        try ComCall(43, el, "Ptr", rb)          ; get_CurrentBoundingRectangle
        l := NumGet(rb, 0, "Int")
        t := NumGet(rb, 4, "Int")
        w := NumGet(rb, 8, "Int") - l
        h := NumGet(rb, 12, "Int") - t
        off := UdpApiWinExt._UiaInt(el, 38)     ; IsOffscreen
        if (!all && (off || w <= 0 || h <= 0))
            return ""
        ty := UdpApiWinExt._UiaInt(el, 21)      ; ControlType
        n := Map("t", UdpApiWinExt.TypeNames.Has(ty) ? UdpApiWinExt.TypeNames[ty] : ty)
        pw := UdpApiWinExt._UiaInt(el, 35)      ; IsPassword
        name := UdpApiWinExt._UiaStr(el, 23)
        if (name != "" && !pw)
            n["n"] := UdpApiWinExt._Clip(name)
        aid := UdpApiWinExt._UiaStr(el, 29)
        if (aid != "")
            n["a"] := UdpApiWinExt._Clip(aid, 60)
        cls := UdpApiWinExt._UiaStr(el, 30)
        if (cls != "")
            n["cls"] := cls
        n["r"] := [l, t, w, h]
        n["ctr"] := [l + w // 2, t + h // 2]
        if !UdpApiWinExt._UiaInt(el, 28, 1)     ; IsEnabled
            n["en"] := 0
        if off
            n["off"] := 1
        if UdpApiWinExt._UiaInt(el, 26)         ; HasKeyboardFocus
            n["foc"] := 1
        if pw
            n["pw"] := 1
        return n
    }

    static _FilterOk(node, toks) {
        if (toks.Length == 0)
            return true
        for tk in toks {
            low := StrLower(tk)
            if (StrLower(String(node["t"])) == low)
                return true
            for key in ["n", "a", "cls"] {
                if (node.Has(key) && InStr(node[key], tk))
                    return true
            }
        }
        return false
    }

    static _UiaWalk(ctx, el, depth, parentId) {
        child := 0
        try ComCall(4, UdpApiWinExt.UiaWalker, "Ptr", el, "Ptr*", &child)   ; GetFirstChildElement
        while child {
            if (ctx.seen >= ctx.maxSeen || A_TickCount > ctx.deadline) {
                ctx.truncated := true
                ObjRelease(child)
                return
            }
            ctx.seen++
            node := ""
            try node := UdpApiWinExt._UiaNode(child, ctx.all)
            myId := parentId
            if IsObject(node) {
                if UdpApiWinExt._FilterOk(node, ctx.toks) {
                    if (ctx.nodes.Length >= ctx.max) {
                        ctx.truncated := true
                        ObjRelease(child)
                        return
                    }
                    id := ctx.nodes.Length + 1
                    node["id"] := id
                    if (ctx.toks.Length == 0)
                        node["p"] := parentId
                    node["d"] := depth
                    ctx.nodes.Push(node)
                    myId := id
                }
                if (depth < ctx.depth)
                    UdpApiWinExt._UiaWalk(ctx, child, depth + 1, myId)
            } else if (depth < ctx.depth) {
                ; невидимый узел: потомки всё равно могут быть видимы (контейнеры)
                UdpApiWinExt._UiaWalk(ctx, child, depth + 1, parentId)
            }
            nxt := 0
            try ComCall(6, UdpApiWinExt.UiaWalker, "Ptr", child, "Ptr*", &nxt)   ; GetNextSiblingElement
            ObjRelease(child)
            child := nxt
        }
    }

    static _GetChildren(client, parts, requestId, sock, addr) {
        hwnd := UdpApiWinExt._TargetOrErr(client, UdpApiWinExt._Arg(parts, 2), requestId, sock, addr)
        if !hwnd
            return
        kv := UdpApiWinExt._Kv(parts, 3)
        if (kv.Has("_pos") && IsInteger(kv["_pos"]) && !kv.Has("depth"))
            kv["depth"] := kv["_pos"]
        mode := kv.Has("mode") ? StrLower(kv["mode"]) : "uia"
        if (mode == "win32") {
            UdpApiWinExt._ControlTree(hwnd, kv, requestId, sock, addr)
            return
        }
        if !UdpApiWinExt._UiaInit() {
            UdpApiWinExt._ControlTree(hwnd, kv, requestId, sock, addr, "uia_unavailable")
            return
        }
        toks := []
        if kv.Has("filter") {
            for tk in StrSplit(kv["filter"], ",") {
                if (Trim(tk) != "")
                    toks.Push(Trim(tk))
            }
        }
        ctx := {nodes: [], toks: toks, seen: 0, truncated: false
            , depth: UdpApiWinExt._Num(kv, "depth", 5, 1, 15)
            , max: UdpApiWinExt._Num(kv, "max", 250, 1, 800)
            , maxSeen: 6000
            , all: (kv.Has("all") && kv["all"] != "0")
            , deadline: A_TickCount + UdpApiWinExt._Num(kv, "budget_ms", 4000, 500, 15000)}
        root := 0
        try ComCall(6, UdpApiWinExt.Uia, "Ptr", hwnd, "Ptr*", &root)     ; ElementFromHandle
        if !root {
            UdpApiWinExt._ControlTree(hwnd, kv, requestId, sock, addr, "uia_no_element")
            return
        }
        res := Map("hwnd", hwnd, "source", "uia")
        try {
            rn := UdpApiWinExt._UiaNode(root, true)
            if IsObject(rn)
                res["root"] := rn
            UdpApiWinExt._UiaWalk(ctx, root, 1, 0)
        } finally {
            ObjRelease(root)
        }
        if (ctx.nodes.Length == 0 && ctx.toks.Length == 0 && !ctx.all) {
            ; пусто: окно «слепое» для UIA (игры, старые приложения) - отдаём контролы Win32
            UdpApiWinExt._ControlTree(hwnd, kv, requestId, sock, addr, "uia_empty")
            return
        }
        res["count"] := ctx.nodes.Length
        res["nodes"] := ctx.nodes
        if ctx.truncated
            res["truncated"] := 1
        res["note"] := "r=[x,y,w,h] экранные координаты; ctr — центр для клика; p — родитель (id), d — глубина"
        UdpApiWinExt._ReplyFit(sock, addr, requestId, res, "nodes")
    }

    static _ElementAtPoint(parts, requestId, sock, addr) {
        x := UdpApiWinExt._Arg(parts, 2)
        y := UdpApiWinExt._Arg(parts, 3)
        if (!IsInteger(x) || !IsInteger(y)) {
            UdpApiWinExt._Err(sock, addr, requestId, "bad_args", "Use: element_at_point|x|y")
            return
        }
        if !UdpApiWinExt._UiaInit() {
            UdpApiWinExt._Err(sock, addr, requestId, "winapi_error", "UI Automation недоступна")
            return
        }
        pt := Buffer(8, 0)
        NumPut("Int", Integer(x), pt, 0)
        NumPut("Int", Integer(y), pt, 4)
        el := 0
        try ComCall(7, UdpApiWinExt.Uia, "Int64", NumGet(pt, 0, "Int64"), "Ptr*", &el)   ; ElementFromPoint
        if !el {
            UdpApiWinExt._Reply(sock, addr, requestId, Map("found", 0))
            return
        }
        try {
            n := UdpApiWinExt._UiaNode(el, true)
            res := Map("found", 1)
            if IsObject(n)
                res["element"] := n
            h := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")
            if h
                res["window"] := UdpApiWinExt._WinBrief(DllCall("GetAncestor", "Ptr", h, "UInt", 2, "Ptr") || h)
        } finally {
            ObjRelease(el)
        }
        UdpApiWinExt._Reply(sock, addr, requestId, res)
    }

    ; ------------------------------------------------------------------------
    ; Контролы Win32
    ; ------------------------------------------------------------------------
    static _ControlTree(hwnd, kv, requestId, sock, addr, why := "") {
        nodes := UdpApiWinExt._Win32Controls(hwnd, UdpApiWinExt._Num(kv, "max", 250, 1, 800), (kv.Has("all") && kv["all"] != "0"))
        res := Map("hwnd", hwnd, "source", "win32", "count", nodes.Length, "nodes", nodes)
        if (why != "")
            res["fallback"] := why
        res["note"] := "r=[x,y,w,h] экранные координаты; ctr — центр для клика; cn — ClassNN для control_*"
        UdpApiWinExt._ReplyFit(sock, addr, requestId, res, "nodes")
    }

    static _Win32Controls(hwnd, max, all) {
        nodes := []
        hw := []
        cn := []
        try hw := WinGetControlsHwnd("ahk_id " hwnd)
        try cn := WinGetControls("ahk_id " hwnd)
        for i, ch in hw {
            if (nodes.Length >= max)
                break
            try {
                vis := DllCall("IsWindowVisible", "Ptr", ch, "Int")
                if (!vis && !all)
                    continue
                rb := Buffer(16, 0)
                DllCall("GetWindowRect", "Ptr", ch, "Ptr", rb)
                l := NumGet(rb, 0, "Int")
                t := NumGet(rb, 4, "Int")
                w := NumGet(rb, 8, "Int") - l
                h := NumGet(rb, 12, "Int") - t
                pw := (UdpApiWinExt._Style(ch) & 0x20) && InStr(WinGetClass("ahk_id " ch), "Edit")
                n := Map("id", nodes.Length + 1, "hwnd", ch, "cn", (i <= cn.Length) ? cn[i] : ""
                    , "t", WinGetClass("ahk_id " ch), "r", [l, t, w, h], "ctr", [l + w // 2, t + h // 2])
                txt := ""
                if !pw {
                    try txt := ControlGetText("ahk_id " ch)
                    if (txt != "")
                        n["n"] := UdpApiWinExt._Clip(txt)
                } else {
                    n["pw"] := 1
                }
                if !DllCall("IsWindowEnabled", "Ptr", ch, "Int")
                    n["en"] := 0
                if !vis
                    n["off"] := 1
                nodes.Push(n)
            }
        }
        return nodes
    }

    static _ControlList(client, parts, requestId, sock, addr) {
        hwnd := UdpApiWinExt._TargetOrErr(client, UdpApiWinExt._Arg(parts, 2), requestId, sock, addr)
        if !hwnd
            return
        UdpApiWinExt._ControlTree(hwnd, UdpApiWinExt._Kv(parts, 3), requestId, sock, addr)
    }

    static _ControlOp(client, cmd, parts, requestId, sock, addr) {
        hwnd := UdpApiWinExt._TargetOrErr(client, UdpApiWinExt._Arg(parts, 2), requestId, sock, addr)
        if !hwnd
            return
        ctl := UdpApiWinExt._Arg(parts, 3)
        if (ctl == "") {
            UdpApiWinExt._Err(sock, addr, requestId, "bad_args", "Нужен ClassNN или hwnd контрола")
            return
        }
        ctlSpec := IsInteger(ctl) ? "ahk_id " Integer(ctl) : ctl
        win := "ahk_id " hwnd
        switch cmd {
            case "control_get_text":
                if (IsInteger(ctl) && (UdpApiWinExt._Style(Integer(ctl)) & 0x20)) {
                    UdpApiWinExt._Err(sock, addr, requestId, "blocked", "Текст поля пароля не отдаётся")
                    return
                }
                txt := ControlGetText(ctlSpec, win)
                UdpApiWinExt._Reply(sock, addr, requestId, Map("hwnd", hwnd, "control", ctl, "text", (StrLen(txt) > 4000) ? SubStr(txt, 1, 4000) : txt, "truncated", (StrLen(txt) > 4000) ? 1 : 0))
            case "control_set_text":
                ; текст может содержать "|": берём всё после третьего поля
                txt := ""
                i := 4
                while (i <= parts.Length) {
                    txt .= (i > 4 ? "|" : "") parts[i]
                    i++
                }
                ControlSetText(txt, ctlSpec, win)
                UdpApi._Send(sock, addr, "OK|" requestId "|set")
            case "control_click":
                ControlClick(ctlSpec, win, , , , "NA")
                UdpApi._Send(sock, addr, "OK|" requestId "|clicked")
            case "control_focus":
                ControlFocus(ctlSpec, win)
                UdpApi._Send(sock, addr, "OK|" requestId "|focused")
        }
    }

    ; ------------------------------------------------------------------------
    ; Z-порядок
    ; ------------------------------------------------------------------------
    static _Topmost(client, parts, requestId, sock, addr) {
        hwnd := UdpApiWinExt._TargetOrErr(client, UdpApiWinExt._Arg(parts, 2), requestId, sock, addr)
        if !hwnd
            return
        a := StrLower(UdpApiWinExt._Arg(parts, 3))
        cur := (UdpApiWinExt._ExStyle(hwnd) & 0x8) != 0
        want := (a == "0") ? false : (a == "toggle") ? !cur : true
        DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", want ? -1 : -2, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13, "Int")
        now := (UdpApiWinExt._ExStyle(hwnd) & 0x8) != 0
        UdpApiWinExt._Reply(sock, addr, requestId, Map("hwnd", hwnd, "topmost", now ? 1 : 0))
    }

    static _BringToTop(client, parts, requestId, sock, addr) {
        hwnd := UdpApiWinExt._TargetOrErr(client, UdpApiWinExt._Arg(parts, 2), requestId, sock, addr)
        if !hwnd
            return
        DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13, "Int")
        DllCall("BringWindowToTop", "Ptr", hwnd, "Int")
        UdpApi._Send(sock, addr, "OK|" requestId "|raised")
    }

    ; ------------------------------------------------------------------------
    ; Загрузка ЦП
    ; ------------------------------------------------------------------------
    static _CpuTimes(h) {
        buf := Buffer(32, 0)
        if !DllCall("GetProcessTimes", "Ptr", h, "Ptr", buf, "Ptr", buf.Ptr + 8, "Ptr", buf.Ptr + 16, "Ptr", buf.Ptr + 24, "Int")
            return -1
        return NumGet(buf, 16, "Int64") + NumGet(buf, 24, "Int64")      ; kernel + user, 100 нс
    }

    static _ProcessCpu(parts, requestId, sock, addr) {
        spec := UdpApiWinExt._Arg(parts, 2)
        if (spec == "") {
            UdpApiWinExt._Err(sock, addr, requestId, "bad_args", "Use: get_process_cpu|pid[,pid]|interval_ms")
            return
        }
        ms := 300
        m := UdpApiWinExt._Arg(parts, 3)
        if IsInteger(m)
            ms := Max(100, Min(2000, Integer(m)))
        items := []
        for tok in StrSplit(spec, ",") {
            tok := Trim(tok)
            if (!IsInteger(tok) || items.Length >= 20)
                continue
            pid := Integer(tok)
            h := DllCall("OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")
            if !h {
                items.Push({pid: pid, h: 0, t0: -1})
                continue
            }
            items.Push({pid: pid, h: h, t0: UdpApiWinExt._CpuTimes(h)})
        }
        w0 := A_TickCount
        Sleep(ms)
        el := Max(1, A_TickCount - w0)
        cores := Max(1, Integer(EnvGet("NUMBER_OF_PROCESSORS") || 1))
        out := []
        for it in items {
            o := Map("pid", it.pid)
            if (!it.h || it.t0 < 0) {
                o["error"] := "no_access_or_not_running"
                out.Push(o)
                if it.h
                    DllCall("CloseHandle", "Ptr", it.h)
                continue
            }
            t1 := UdpApiWinExt._CpuTimes(it.h)
            DllCall("CloseHandle", "Ptr", it.h)
            if (t1 < 0) {
                o["error"] := "exited"
            } else {
                perCore := (t1 - it.t0) / (el * 10000) * 100
                o["cpu_core_pct"] := Round(perCore, 1)
                o["cpu_pct"] := Round(perCore / cores, 1)
            }
            try o["exe"] := ProcessGetName(it.pid)
            out.Push(o)
        }
        UdpApiWinExt._Reply(sock, addr, requestId, Map("sample_ms", el, "cores", cores, "processes", out
            , "note", "cpu_core_pct: 100 = одно ядро полностью; cpu_pct: доля всей машины"))
    }

    ; ------------------------------------------------------------------------
    ; wait_window: проверка по таймеру, сервер не блокируется
    ; ------------------------------------------------------------------------
    static _ParseSpec(text) {
        s := {exe: "", title: "", cls: "", pid: 0, hidden: false}
        for part in StrSplit(text, ";") {
            eq := InStr(part, "=")
            if (eq < 2)
                continue
            k := StrLower(Trim(SubStr(part, 1, eq - 1)))
            v := Trim(SubStr(part, eq + 1))
            switch k {
                case "exe": s.exe := StrLower(v)
                case "title": s.title := v
                case "class": s.cls := StrLower(v)
                case "pid": s.pid := IsInteger(v) ? Integer(v) : 0
                case "hidden": s.hidden := (v != "0" && v != "")
            }
        }
        return s
    }

    static _Match(spec) {
        out := []
        prev := A_DetectHiddenWindows
        DetectHiddenWindows(spec.hidden ? true : false)
        try {
            for h in WinGetList() {
                try {
                    if (spec.pid && WinGetPID("ahk_id " h) != spec.pid)
                        continue
                    if (spec.exe != "" && StrLower(WinGetProcessName("ahk_id " h)) != spec.exe)
                        continue
                    if (spec.cls != "" && StrLower(WinGetClass("ahk_id " h)) != spec.cls)
                        continue
                    if (spec.title != "" && !InStr(WinGetTitle("ahk_id " h), spec.title))
                        continue
                    if (!spec.hidden && !DllCall("IsWindowVisible", "Ptr", h, "Int"))
                        continue
                    out.Push(h)
                }
            }
        } finally {
            DetectHiddenWindows(prev)
        }
        return out
    }

    static _WaitWindow(parts, requestId, sock, addr) {
        spec := UdpApiWinExt._ParseSpec(UdpApiWinExt._Arg(parts, 2))
        ev := StrLower(UdpApiWinExt._Arg(parts, 3))
        if (ev == "")
            ev := "appear"
        if (ev != "appear" && ev != "close") {
            UdpApiWinExt._Err(sock, addr, requestId, "bad_args", "event: appear или close")
            return
        }
        if (spec.exe == "" && spec.title == "" && spec.cls == "" && !spec.pid) {
            UdpApiWinExt._Err(sock, addr, requestId, "bad_args", "Use: wait_window|exe=a.exe;title=часть|appear/close|timeout_ms")
            return
        }
        tm := 10000
        t := UdpApiWinExt._Arg(parts, 4)
        if IsInteger(t)
            tm := Max(100, Min(120000, Integer(t)))
        w := {req: requestId, sock: sock, addr: addr, spec: spec, ev: ev, t0: A_TickCount, deadline: A_TickCount + tm, first: true}
        if UdpApiWinExt._CheckWait(w)
            return
        if (UdpApiWinExt.Waits.Length >= 16) {
            UdpApiWinExt._Err(sock, addr, requestId, "busy", "Слишком много ожидающих wait_window")
            return
        }
        w.first := false
        UdpApiWinExt.Waits.Push(w)
        if !UdpApiWinExt.WaitTimerOn {
            UdpApiWinExt.WaitFn := ObjBindMethod(UdpApiWinExt, "_PollWaits")
            SetTimer(UdpApiWinExt.WaitFn, 100)
            UdpApiWinExt.WaitTimerOn := true
        }
    }

    ; true, если ожидание завершено (ответ отправлен).
    static _CheckWait(w) {
        found := UdpApiWinExt._Match(w.spec)
        done := (w.ev == "appear") ? (found.Length > 0) : (found.Length == 0)
        timeout := false
        if (!done && A_TickCount >= w.deadline)
            timeout := true
        if (!done && !timeout)
            return false
        res := Map("event", w.ev, "matched", done ? 1 : 0, "waited_ms", A_TickCount - w.t0)
        if w.first
            res["already"] := 1
        if (timeout)
            res["timeout"] := 1
        if (done && w.ev == "appear")
            res["window"] := UdpApiWinExt._WinBrief(found[1])
        try UdpApi._Send(w.sock, w.addr, "OK|" w.req "|" UdpApiJson.Encode(res))
        return true
    }

    static _PollWaits() {
        keep := []
        for w in UdpApiWinExt.Waits {
            try {
                if UdpApiWinExt._CheckWait(w)
                    continue
            } catch {
                continue
            }
            keep.Push(w)
        }
        UdpApiWinExt.Waits := keep
        if (keep.Length == 0 && UdpApiWinExt.WaitTimerOn) {
            SetTimer(UdpApiWinExt.WaitFn, 0)
            UdpApiWinExt.WaitTimerOn := false
        }
    }

    ; ------------------------------------------------------------------------
    ; SCREENSHOT|hwnd|<hwnd>: снимок любого окна без активации (PrintWindow)
    ; ------------------------------------------------------------------------
    static HandleWindowShot(client, hwndText, cacheDir, requestId, sock, addr) {
        access := UdpApiPermissions.CheckScreenshotMode(client, "window", "window")
        if !access.ok {
            parts := StrSplit(access.reason, "|", , 2)
            UdpApiWinExt._Err(sock, addr, requestId, parts[1], parts.Length > 1 ? parts[2] : access.reason)
            return
        }
        hwnd := UdpApiWinExt._TargetOrErr(client, hwndText, requestId, sock, addr)
        if !hwnd
            return
        if DllCall("IsIconic", "Ptr", hwnd, "Int") {
            UdpApiWinExt._Err(sock, addr, requestId, "window_minimized", "Окно свёрнуто: PrintWindow не может его снять")
            return
        }
        path := UdpApiWinExt._CaptureWindow(client, hwnd, cacheDir)
        if (path == "") {
            UdpApiWinExt._Err(sock, addr, requestId, "capture_failed", "Не удалось снять окно")
            return
        }
        rc := UdpApiWinExt._Rect(hwnd)
        UdpApiCommands._SendScreenshotExtended(sock, addr, requestId, path, "window", "window", 0
            , "hwnd=" hwnd, rc.x, rc.y, rc.w, rc.h, false, false)
    }

    static _CaptureWindow(client, hwnd, cacheDir) {
        buf := Buffer(16, 0)
        if !DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", buf, "Int")
            return ""
        w := NumGet(buf, 8, "Int") - NumGet(buf, 0, "Int")
        h := NumGet(buf, 12, "Int") - NumGet(buf, 4, "Int")
        if (w <= 0 || h <= 0)
            return ""
        path := cacheDir "\" FormatTime(, "yyyy-MM-dd_HHmmss") "_hwnd" A_MSec "_" w "x" h ".png"
        try {
            MouseImageSearch.EnsureGdiPlus()
            if (MouseImageSearch.GdipToken == 0)
                return ""
            sdc := DllCall("GetDC", "Ptr", 0, "Ptr")
            mdc := DllCall("CreateCompatibleDC", "Ptr", sdc, "Ptr")
            hbm := DllCall("CreateCompatibleBitmap", "Ptr", sdc, "Int", w, "Int", h, "Ptr")
            old := DllCall("SelectObject", "Ptr", mdc, "Ptr", hbm, "Ptr")
            ok := DllCall("PrintWindow", "Ptr", hwnd, "Ptr", mdc, "UInt", 2, "Int")   ; PW_RENDERFULLCONTENT
            if !ok
                ok := DllCall("PrintWindow", "Ptr", hwnd, "Ptr", mdc, "UInt", 0, "Int")
            DllCall("SelectObject", "Ptr", mdc, "Ptr", old, "Ptr")
            pBitmap := 0
            st := 1
            if ok
                st := DllCall("gdiplus\GdipCreateBitmapFromHBITMAP", "Ptr", hbm, "Ptr", 0, "Ptr*", &pBitmap, "Int")
            DllCall("DeleteObject", "Ptr", hbm)
            DllCall("DeleteDC", "Ptr", mdc, "Ptr")
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", sdc)
            if (!ok || st != 0 || !pBitmap)
                return ""
            clsid := Buffer(16, 0)
            DllCall("ole32\CLSIDFromString", "WStr", "{557CF406-1A04-11D3-9A73-0000F81EF32E}", "Ptr", clsid, "Int")
            DllCall("gdiplus\GdipSaveImageToFile", "Ptr", pBitmap, "WStr", path, "Ptr", clsid, "Ptr", 0, "Int")
            DllCall("gdiplus\GdipDisposeImage", "Ptr", pBitmap, "Int")
        } catch as e {
            try Logger.Error("UdpApiWinExt", "Снимок окна: " e.Message)
            return ""
        }
        if !FileExist(path)
            return ""
        try UdpApiCommands._CleanCache(client, cacheDir, path)
        return path
    }
}
