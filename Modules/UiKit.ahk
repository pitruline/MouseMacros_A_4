; ============================================================================
;  UiKit.ahk — единый стиль окон MouseMacros (как у InputOverlay)
; ----------------------------------------------------------------------------
;  UiTheme   — палитра и шрифты (те же цвета, что в InputOverlay.ini)
;  UiGdip    — минимальные GDI+ примитивы (скруглённые рамки, текст)
;  UiPanel   — прозрачное окно-панель (layered window + DIB + GDI+)
;  Toast     — плавные подсказки вместо ToolTip (появление/затухание, id-слоты)
;  UiDialog  — тёмные диалоги вместо MsgBox и окон подтверждения
;
;  Любая ошибка рисования откатывается на штатные ToolTip/MsgBox, чтобы
;  сообщения никогда не пропадали. Отключить подсказки: [Settings] UiTips=0
; ============================================================================

class UiTheme {
    static Bg := 0x1A1A2E
    static Bg2 := 0x252541
    static Bg3 := 0x34345E
    static Border := 0x444466
    static Text := 0xFFFFFF
    static Dim := 0x9AA0B5
    static Ok := 0x5ADB8A
    static Warn := 0xFF5555
    static Mix := 0xFFE000
    static Core := 0x5BC8FF
    static FontUi := "Segoe UI"
    static FontMono := "Consolas"

    static Scale() {
        return A_ScreenDPI / 96
    }

    static KindColor(kind) {
        switch StrLower(kind) {
            case "error": return UiTheme.Warn
            case "warn": return UiTheme.Mix
            case "ok": return UiTheme.Ok
            default: return UiTheme.Core
        }
    }

    static Hex(rgb) {
        return Format("{:06X}", rgb & 0xFFFFFF)
    }

    static Argb(rgb, a) {
        return (Integer(Max(0, Min(255, a))) << 24) | (rgb & 0xFFFFFF)
    }
}

; ============================================================================
;  GDI+
; ============================================================================
class UiGdip {
    static Token := 0
    static Ready := false
    static Failed := false
    static Brush := 0
    static Pen := 0
    static Fmt := 0
    static MG := 0
    static Fonts := Map()
    static FontH := Map()
    static RF := Buffer(16, 0)
    static BB := Buffer(16, 0)

    static Ensure() {
        if UiGdip.Ready
            return true
        if UiGdip.Failed
            return false
        try {
            si := Buffer(A_PtrSize == 8 ? 24 : 16, 0)
            NumPut("UInt", 1, si, 0)
            token := 0
            st := DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", si, "Ptr", 0, "Int")
            if (st != 0 || !token)
                throw Error("GdiplusStartup status " st)
            UiGdip.Token := token

            b := 0, p := 0, f := 0
            DllCall("gdiplus\GdipCreateSolidFill", "UInt", 0xFFFFFFFF, "Ptr*", &b, "Int")
            DllCall("gdiplus\GdipCreatePen1", "UInt", 0xFFFFFFFF, "Float", 1.0, "Int", 2, "Ptr*", &p, "Int")
            DllCall("gdiplus\GdipStringFormatGetGenericTypographic", "Ptr*", &f, "Int")
            UiGdip.Brush := b
            UiGdip.Pen := p
            UiGdip.Fmt := f

            scr := DllCall("GetDC", "Ptr", 0, "Ptr")
            mdc := DllCall("CreateCompatibleDC", "Ptr", scr, "Ptr")
            bmp := DllCall("CreateCompatibleBitmap", "Ptr", scr, "Int", 1, "Int", 1, "Ptr")
            DllCall("SelectObject", "Ptr", mdc, "Ptr", bmp, "Ptr")
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", scr, "Int")
            mg := 0
            DllCall("gdiplus\GdipCreateFromHDC", "Ptr", mdc, "Ptr*", &mg, "Int")
            if !mg
                throw Error("GdipCreateFromHDC (measure) failed")
            DllCall("gdiplus\GdipSetTextRenderingHint", "Ptr", mg, "Int", 4, "Int")
            UiGdip.MG := mg

            UiGdip.Ready := true
            return true
        } catch as e {
            UiGdip.Failed := true
            if IsSet(Logger)
                Logger.Error("UiGdip", "Ensure: " e.Message)
            return false
        }
    }

    static Font(name, px, bold := false) {
        key := name "|" Round(px, 1) "|" (bold ? 1 : 0)
        if UiGdip.Fonts.Has(key)
            return UiGdip.Fonts[key]
        fam := 0
        st := DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", name, "Ptr", 0, "Ptr*", &fam, "Int")
        if (st != 0 || !fam)
            DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", "Arial", "Ptr", 0, "Ptr*", &fam, "Int")
        font := 0
        DllCall("gdiplus\GdipCreateFont", "Ptr", fam, "Float", px, "Int", bold ? 1 : 0, "Int", 2, "Ptr*", &font, "Int")
        UiGdip.Fonts[key] := font
        return font
    }

    static Measure(str, font, &h) {
        NumPut("Float", 0, UiGdip.RF, 0)
        NumPut("Float", 0, UiGdip.RF, 4)
        NumPut("Float", 10000, UiGdip.RF, 8)
        NumPut("Float", 10000, UiGdip.RF, 12)
        DllCall("gdiplus\GdipMeasureString", "Ptr", UiGdip.MG, "WStr", str, "Int", -1, "Ptr", font, "Ptr", UiGdip.RF, "Ptr", UiGdip.Fmt, "Ptr", UiGdip.BB, "Ptr", 0, "Ptr", 0, "Int")
        h := NumGet(UiGdip.BB, 12, "Float")
        return NumGet(UiGdip.BB, 8, "Float")
    }

    static LineHeight(font) {
        if UiGdip.FontH.Has(font)
            return UiGdip.FontH[font]
        UiGdip.Measure("Ag", font, &h)
        UiGdip.FontH[font] := h
        return h
    }

    static RRPath(x, y, w, h, r) {
        r := Max(1, Min(r, w / 2, h / 2))
        d := r * 2
        path := 0
        DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path, "Int")
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x, "Float", y, "Float", d, "Float", d, "Float", 180, "Float", 90, "Int")
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - d, "Float", y, "Float", d, "Float", d, "Float", 270, "Float", 90, "Int")
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - d, "Float", y + h - d, "Float", d, "Float", d, "Float", 0, "Float", 90, "Int")
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x, "Float", y + h - d, "Float", d, "Float", d, "Float", 90, "Float", 90, "Int")
        DllCall("gdiplus\GdipClosePathFigure", "Ptr", path, "Int")
        return path
    }

    static FillRR(g, x, y, w, h, r, argb) {
        path := UiGdip.RRPath(x, y, w, h, r)
        DllCall("gdiplus\GdipSetSolidFillColor", "Ptr", UiGdip.Brush, "UInt", argb, "Int")
        DllCall("gdiplus\GdipFillPath", "Ptr", g, "Ptr", UiGdip.Brush, "Ptr", path, "Int")
        DllCall("gdiplus\GdipDeletePath", "Ptr", path, "Int")
    }

    static StrokeRR(g, x, y, w, h, r, argb, penW) {
        path := UiGdip.RRPath(x, y, w, h, r)
        DllCall("gdiplus\GdipSetPenColor", "Ptr", UiGdip.Pen, "UInt", argb, "Int")
        DllCall("gdiplus\GdipSetPenWidth", "Ptr", UiGdip.Pen, "Float", penW, "Int")
        DllCall("gdiplus\GdipDrawPath", "Ptr", g, "Ptr", UiGdip.Pen, "Ptr", path, "Int")
        DllCall("gdiplus\GdipDeletePath", "Ptr", path, "Int")
    }

    static FillRect(g, x, y, w, h, argb) {
        DllCall("gdiplus\GdipSetSolidFillColor", "Ptr", UiGdip.Brush, "UInt", argb, "Int")
        DllCall("gdiplus\GdipFillRectangle", "Ptr", g, "Ptr", UiGdip.Brush, "Float", x, "Float", y, "Float", w, "Float", h, "Int")
    }

    static Text(g, str, x, y, font, argb) {
        if (str == "")
            return
        DllCall("gdiplus\GdipSetSolidFillColor", "Ptr", UiGdip.Brush, "UInt", argb, "Int")
        NumPut("Float", x, UiGdip.RF, 0)
        NumPut("Float", y, UiGdip.RF, 4)
        NumPut("Float", 10000, UiGdip.RF, 8)
        NumPut("Float", 10000, UiGdip.RF, 12)
        DllCall("gdiplus\GdipDrawString", "Ptr", g, "WStr", str, "Int", -1, "Ptr", font, "Ptr", UiGdip.RF, "Ptr", UiGdip.Fmt, "Ptr", UiGdip.Brush, "Int")
    }
}

; ============================================================================
;  Прозрачная панель (layered window). Размер буфера подстраивается.
; ============================================================================
class UiPanel {
    __New() {
        g := Gui("+AlwaysOnTop -Caption +ToolWindow +Disabled +E0x080800A0")
        g.BackColor := 0x000000
        this.Gui := g
        this.Hwnd := g.Hwnd
        if !this.Hwnd
            throw Error("UiPanel: не создан HWND")
        this.CapW := 0
        this.CapH := 0
        this.DC := 0
        this.HBmp := 0
        this.OldBmp := 0
        this.Bits := 0
        this.G := 0
        this.Pt := Buffer(8, 0)
        this.Sz := Buffer(8, 0)
        this.Src := Buffer(8, 0)
        this.Blend := Buffer(4, 0)
        NumPut("UChar", 1, this.Blend, 3)       ; AC_SRC_ALPHA
        this.Shown := false
    }

    ; Подгоняет буфер под нужный размер (с запасом, чтобы не пересоздавать часто).
    Fit(w, h) {
        if (this.G && w <= this.CapW && h <= this.CapH && w >= this.CapW - 160 && h >= this.CapH - 80)
            return
        this._Free()
        cw := w + 48
        ch := h + 24
        scr := DllCall("GetDC", "Ptr", 0, "Ptr")
        this.DC := DllCall("CreateCompatibleDC", "Ptr", scr, "Ptr")
        bmi := Buffer(40, 0)
        NumPut("UInt", 40, bmi, 0)
        NumPut("Int", cw, bmi, 4)
        NumPut("Int", -ch, bmi, 8)
        NumPut("UShort", 1, bmi, 12)
        NumPut("UShort", 32, bmi, 14)
        bits := 0
        this.HBmp := DllCall("CreateDIBSection", "Ptr", this.DC, "Ptr", bmi, "UInt", 0, "Ptr*", &bits, "Ptr", 0, "UInt", 0, "Ptr")
        DllCall("ReleaseDC", "Ptr", 0, "Ptr", scr, "Int")
        if !this.HBmp
            throw Error("UiPanel: CreateDIBSection failed")
        this.Bits := bits
        this.OldBmp := DllCall("SelectObject", "Ptr", this.DC, "Ptr", this.HBmp, "Ptr")
        gr := 0
        st := DllCall("gdiplus\GdipCreateFromHDC", "Ptr", this.DC, "Ptr*", &gr, "Int")
        if (st != 0 || !gr)
            throw Error("UiPanel: GdipCreateFromHDC status " st)
        this.G := gr
        DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gr, "Int", 4, "Int")
        DllCall("gdiplus\GdipSetTextRenderingHint", "Ptr", gr, "Int", 4, "Int")
        this.CapW := cw
        this.CapH := ch
        NumPut("Int", cw, this.Sz, 0)
        NumPut("Int", ch, this.Sz, 4)
    }

    Clear() {
        DllCall("msvcrt\memset", "Ptr", this.Bits, "Int", 0, "UPtr", this.CapW * this.CapH * 4, "Ptr")
    }

    Present(x, y, alpha) {
        NumPut("Int", x, this.Pt, 0)
        NumPut("Int", y, this.Pt, 4)
        NumPut("UChar", Integer(Max(0, Min(255, alpha))), this.Blend, 2)
        DllCall("UpdateLayeredWindow", "Ptr", this.Hwnd, "Ptr", 0, "Ptr", this.Pt, "Ptr", this.Sz, "Ptr", this.DC, "Ptr", this.Src, "UInt", 0, "Ptr", this.Blend, "UInt", 2, "Int")
    }

    ; Только сдвиг окна: картинка и прозрачность не перезаливаются.
    Move(x, y) {
        NumPut("Int", x, this.Pt, 0)
        NumPut("Int", y, this.Pt, 4)
        ok := DllCall("UpdateLayeredWindow", "Ptr", this.Hwnd, "Ptr", 0, "Ptr", this.Pt, "Ptr", 0, "Ptr", 0, "Ptr", 0, "UInt", 0, "Ptr", this.Blend, "UInt", 2, "Int")
        if !ok
            DllCall("UpdateLayeredWindow", "Ptr", this.Hwnd, "Ptr", 0, "Ptr", this.Pt, "Ptr", this.Sz, "Ptr", this.DC, "Ptr", this.Src, "UInt", 0, "Ptr", this.Blend, "UInt", 2, "Int")
    }

    ; SW_SHOWNA + HWND_TOPMOST без активации
    ShowNA() {
        DllCall("ShowWindow", "Ptr", this.Hwnd, "Int", 8)
        DllCall("SetWindowPos", "Ptr", this.Hwnd, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0013, "Int")
        this.Shown := true
    }

    Hide() {
        DllCall("ShowWindow", "Ptr", this.Hwnd, "Int", 0)
        this.Shown := false
    }

    _Free() {
        if this.G {
            DllCall("gdiplus\GdipDeleteGraphics", "Ptr", this.G, "Int")
            this.G := 0
        }
        if this.DC {
            if this.OldBmp
                DllCall("SelectObject", "Ptr", this.DC, "Ptr", this.OldBmp, "Ptr")
            if this.HBmp
                DllCall("DeleteObject", "Ptr", this.HBmp, "Ptr")
            DllCall("DeleteDC", "Ptr", this.DC, "Int")
        }
        this.DC := 0
        this.HBmp := 0
        this.OldBmp := 0
    }

    Destroy() {
        try this._Free()
        try this.Gui.Destroy()
    }
}

; ============================================================================
;  UiDisplay — частота обновления монитора (Гц)
; ============================================================================
class UiDisplay {
    static Cache := Map()       ; номер монитора -> {hz, at}
    static TtlMs := 5000        ; перечитывать раз в 5 с (частоту могут сменить)

    static RefreshHzAtCursor() {
        pt := Buffer(8, 0)
        DllCall("GetCursorPos", "Ptr", pt)
        return UiDisplay.RefreshHz(NumGet(pt, 0, "Int"), NumGet(pt, 4, "Int"))
    }

    static RefreshHz(x, y) {
        n := 1
        try {
            n := MonitorGetPrimary()
            Loop MonitorGetCount() {
                MonitorGet(A_Index, &ml, &mt, &mr, &mb)
                if (x >= ml && x < mr && y >= mt && y < mb) {
                    n := A_Index
                    break
                }
            }
        }
        if UiDisplay.Cache.Has(n) {
            c := UiDisplay.Cache[n]
            if (A_TickCount - c.at < UiDisplay.TtlMs)
                return c.hz
        }
        hz := UiDisplay._Query(n)
        UiDisplay.Cache[n] := {hz: hz, at: A_TickCount}
        return hz
    }

    static _Query(n) {
        hz := 0
        try {
            ; DEVMODEW: dmSize @68, dmDisplayFrequency @184, размер 220
            dm := Buffer(220, 0)
            NumPut("UShort", 220, dm, 68)
            if DllCall("EnumDisplaySettingsW", "Str", MonitorGetName(n), "Int", -1, "Ptr", dm, "Int")
                hz := NumGet(dm, 184, "UInt")
        }
        if (hz <= 1) {
            ; запасной путь: основной монитор (VREFRESH = 116)
            try {
                dc := DllCall("GetDC", "Ptr", 0, "Ptr")
                hz := DllCall("GetDeviceCaps", "Ptr", dc, "Int", 116, "Int")
                DllCall("ReleaseDC", "Ptr", 0, "Ptr", dc, "Int")
            }
        }
        return (hz > 1) ? hz : 60     ; 0/1 = «по умолчанию у железа»
    }
}

; ============================================================================
;  Toast — плавные подсказки
;  Show(text, id, ms, x, y, kind)  простой текст (id — слот, как индекс ToolTip)
;  Menu(id, title, rows, footer, ms, kind, x, y)   rows = [[клавиша, текст], ...]
;  Rich(id, rows, ms, kind, x, y)   rows = [{t:"title"|"text"|"dim"|"kv"|"key"|"foot", ...}]
;  Hide(id) / HideAll()
;  x, y — точка привязки (по умолчанию курсор); окно ставится рядом и не
;  выходит за экран. ms — сколько держать до затухания (0 = пока не скроют).
;  Без x, y подсказка едет за курсором. Кадры — с частотой монитора.
;  Настройки [Settings]:
;    UiTipsFollow   = 1    ехать за курсором (0 — стоять, где появилась)
;    UiTipsFollowMs = 40   сглаживание, мс (0 — без сглаживания, «прилипает»)
;    UiTipsFps      = 0    кадров в секунду (0 — частота монитора)
; ============================================================================
class Toast {
    static Items := Map()
    static TickFn := 0
    static Running := false
    static EnabledCache := -1
    static FadeInMs := 140
    static FadeOutMs := 260
    static FollowCache := -1        ; UiTipsFollow
    static FollowMsCache := -1      ; UiTipsFollowMs
    static FpsCache := -1           ; UiTipsFps
    static HiRes := false           ; включён ли timeBeginPeriod(1)
    static Interval := 0            ; текущий период таймера

    static Enabled() {
        if (Toast.EnabledCache == -1) {
            v := "1"
            try v := Trim(IniFile.GetValue("Settings", "UiTips", "1"))
            Toast.EnabledCache := (v != "0") ? 1 : 0
        }
        return Toast.EnabledCache == 1
    }

    static Show(text, id := 0, ms := 0, x := "", y := "", kind := "") {
        text := String(text)
        if (kind == "")
            kind := Toast._InferKind(text)
        rows := []
        for line in StrSplit(text, "`n", "`r")
            rows.Push({t: "text", text: line})
        Toast.Rich(id, rows, ms, kind, x, y)
    }

    static Menu(id, title, rows, footer := "", ms := 0, kind := "info", x := "", y := "") {
        list := [{t: "title", text: title}]
        for r in rows
            list.Push({t: "key", key: r[1], text: r[2]})
        if (footer != "")
            list.Push({t: "foot", text: footer})
        Toast.Rich(id, list, ms, kind, x, y)
    }

    static Rich(id, rows, ms := 0, kind := "info", x := "", y := "") {
        Critical
        try {
            if !Toast.Enabled() || !UiGdip.Ensure()
                throw Error("UI-подсказки отключены")
            Toast._Present(id, rows, ms, kind, x, y)
        } catch as e {
            if (e.Message != "UI-подсказки отключены" && IsSet(Logger))
                Logger.Once("Toast", e.Message " (" e.What ", строка " e.Line ")")
            Toast._Fallback(id, rows, ms)
        }
    }

    static Hide(id := 0) {
        Critical
        if Toast.Items.Has(id) {
            it := Toast.Items[id]
            it.target := 0
            it.until := 0
            Toast._Kick()
        } else {
            try ToolTip(, , , Toast._LegacyId(id))
        }
    }

    static HideAll() {
        for id, it in Toast.Items {
            it.target := 0
            it.until := 0
        }
        Toast._Kick()
    }

    ; ---------------------------------------------------------------- внутреннее
    static _InferKind(text) {
        if RegExMatch(text, "i)^(ошибка|не удалось|не найден|failed|error)")
            return "error"
        return "info"
    }

    static _LegacyId(id) {
        return (IsInteger(id) && id >= 1 && id <= 20) ? id : 1
    }

    static _Fallback(id, rows, ms) {
        txt := ""
        for r in rows {
            if (r.t == "kv")
                line := r.k ": " r.v
            else if (r.t == "key")
                line := r.key " - " r.text
            else
                line := r.text
            txt .= (txt == "" ? "" : "`n") line
        }
        lid := Toast._LegacyId(id)
        try ToolTip(txt, , , lid)
        if (ms > 0)
            SetTimer(() => ToolTip(, , , lid), -ms)
    }

    static _Present(id, rows, ms, kind, ax, ay) {
        if Toast.Items.Has(id) {
            it := Toast.Items[id]
        } else {
            it := {id: id, panel: UiPanel(), sig: "", w: 0, h: 0, a: 0, target: 0, until: 0
                , last: A_TickCount, visible: false, px: 0, py: 0, fx: 0.0, fy: 0.0, follow: false}
            Toast.Items[id] := it
        }

        sig := kind "|" Toast._Sig(rows)
        if (sig != it.sig) {
            lay := Toast._Layout(rows)
            it.panel.Fit(lay.w, lay.h)
            Toast._Draw(it.panel, lay, kind)
            it.sig := sig
            it.w := lay.w
            it.h := lay.h
        }

        follow := (ax == "" || ay == "") && Toast._FollowOn()
        pos := Toast._Place(it.w, it.h, ax, ay)
        ; Уже видимая подсказка, которая едет за курсором, не прыгает при смене
        ; текста: дальше её доведёт _Tick. Новая — сразу на место.
        if (!it.visible || !follow || !it.follow) {
            it.fx := pos.x + 0.0
            it.fy := pos.y + 0.0
        }
        it.follow := follow
        it.px := Round(it.fx)
        it.py := Round(it.fy)
        it.target := 255
        it.until := (ms > 0) ? A_TickCount + ms : 0
        it.last := A_TickCount

        if !it.visible {
            it.a := 0
            it.visible := true
        }
        Toast._Render(it)
        if !it.panel.Shown
            it.panel.ShowNA()
        Toast._Kick()
    }

    static _Sig(rows) {
        s := ""
        for r in rows {
            s .= r.t "~"
            if (r.t == "kv")
                s .= r.k "=" r.v
            else if (r.t == "key")
                s .= r.key "=" r.text
            else
                s .= r.text
            s .= "`n"
        }
        return s
    }

    static _Render(it) {
        S := UiTheme.Scale()
        off := (255 - it.a) / 255 * 8 * S
        it.panel.Present(it.px, Round(it.py + off), it.a)
    }

    static _Kick() {
        if (Toast.TickFn == 0)
            Toast.TickFn := ObjBindMethod(Toast, "_Tick")
        Toast.Running := true
        Toast._SetRate(true)
    }

    ; fast = true — кадровая частота (анимация, следование), false — 80 мс (ждём тайм-аут).
    static _SetRate(fast) {
        ms := fast ? Toast._FrameMs() : 80
        if (fast != Toast.HiRes) {
            ; Без этого таймер Windows тикает по ~15.6 мс, и 60 кадров/с превращаются в 32 или 64.
            try DllCall("winmm\" (fast ? "timeBeginPeriod" : "timeEndPeriod"), "UInt", 1, "UInt")
            Toast.HiRes := fast
        }
        if (ms != Toast.Interval) {
            SetTimer(Toast.TickFn, ms)
            Toast.Interval := ms
        }
    }

    static _Stop() {
        SetTimer(Toast.TickFn, 0)
        Toast.Interval := 0
        Toast.Running := false
        if Toast.HiRes {
            try DllCall("winmm\timeEndPeriod", "UInt", 1, "UInt")
            Toast.HiRes := false
        }
    }

    ; Период кадра, мс: UiTipsFps или частота монитора под курсором.
    ; Таймеры Windows не бывают чаще ~10 мс, поэтому выше ~100 кадров/с не выйдет.
    static _FrameMs() {
        if (Toast.FpsCache == -1) {
            v := "0"
            try v := Trim(IniFile.GetValue("Settings", "UiTipsFps", "0"))
            Toast.FpsCache := IsNumber(v) ? Max(0, Integer(v)) : 0
        }
        hz := Toast.FpsCache
        if (hz <= 0)
            hz := UiDisplay.RefreshHzAtCursor()
        hz := Max(20, Min(hz, 360))
        return Max(1, Round(1000 / hz))
    }

    static _FollowOn() {
        if (Toast.FollowCache == -1) {
            v := "1"
            try v := Trim(IniFile.GetValue("Settings", "UiTipsFollow", "1"))
            Toast.FollowCache := (v != "0") ? 1 : 0
        }
        return Toast.FollowCache == 1
    }

    static _FollowMs() {
        if (Toast.FollowMsCache == -1) {
            v := "40"
            try v := Trim(IniFile.GetValue("Settings", "UiTipsFollowMs", "40"))
            Toast.FollowMsCache := IsNumber(v) ? Max(0, Integer(v)) : 40
        }
        return Toast.FollowMsCache
    }

    ; Довести позицию подсказки до места у курсора. Сглаживание зависит от
    ; реального времени между кадрами (dt), а не от их числа: скорость одна
    ; и та же при 60 и при 144 Гц. Возвращает true, если окно сдвинулось.
    static _Follow(it, dt) {
        pos := Toast._Place(it.w, it.h, "", "")
        tau := Toast._FollowMs()
        k := (tau <= 0) ? 1.0 : 1.0 - Exp(-dt / tau)
        it.fx += (pos.x - it.fx) * k
        it.fy += (pos.y - it.fy) * k
        if (Abs(pos.x - it.fx) < 0.5)
            it.fx := pos.x + 0.0
        if (Abs(pos.y - it.fy) < 0.5)
            it.fy := pos.y + 0.0
        nx := Round(it.fx)
        ny := Round(it.fy)
        if (nx == it.px && ny == it.py)
            return false
        it.px := nx
        it.py := ny
        return true
    }

    static _Tick() {
        Critical
        now := A_TickCount
        busy := false
        timed := false
        try {
            for id, it in Toast.Items {
                if !it.visible
                    continue
                dt := Max(0, now - it.last)
                it.last := now
                if (it.until > 0 && now >= it.until) {
                    it.target := 0
                    it.until := 0
                }
                moved := it.follow ? Toast._Follow(it, dt) : false
                if (it.a != it.target) {
                    if (it.target > it.a)
                        it.a := Min(it.target, it.a + 255 * dt / Toast.FadeInMs)
                    else
                        it.a := Max(0, it.a - 255 * dt / Toast.FadeOutMs)
                    if (it.a <= 0 && it.target == 0) {
                        it.panel.Hide()
                        it.visible := false
                        continue
                    }
                    Toast._Render(it)
                } else if moved {
                    it.panel.Move(it.px, it.py)
                }
                if (it.a != it.target || it.follow)
                    busy := true
                if (it.until > 0)
                    timed := true
            }
        } catch as e {
            if IsSet(Logger)
                Logger.Once("Toast", "Tick: " e.Message)
        }
        if busy {
            Toast._SetRate(true)
            return
        }
        if timed {
            Toast._SetRate(false)
            return
        }
        Toast._Stop()
    }

    static _Place(w, h, ax, ay) {
        S := UiTheme.Scale()
        if (ax == "" || ay == "") {
            pt := Buffer(8, 0)
            DllCall("GetCursorPos", "Ptr", pt)
            ax := NumGet(pt, 0, "Int")
            ay := NumGet(pt, 4, "Int")
        }
        l := 0, t := 0, r := A_ScreenWidth, b := A_ScreenHeight
        try {
            n := MonitorGetPrimary()
            Loop MonitorGetCount() {
                MonitorGet(A_Index, &ml, &mt, &mr, &mb)
                if (ax >= ml && ax < mr && ay >= mt && ay < mb) {
                    n := A_Index
                    break
                }
            }
            MonitorGet(n, &l, &t, &r, &b)
        }
        x := ax + 16 * S
        y := ay + 22 * S
        if (x + w > r)
            x := ax - w - 12 * S
        if (y + h > b)
            y := ay - h - 12 * S
        x := Max(l, Min(x, r - w))
        y := Max(t, Min(y, b - h))
        return {x: Round(x), y: Round(y)}
    }

    static _Wrap(str, font, maxW) {
        out := []
        for para in StrSplit(str, "`n", "`r") {
            w := UiGdip.Measure(para, font, &h)
            if (para == "" || w <= maxW) {
                out.Push(para)
                continue
            }
            cur := ""
            for word in StrSplit(para, " ") {
                cand := (cur == "") ? word : cur " " word
                if (UiGdip.Measure(cand, font, &h) <= maxW) {
                    cur := cand
                    continue
                }
                if (cur != "")
                    out.Push(cur)
                cur := word
                ; слово длиннее строки — режем по символам
                while (StrLen(cur) > 1 && UiGdip.Measure(cur, font, &h) > maxW) {
                    k := StrLen(cur) - 1
                    while (k > 1 && UiGdip.Measure(SubStr(cur, 1, k), font, &h) > maxW)
                        k--
                    out.Push(SubStr(cur, 1, k))
                    cur := SubStr(cur, k + 1)
                }
            }
            if (cur != "")
                out.Push(cur)
        }
        if (out.Length > 14) {
            out.RemoveAt(15, out.Length - 14)
            out[14] := out[14] " …"
        }
        return out
    }

    static _Layout(rows) {
        S := UiTheme.Scale()
        fUi := UiGdip.Font(UiTheme.FontUi, 14 * S, false)
        fB := UiGdip.Font(UiTheme.FontUi, 14 * S, true)
        fSm := UiGdip.Font(UiTheme.FontUi, 12 * S, false)
        fMono := UiGdip.Font(UiTheme.FontMono, 13 * S, false)
        fKey := UiGdip.Font(UiTheme.FontMono, 13 * S, true)

        x0 := 24 * S
        padR := 18 * S
        padY := 11 * S
        gapY := 3 * S
        maxContent := 540 * S

        kvW := 0
        keyW := 0
        for r in rows {
            if (r.t == "kv")
                kvW := Max(kvW, UiGdip.Measure(r.k, fUi, &h))
            else if (r.t == "key")
                keyW := Max(keyW, UiGdip.Measure(r.key, fKey, &h))
        }
        kvW := (kvW > 0) ? kvW + 12 * S : 0
        keyW := (keyW > 0) ? Max(keyW + 14 * S, 26 * S) : 0

        items := []
        y := padY
        contentR := 0

        for r in rows {
            switch r.t {
                case "kv":
                    lh := UiGdip.LineHeight(fMono)
                    lines := Toast._Wrap(r.v, fMono, maxContent - kvW)
                    items.Push({t: "text", text: r.k, x: x0, y: y, font: fUi, col: UiTheme.Dim})
                    for ln in lines {
                        w := UiGdip.Measure(ln, fMono, &h)
                        items.Push({t: "text", text: ln, x: x0 + kvW, y: y, font: fMono, col: UiTheme.Text})
                        contentR := Max(contentR, x0 + kvW + w)
                        y += lh
                    }
                    contentR := Max(contentR, x0 + kvW)
                    y += gapY
                case "key":
                    lh := UiGdip.LineHeight(fUi)
                    chipH := lh + 4 * S
                    kw := UiGdip.Measure(r.key, fKey, &h)
                    items.Push({t: "chip", text: r.key, x: x0, y: y, w: keyW, h: chipH, tw: kw, font: fKey})
                    lw := UiGdip.Measure(r.text, fUi, &h)
                    items.Push({t: "text", text: r.text, x: x0 + keyW + 10 * S, y: y + 2 * S, font: fUi, col: UiTheme.Text})
                    contentR := Max(contentR, x0 + keyW + 10 * S + lw)
                    y += chipH + gapY + 2 * S
                case "foot":
                    y += 3 * S
                    items.Push({t: "sep", x: x0, y: y})
                    y += 6 * S
                    lh := UiGdip.LineHeight(fSm)
                    for ln in Toast._Wrap(r.text, fSm, maxContent) {
                        w := UiGdip.Measure(ln, fSm, &h)
                        items.Push({t: "text", text: ln, x: x0, y: y, font: fSm, col: UiTheme.Dim})
                        contentR := Max(contentR, x0 + w)
                        y += lh
                    }
                    y += gapY
                default:
                    font := (r.t == "title") ? fB : fUi
                    col := (r.t == "dim") ? UiTheme.Dim : UiTheme.Text
                    if r.HasProp("col")
                        col := r.col
                    lh := UiGdip.LineHeight(font)
                    for ln in Toast._Wrap(r.text, font, maxContent) {
                        w := UiGdip.Measure(ln, font, &h)
                        items.Push({t: "text", text: ln, x: x0, y: y, font: font, col: col})
                        contentR := Max(contentR, x0 + w)
                        y += lh
                    }
                    y += gapY + ((r.t == "title") ? 3 * S : 0)
            }
        }

        w := Max(contentR + padR, 140 * S)
        h := y - gapY + padY
        for it in items {
            if (it.t == "sep")
                it.w := w - it.x - padR
        }
        return {w: Ceil(w), h: Ceil(h), items: items}
    }

    static _Draw(panel, lay, kind) {
        S := UiTheme.Scale()
        g := panel.G
        w := lay.w
        h := lay.h
        panel.Clear()
        r := 10 * S
        UiGdip.FillRR(g, 0.5, 0.5, w - 1, h - 1, r, UiTheme.Argb(UiTheme.Bg, 226))
        UiGdip.StrokeRR(g, 0.5, 0.5, w - 1, h - 1, r, UiTheme.Argb(UiTheme.Border, 255), 1.3)
        UiGdip.FillRR(g, 10 * S, 9 * S, 3 * S, h - 18 * S, 1.5 * S, UiTheme.Argb(UiTheme.KindColor(kind), 255))
        for it in lay.items {
            switch it.t {
                case "text":
                    UiGdip.Text(g, it.text, it.x, it.y, it.font, UiTheme.Argb(it.col, 255))
                case "chip":
                    UiGdip.FillRR(g, it.x, it.y, it.w, it.h, 5 * S, UiTheme.Argb(UiTheme.Bg2, 255))
                    UiGdip.StrokeRR(g, it.x + 0.5, it.y + 0.5, it.w - 1, it.h - 1, 5 * S, UiTheme.Argb(UiTheme.Border, 255), 1)
                    th := UiGdip.LineHeight(it.font)
                    UiGdip.Text(g, it.text, it.x + (it.w - it.tw) / 2, it.y + (it.h - th) / 2, it.font, UiTheme.Argb(UiTheme.Core, 255))
                case "sep":
                    UiGdip.FillRect(g, it.x, it.y, it.w, 1, UiTheme.Argb(UiTheme.Border, 200))
            }
        }
    }
}

; ============================================================================
;  UiDialog — тёмные диалоги (вместо MsgBox и окон подтверждения)
;
;  UiDialog.MsgBox(text, title, опции_как_у_MsgBox)   -> "OK"
;  UiDialog.Show({title, text, kind, width, fields:[{label,value,mono}],
;                 checkbox:{text,checked}, buttons:[{id,text,primary}], cancel})
;       -> {button: id, checked: bool}
; ============================================================================
class UiDialog {
    static MsgBox(text, title := "MouseMacros", opt := "") {
        kind := "info"
        if IsInteger(opt) {
            ic := opt & 0xF0
            kind := (ic == 16) ? "error" : (ic == 48) ? "warn" : "info"
        } else if InStr(opt, "Iconx") {
            kind := "error"
        } else if InStr(opt, "Icon!") {
            kind := "warn"
        }
        UiDialog.Show({title: title, text: text, kind: kind
            , buttons: [{id: "ok", text: "OK", primary: true}], cancel: "ok"})
        return "OK"
    }

    static Show(spec) {
        try {
            return UiDialog._Build(spec)
        } catch as e {
            if IsSet(Logger)
                Logger.Error("UiDialog", e.Message " (" e.What ", строка " e.Line ")")
        }
        ; запасной вариант — штатный MsgBox
        txt := spec.HasProp("text") ? spec.text : ""
        if spec.HasProp("fields") {
            for f in spec.fields
                txt .= "`n" f.label ": " f.value
        }
        ttl := spec.HasProp("title") ? spec.title : "MouseMacros"
        btns := spec.HasProp("buttons") ? spec.buttons : []
        if (btns.Length >= 2) {
            ans := MsgBox(txt, ttl, "YesNo Icon!")
            return {button: (ans == "Yes") ? btns[1].id : btns[2].id, checked: false}
        }
        MsgBox(txt, ttl)
        return {button: (btns.Length ? btns[1].id : "ok"), checked: false}
    }

    static _Build(spec) {
        S := UiTheme.Scale()
        W := Round((spec.HasProp("width") ? spec.width : 460) * S)
        pad := Round(20 * S)
        kind := spec.HasProp("kind") ? spec.kind : "info"
        accent := UiTheme.KindColor(kind)
        title := spec.HasProp("title") ? spec.title : "MouseMacros"
        res := {button: "", checked: false}

        g := Gui("+AlwaysOnTop -Caption -DPIScale +ToolWindow", title)
        g.MarginX := 0
        g.MarginY := 0
        g.BackColor := UiTheme.Hex(UiTheme.Bg)
        hwnd := g.Hwnd

        stripeW := Round(4 * S)
        stripe := g.Add("Text", "x0 y0 w" stripeW " h10 Background" UiTheme.Hex(accent), "")
        x0 := pad + Round(6 * S)
        innerW := W - x0 - pad
        y := pad

        ; --- заголовок
        g.SetFont("s12 bold c" UiTheme.Hex(UiTheme.Text), UiTheme.FontUi)
        t := g.Add("Text", "x" x0 " y" y " w" innerW " BackgroundTrans", title)
        t.GetPos(, , , &th)
        y += th + Round(10 * S)

        ; --- основной текст
        if (spec.HasProp("text") && spec.text != "") {
            txt := spec.text
            lines := StrSplit(txt, "`n", "`r").Length
            if (StrLen(txt) > 900 || lines > 14) {
                g.SetFont("s9 c" UiTheme.Hex(UiTheme.Text), UiTheme.FontMono)
                eh := Round(250 * S)
                g.Add("Edit", "x" x0 " y" y " w" innerW " h" eh " Multi ReadOnly +VScroll -E0x200 -Border Background" UiTheme.Hex(UiTheme.Bg2), txt)
                y += eh + Round(12 * S)
            } else {
                g.SetFont("s10 c" UiTheme.Hex(0xD6D9E6), UiTheme.FontUi)
                b := g.Add("Text", "x" x0 " y" y " w" innerW " BackgroundTrans", txt)
                b.GetPos(, , , &bh)
                y += bh + Round(12 * S)
            }
        }

        ; --- поля «название: значение»
        if spec.HasProp("fields") {
            labW := Round(86 * S)
            for f in spec.fields {
                g.SetFont("s9 c" UiTheme.Hex(UiTheme.Dim), UiTheme.FontUi)
                g.Add("Text", "x" x0 " y" y " w" labW " BackgroundTrans", f.label)
                mono := f.HasProp("mono") && f.mono
                g.SetFont("s9 c" UiTheme.Hex(UiTheme.Text), mono ? UiTheme.FontMono : UiTheme.FontUi)
                v := g.Add("Text", "x" (x0 + labW) " y" y " w" (innerW - labW) " BackgroundTrans", f.value)
                v.GetPos(, , , &vh)
                y += Max(vh, Round(18 * S)) + Round(6 * S)
            }
            y += Round(4 * S)
        }

        ; --- чекбокс (рисуется как текст, переключается кликом/пробелом)
        st := {res: res, hwnd: hwnd, glyph: 0, onCol: UiTheme.Ok, offCol: UiTheme.Dim
            , hasCheck: false, btns: [], hover: "", def: "", cancel: "", g: g}
        if spec.HasProp("checkbox") {
            cb := spec.checkbox
            st.hasCheck := true
            res.checked := cb.HasProp("checked") && cb.checked
            g.SetFont("s13 c" UiTheme.Hex(res.checked ? st.onCol : st.offCol), "Segoe UI Symbol")
            glyph := g.Add("Text", "x" x0 " y" y " w" Round(26 * S) " h" Round(24 * S) " +0x100 BackgroundTrans", res.checked ? "☑" : "☐")
            g.SetFont("s10 c" UiTheme.Hex(UiTheme.Text), UiTheme.FontUi)
            lbl := g.Add("Text", "x" (x0 + Round(28 * S)) " y" (y + Round(2 * S)) " w" (innerW - Round(28 * S)) " +0x100 BackgroundTrans", cb.text)
            lbl.GetPos(, , , &lh)
            st.glyph := glyph
            glyph.OnEvent("Click", ObjBindMethod(UiDialog, "_Toggle", st))
            lbl.OnEvent("Click", ObjBindMethod(UiDialog, "_Toggle", st))
            y += Max(lh + Round(2 * S), Round(24 * S)) + Round(14 * S)
        }

        ; --- кнопки
        btnH := Round(34 * S)
        btnW := Round(116 * S)
        gap := Round(10 * S)
        buttons := spec.HasProp("buttons") ? spec.buttons : [{id: "ok", text: "OK", primary: true}]
        n := buttons.Length
        bx := W - pad - n * btnW - (n - 1) * gap
        st.cancel := spec.HasProp("cancel") ? spec.cancel : buttons[n].id
        for b in buttons {
            prim := b.HasProp("primary") && b.primary
            if (prim && st.def == "")
                st.def := b.id
            fill := prim ? UiTheme.Core : UiTheme.Bg2
            g.SetFont("s10 bold c" UiTheme.Hex(prim ? 0x101018 : UiTheme.Text), UiTheme.FontUi)
            c := g.Add("Text", "x" bx " y" y " w" btnW " h" btnH " +0x200 +Center +0x100 Background" UiTheme.Hex(fill), b.text)
            c.OnEvent("Click", ObjBindMethod(UiDialog, "_Finish", st, b.id))
            st.btns.Push({ctrl: c, id: b.id, fill: fill, hot: prim ? 0x8AD8FF : UiTheme.Bg3})
            bx += btnW + gap
        }
        if (st.def == "")
            st.def := buttons[1].id
        H := y + btnH + pad

        ; --- рамка и полоса слева
        stripe.Move(0, 0, stripeW, H)
        bc := UiTheme.Hex(UiTheme.Border)
        g.Add("Text", "x0 y0 w" W " h1 Background" bc, "")
        g.Add("Text", "x0 y" (H - 1) " w" W " h1 Background" bc, "")
        g.Add("Text", "x0 y0 w1 h" H " Background" bc, "")
        g.Add("Text", "x" (W - 1) " y0 w1 h" H " Background" bc, "")

        g.OnEvent("Close", ObjBindMethod(UiDialog, "_Finish", st, st.cancel))

        kd := ObjBindMethod(UiDialog, "_OnKey", st)
        mm := ObjBindMethod(UiDialog, "_OnMove", st)
        md := ObjBindMethod(UiDialog, "_OnDown", st)
        OnMessage(0x100, kd)
        OnMessage(0x200, mm)
        OnMessage(0x201, md)

        fade := {a: 0, hwnd: hwnd, fn: 0}
        fade.fn := ObjBindMethod(UiDialog, "_FadeTick", fade)
        try WinSetTransparent(0, "ahk_id " hwnd)
        g.Show("w" W " h" H " Center")
        UiDialog._Shape(hwnd, W, H, S)
        try DllCall("SetForegroundWindow", "Ptr", hwnd)
        SetTimer(fade.fn, 15)

        WinWaitClose("ahk_id " hwnd)

        SetTimer(fade.fn, 0)
        OnMessage(0x100, kd, 0)
        OnMessage(0x200, mm, 0)
        OnMessage(0x201, md, 0)
        return res
    }

    static _Finish(st, id, *) {
        if (st.res.button != "")
            return
        st.res.button := id
        try st.g.Destroy()
    }

    static _Toggle(st, *) {
        st.res.checked := !st.res.checked
        try {
            st.glyph.Text := st.res.checked ? "☑" : "☐"
            st.glyph.SetFont("c" UiTheme.Hex(st.res.checked ? st.onCol : st.offCol))
            st.glyph.Redraw()
        }
    }

    static _FadeTick(f) {
        f.a += 36
        if (f.a >= 255) {
            try WinSetTransparent("Off", "ahk_id " f.hwnd)
            SetTimer(f.fn, 0)
            return
        }
        try WinSetTransparent(f.a, "ahk_id " f.hwnd)
    }

    ; Клавиши: Enter — главная кнопка, Esc — отмена, Space — чекбокс.
    static _OnKey(st, wParam, lParam, msg, hwnd) {
        if (hwnd != st.hwnd && DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") != st.hwnd)
            return
        if (wParam == 27) {
            UiDialog._Finish(st, st.cancel)
            return 0
        }
        if (wParam == 13) {
            UiDialog._Finish(st, st.def)
            return 0
        }
        if (wParam == 32 && st.hasCheck && hwnd == st.hwnd) {
            UiDialog._Toggle(st)
            return 0
        }
    }

    ; Подсветка кнопок при наведении (по id кнопки).
    static _OnMove(st, wParam, lParam, msg, hwnd) {
        over := ""
        for b in st.btns {
            if (hwnd == b.ctrl.Hwnd) {
                over := b.id
                break
            }
        }
        if (over == st.hover)
            return
        for b in st.btns {
            if (b.id == st.hover)
                UiDialog._Paint(b, b.fill)
            if (b.id == over)
                UiDialog._Paint(b, b.hot)
        }
        st.hover := over
    }

    static _Paint(b, color) {
        try {
            b.ctrl.Opt("Background" UiTheme.Hex(color))
            b.ctrl.Redraw()
        }
    }

    ; Перетаскивание окна за фон.
    static _OnDown(st, wParam, lParam, msg, hwnd) {
        if (hwnd == st.hwnd) {
            PostMessage(0xA1, 2, 0, , "ahk_id " hwnd)
            return 0
        }
    }

    ; Скругление: Win11 — DWM, Win10 — регион окна.
    static _Shape(hwnd, W, H, S) {
        try {
            if (VerCompare(A_OSVersion, "10.0.22000") >= 0) {
                pref := Buffer(4, 0)
                NumPut("Int", 2, pref)
                DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "Int", 33, "Ptr", pref, "Int", 4, "Int")
                rgb := UiTheme.Border
                bgr := ((rgb & 0xFF) << 16) | (rgb & 0xFF00) | ((rgb >> 16) & 0xFF)
                col := Buffer(4, 0)
                NumPut("UInt", bgr, col)
                DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "Int", 34, "Ptr", col, "Int", 4, "Int")
            } else {
                rgn := DllCall("CreateRoundRectRgn", "Int", 0, "Int", 0, "Int", W + 1, "Int", H + 1
                    , "Int", Round(16 * S), "Int", Round(16 * S), "Ptr")
                DllCall("SetWindowRgn", "Ptr", hwnd, "Ptr", rgn, "Int", 1)
            }
        }
    }
}
