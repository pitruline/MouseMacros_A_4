; ============================================================================
;  GestureTrace.ahk
; ----------------------------------------------------------------------------
;  Визуальный след жеста + следы анимаций курсора.
;  Элементная модель: каждый штрих хранится как элемент со временем жизни.
;  Поддерживает: затухание прозрачности, затухание толщины, "жизнь после конца"
;  (afterlife), персистентность по группам, мостики между группами.
; ============================================================================
class GestureTrace {
    static GuiObj := 0
    static Hwnd := 0
    static MemDC := 0
    static HBitmap := 0
    static OldBitmap := 0
    static Bits := 0
    static Width := 0
    static Height := 0
    static OriginX := 0
    static OriginY := 0
    static GdipToken := 0
    static Graphics := 0
    static Pen := 0
    static LastX := 0
    static LastY := 0
    static LastWidth := 0
    static LastStepTick := 0
    static LastStepX := 0
    static LastStepY := 0
    static Initialized := false
    static Created := false
    static InitFailed := false

    ; --- элементная модель ---
    static Elements := []
    static GroupState := Map()
    static RenderTimerOn := false
    static _RenderCb := 0
    static AnimActive := false

    ; ========================================================================
    ;  ЖЕСТЫ (оригинальный интерфейс, совместимость)
    ; ========================================================================
    static Initialize(screenX, screenY) {
        if !GestureTrace._TraceEnabled()
            return
        if GestureTrace.InitFailed {
            GestureTrace.InitFailed := false
            GestureTrace._DestroyVisuals()
        }
        if GestureTrace.Created {
            ox := SysGet(76)
            oy := SysGet(77)
            w := SysGet(78)
            h := SysGet(79)
            needRecreate := false
            if (ox != GestureTrace.OriginX || oy != GestureTrace.OriginY || w != GestureTrace.Width || h != GestureTrace.Height) {
                needRecreate := true
            } else if (GestureTrace.GuiObj == 0 || GestureTrace.Hwnd == 0 || GestureTrace.MemDC == 0 || GestureTrace.Graphics == 0) {
                needRecreate := true
            } else if !DllCall("IsWindow", "Ptr", GestureTrace.Hwnd, "Int") {
                needRecreate := true
            }
            if needRecreate
                GestureTrace._DestroyVisuals()
        }
        try {
            if !GestureTrace.Created
                GestureTrace.Create()
            GestureTrace.CreatePen()
            GestureTrace.ClearBitmap()
            GestureTrace.Elements := []
            GestureTrace.GroupState := Map()
            GestureTrace.Show()
            GestureTrace.UpdateLayered()
            GestureTrace.LastX := screenX - GestureTrace.OriginX
            GestureTrace.LastY := screenY - GestureTrace.OriginY
            GestureTrace.LastStepX := GestureTrace.LastX
            GestureTrace.LastStepY := GestureTrace.LastY
            GestureTrace.LastStepTick := 0
            width := GestureTrace._GetWidth()
            if GestureTrace._GrowthEnabled()
                GestureTrace.LastWidth := Max(1, width * 0.1)
            else
                GestureTrace.LastWidth := width
            GestureTrace.Initialized := true
        } catch as e {
            GestureTrace.InitFailed := true
            try GestureTrace.Hide()
            if IsSet(Logger)
                Logger.Error("GestureTrace", "Initialize: " . e.Message)
        }
    }

    static UpdatePoint(screenX, screenY) {
        if !GestureTrace.Initialized || GestureTrace.InitFailed
            return
        if (GestureTrace.Graphics == 0)
            return
        try {
            x := screenX - GestureTrace.OriginX
            y := screenY - GestureTrace.OriginY
            if (x == GestureTrace.LastX && y == GestureTrace.LastY)
                return
            minTime := GestureTrace._ReadNumber("GestureTraceStepMs", 0)
            minDistance := GestureTrace._ReadNumber("GestureTraceMinDistance", 0)
            now := A_TickCount
            if (minTime > 0 && GestureTrace.LastStepTick != 0) {
                if (now - GestureTrace.LastStepTick < minTime)
                    return
            }
            if (minDistance > 0) {
                stepDistance := GestureTrace._Distance(GestureTrace.LastStepX, GestureTrace.LastStepY, x, y)
                if (stepDistance < minDistance)
                    return
            }
            GestureTrace.LastStepTick := now
            GestureTrace.LastStepX := x
            GestureTrace.LastStepY := y
            width := GestureTrace._GetWidth()
            currentWidth := width
            if GestureTrace._GrowthEnabled() && GestureTrace.LastWidth < width {
                dist := GestureTrace._Distance(GestureTrace.LastX, GestureTrace.LastY, x, y)
                growthDistance := width * 30
                currentWidth := Min(GestureTrace.LastWidth + dist / growthDistance * width, width)
            }
            if (currentWidth < 1)
                currentWidth := 1
            fadeLife := GestureTrace._ReadNumber("GestureTraceFadeLifetime", 0)
            wFade := GestureTrace._ReadNumber("GestureTraceWidthFadeTime", 0)
            GestureTrace._AddElement(GestureTrace.LastX, GestureTrace.LastY, x, y, GestureTrace._GetColorRGB(), currentWidth, GestureTrace._GetOpacity(), now, fadeLife, wFade, 0, false, 0)
            GestureTrace.LastX := x
            GestureTrace.LastY := y
            GestureTrace.LastWidth := currentWidth
            GestureTrace._EnsureRender()
        } catch as e {
            if IsSet(Logger)
                Logger.Once("GestureTrace", "UpdatePoint: " e.Message " (" e.What ", строка " e.Line ")")
            return
        }
    }

    ; Проверка при старте: создаём окно/GDI+ и сразу разрушаем, результат — в лог.
    static SelfTest() {
        if !GestureTrace._TraceEnabled() {
            Logger.Info("GestureTrace", "SelfTest пропущен: след отключён (GestureTrace=0)")
            return
        }
        try {
            GestureTrace.Create()
            Logger.Info("GestureTrace", "SelfTest OK: окно hwnd=" GestureTrace.Hwnd
                . ", " GestureTrace.Width "x" GestureTrace.Height
                . ", gdip token=" GestureTrace.GdipToken)
        } catch as e {
            Logger.Error("GestureTrace", "SelfTest FAIL: " e.Message " (" e.What ", строка " e.Line ")"
                . ", A_LastError=" A_LastError)
        }
        try GestureTrace._DestroyVisuals()
    }

    static Terminate() {
        GestureTrace._StopRender()
        if !GestureTrace.Initialized {
            try GestureTrace.Hide()
            return
        }
        try {
            GestureTrace.Elements := []
            GestureTrace.GroupState := Map()
            GestureTrace.AnimActive := false
            GestureTrace.ClearBitmap()
            GestureTrace.UpdateLayered()
            GestureTrace.Hide()
        }
        GestureTrace.Initialized := false
    }

    ; ========================================================================
    ;  АНИМАЦИИ: интерфейс
    ; ========================================================================
    static AnimBegin() {
        if !GestureTrace._TraceEnabled()
            return
        if GestureTrace.InitFailed {
            GestureTrace.InitFailed := false
            GestureTrace._DestroyVisuals()
        }
        try {
            if !GestureTrace.Created
                GestureTrace.Create()
            GestureTrace.ClearBitmap()
            GestureTrace.Elements := []
            GestureTrace.GroupState := Map()
            GestureTrace.AnimActive := true
            GestureTrace.Show()
            GestureTrace.UpdateLayered()
        } catch as e {
            if IsSet(Logger)
                Logger.Error("GestureTrace", "AnimBegin: " . e.Message)
        }
    }

    static AnimPoint(screenX, screenY, colorRGB, width, opacity, fadeLife, wFade, groupId, growth, stepMs, minDist, endFade := 0) {
        if !GestureTrace.Created || GestureTrace.Graphics == 0
            return
        try {
            x := screenX - GestureTrace.OriginX
            y := screenY - GestureTrace.OriginY
            st := GestureTrace._GetGroupState(groupId)
            now := A_TickCount
            if (st.lastTick != 0 && stepMs > 0) {
                if (now - st.lastTick < stepMs)
                    return
            }
            if (minDist > 0 && st.hasLast) {
                d := GestureTrace._Distance(st.lastX, st.lastY, x, y)
                if (d < minDist)
                    return
            }
            curW := width
            if growth {
                if (!st.hasLast) {
                    curW := Max(1, width * 0.1)
                } else if (st.lastWidth < width) {
                    d := GestureTrace._Distance(st.lastX, st.lastY, x, y)
                    growthDistance := width * 30
                    curW := Min(st.lastWidth + d / growthDistance * width, width)
                }
            }
            if (curW < 1)
                curW := 1
            if st.hasLast {
                GestureTrace._AddElement(st.lastX, st.lastY, x, y, colorRGB, curW, opacity, now, fadeLife, wFade, groupId, true, endFade)
            }
            GestureTrace._SetGroupState(groupId, x, y, now, curW)
            GestureTrace._EnsureRender()
        } catch as e {
            if IsSet(Logger)
                Logger.Once("GestureTrace", "AnimPoint: " e.Message " (" e.What ", строка " e.Line ")")
            return
        }
    }

    static AnimClearGroup(groupId) {
        newEls := []
        for el in GestureTrace.Elements {
            if (el.group != groupId)
                newEls.Push(el)
        }
        GestureTrace.Elements := newEls
        GestureTrace._EnsureRender()
    }

    static AnimBridgeGroup(fromGroupId, toGroupId) {
        if !GestureTrace.Created
            return
        if !GestureTrace.GroupState.Has(fromGroupId)
            return
        st := GestureTrace.GroupState[fromGroupId]
        if !st.hasLast
            return
        GestureTrace._SetGroupState(toGroupId, st.lastX, st.lastY, 0, st.lastWidth)
    }

    static AnimEnd(afterlifeMs := 0) {
        now := A_TickCount
        for el in GestureTrace.Elements {
            if el.isAnim
                el.fadeStart := now + afterlifeMs
        }
        GestureTrace.AnimActive := false
        GestureTrace._EnsureRender()
    }

    ; ========================================================================
    ;  ЭЛЕМЕНТЫ И РЕНДЕР
    ; ========================================================================
    static _AddElement(x1, y1, x2, y2, colorRGB, width, opacity, birth, fadeLife, wFade, group, isAnim, endFade) {
        GestureTrace.Elements.Push({
            x1: x1, y1: y1, x2: x2, y2: y2,
            color: colorRGB, width: width, opacity: opacity,
            birth: birth, fade: fadeLife, wfade: wFade,
            group: group, isAnim: isAnim, endFade: endFade, fadeStart: 0
        })
        if (GestureTrace.Elements.Length > 6000)
            GestureTrace.Elements := GestureTrace.Elements[-1, 6000]
    }

    static _GetRenderCb() {
        if !GestureTrace._RenderCb
            GestureTrace._RenderCb := ObjBindMethod(GestureTrace, "_RenderTick")
        return GestureTrace._RenderCb
    }

    static _EnsureRender() {
        if GestureTrace.RenderTimerOn
            return
        GestureTrace.RenderTimerOn := true
        SetTimer(GestureTrace._GetRenderCb(), 33)
        GestureTrace._RenderAll()
    }

    static _StopRender() {
        if GestureTrace.RenderTimerOn {
            SetTimer(GestureTrace._GetRenderCb(), 0)
            GestureTrace.RenderTimerOn := false
        }
    }

    static _RenderTick() {
        try {
            GestureTrace._RenderAll()
        }
        hasLive := (GestureTrace.Elements.Length > 0)
        if (!hasLive && !GestureTrace.AnimActive) {
            GestureTrace._StopRender()
            try GestureTrace.Hide()
        }
    }

    static _RenderAll() {
        if (GestureTrace.Graphics == 0 || GestureTrace.Bits == 0)
            return
        GestureTrace.ClearBitmap()
        ; SourceCopy: штрихи заменяют пиксели, а не складываются прозрачностью
        DllCall("gdiplus\GdipSetCompositingMode", "Ptr", GestureTrace.Graphics, "Int", 1, "Int")
        now := A_TickCount
        alive := []
        for el in GestureTrace.Elements {
            age := now - el.birth
            alpha := el.opacity
            w := el.width
            ok := true
            lf := el.fade
            wfv := el.wfade
            if (el.isAnim && el.fadeStart != 0) {
                ; Финальное затухание (конец анимации).
                ; Стартуем от ТЕКУЩИХ альфы/толщины с учётом уже
                ; отработавшего "хвоста кометы", чтобы не было скачка.
                ef := el.endFade
                elapsed := now - el.fadeStart
                ageAtStart := el.fadeStart - el.birth
                if (lf > 0) {
                    lfFactor := 1 - ageAtStart / lf
                    if (lfFactor < 0)
                        lfFactor := 0
                    alpha := alpha * lfFactor
                }
                if (wfv > 0) {
                    wfFactor := 1 - ageAtStart / wfv
                    if (wfFactor < 0)
                        wfFactor := 0
                    w := Max(1, w * wfFactor)
                }
                if (elapsed < 0) {
                    ; afterlife: держим текущие значения
                } else if (ef <= 0) {
                    ok := false
                } else {
                    fa := elapsed / ef
                    if (fa >= 1)
                        ok := false
                    else {
                        alpha := alpha * (1 - fa)
                        w := Max(1, w * (1 - fa))
                    }
                }
            } else {
                ; Обычное рисование: "хвост кометы" по времени жизни.
                if (lf > 0) {
                    if (age >= lf)
                        ok := false
                    else
                        alpha := alpha * (1 - age / lf)
                }
                if (wfv > 0 && ok) {
                    wfr := age / wfv
                    if (wfr >= 1)
                        w := 1
                    else
                        w := Max(1, w * (1 - wfr))
                }
            }
            if ok {
                GestureTrace._DrawElement(el, alpha, w)
                alive.Push(el)
            }
        }
        GestureTrace.Elements := alive
        DllCall("gdiplus\GdipSetCompositingMode", "Ptr", GestureTrace.Graphics, "Int", 0, "Int")
        GestureTrace.UpdateLayered()
    }

    static _DrawElement(el, alpha, width) {
        a := Integer(Max(0, Min(255, alpha)))
        if (a <= 0)
            return
        argb := (a << 24) | (el.color & 0xFFFFFF)
        pen := 0
        status := DllCall("gdiplus\GdipCreatePen1", "UInt", argb, "Float", width, "Int", 2, "Ptr*", &pen, "Int")
        if (status != 0 || pen == 0)
            return
        DllCall("gdiplus\GdipSetPenStartCap", "Ptr", pen, "Int", 2, "Int")
        DllCall("gdiplus\GdipSetPenEndCap", "Ptr", pen, "Int", 2, "Int")
        DllCall("gdiplus\GdipDrawLineI", "Ptr", GestureTrace.Graphics, "Ptr", pen, "Int", el.x1, "Int", el.y1, "Int", el.x2, "Int", el.y2, "Int")
        DllCall("gdiplus\GdipDeletePen", "Ptr", pen, "Int")
    }

    static _GetGroupState(groupId) {
        if !GestureTrace.GroupState.Has(groupId) {
            GestureTrace.GroupState[groupId] := {
                lastX: 0, lastY: 0, lastTick: 0, lastWidth: 1, hasLast: false
            }
        }
        return GestureTrace.GroupState[groupId]
    }

    static _SetGroupState(groupId, x, y, tick, width) {
        GestureTrace.GroupState[groupId] := {
            lastX: x, lastY: y, lastTick: tick, lastWidth: width, hasLast: true
        }
    }

    ; ========================================================================
    ;  ВИЗУАЛЬНАЯ ЧАСТЬ
    ; ========================================================================
    static EnsureGdiPlus() {
        if (GestureTrace.GdipToken != 0)
            return
        si := Buffer(32, 0)
        NumPut("UInt", 1, si, 0)
        token := 0
        status := DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", si, "Ptr", 0, "Int")
        if (status != 0 || token == 0)
            throw Error("GestureTrace: GdiplusStartup failed, status " . status)
        GestureTrace.GdipToken := token
    }

    static Create() {
        GestureTrace.OriginX := SysGet(76)
        GestureTrace.OriginY := SysGet(77)
        GestureTrace.Width := SysGet(78)
        GestureTrace.Height := SysGet(79)
        if (GestureTrace.Width <= 0 || GestureTrace.Height <= 0)
            throw Error("GestureTrace: пустой виртуальный экран")
        g := Gui("+LastFound +AlwaysOnTop -Caption +ToolWindow +Disabled +E0x080800A0")
        g.BackColor := 0x000000
        g.Show("x" GestureTrace.OriginX " y" GestureTrace.OriginY " w" GestureTrace.Width " h" GestureTrace.Height " Hide")
        GestureTrace.GuiObj := g
        GestureTrace.Hwnd := g.Hwnd
        if !GestureTrace.Hwnd
            throw Error("GestureTrace: не создан HWND окна")
        GestureTrace.EnsureGdiPlus()
        screenDC := DllCall("GetDC", "Ptr", 0, "Ptr")
        if !screenDC
            throw Error("GestureTrace: GetDC failed")
        GestureTrace.MemDC := DllCall("CreateCompatibleDC", "Ptr", screenDC, "Ptr")
        if !GestureTrace.MemDC {
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDC, "Int")
            throw Error("GestureTrace: CreateCompatibleDC failed")
        }
        bmi := Buffer(40, 0)
        NumPut("UInt", 40, bmi, 0)
        NumPut("Int", GestureTrace.Width, bmi, 4)
        NumPut("Int", -GestureTrace.Height, bmi, 8)
        NumPut("UShort", 1, bmi, 12)
        NumPut("UShort", 32, bmi, 14)
        NumPut("UInt", 0, bmi, 16)
        NumPut("UInt", 0, bmi, 20)
        NumPut("Int", 0, bmi, 24)
        NumPut("Int", 0, bmi, 28)
        NumPut("UInt", 0, bmi, 32)
        NumPut("UInt", 0, bmi, 36)
        bits := 0
        GestureTrace.HBitmap := DllCall("CreateDIBSection", "Ptr", GestureTrace.MemDC, "Ptr", bmi, "UInt", 0, "Ptr*", &bits, "Ptr", 0, "UInt", 0, "Ptr")
        if !GestureTrace.HBitmap {
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDC, "Int")
            throw Error("GestureTrace: CreateDIBSection failed")
        }
        GestureTrace.Bits := bits
        GestureTrace.OldBitmap := DllCall("SelectObject", "Ptr", GestureTrace.MemDC, "Ptr", GestureTrace.HBitmap, "Ptr")
        DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDC, "Int")
        graphics := 0
        status := DllCall("gdiplus\GdipCreateFromHDC", "Ptr", GestureTrace.MemDC, "Ptr*", &graphics, "Int")
        if (status != 0 || graphics == 0)
            throw Error("GestureTrace: GdipCreateFromHDC failed, status " . status)
        GestureTrace.Graphics := graphics
        DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", GestureTrace.Graphics, "UInt", 4, "Int")
        GestureTrace.Hide()
        GestureTrace.Created := true
    }

    static CreatePen() {
        if (GestureTrace.Pen != 0) {
            DllCall("gdiplus\GdipDeletePen", "Ptr", GestureTrace.Pen, "Int")
            GestureTrace.Pen := 0
        }
        rgb := GestureTrace._GetColorRGB()
        width := GestureTrace._GetWidth()
        if (width < 1)
            width := 4
        argb := (255 << 24) | rgb
        pen := 0
        status := DllCall("gdiplus\GdipCreatePen1", "UInt", argb, "Float", width, "Int", 2, "Ptr*", &pen, "Int")
        if (status != 0 || pen == 0)
            throw Error("GestureTrace: GdipCreatePen1 failed, status " . status)
        GestureTrace.Pen := pen
        DllCall("gdiplus\GdipSetPenStartCap", "Ptr", GestureTrace.Pen, "Int", 2, "Int")
        DllCall("gdiplus\GdipSetPenEndCap", "Ptr", GestureTrace.Pen, "Int", 2, "Int")
    }

    static ClearBitmap() {
        if (GestureTrace.Bits == 0)
            return
        size := GestureTrace.Width * GestureTrace.Height * 4
        DllCall("msvcrt\memset", "Ptr", GestureTrace.Bits, "Int", 0, "Ptr", size, "Ptr")
    }

    static UpdateLayered() {
        if (GestureTrace.Hwnd == 0 || GestureTrace.MemDC == 0)
            return
        ptDst := Buffer(8, 0)
        NumPut("Int", GestureTrace.OriginX, ptDst, 0)
        NumPut("Int", GestureTrace.OriginY, ptDst, 4)
        size := Buffer(8, 0)
        NumPut("Int", GestureTrace.Width, size, 0)
        NumPut("Int", GestureTrace.Height, size, 4)
        ptSrc := Buffer(8, 0)
        ; Прозрачность теперь в самих элементах (pen alpha), окно — полностью непрозрачное.
        blend := Buffer(4, 0)
        NumPut("UChar", 0, blend, 0)
        NumPut("UChar", 0, blend, 1)
        NumPut("UChar", 255, blend, 2)
        NumPut("UChar", 1, blend, 3)
        DllCall("UpdateLayeredWindow", "Ptr", GestureTrace.Hwnd, "Ptr", 0, "Ptr", ptDst, "Ptr", size, "Ptr", GestureTrace.MemDC, "Ptr", ptSrc, "UInt", 0, "Ptr", blend, "UInt", 2, "Int")
    }

    static Show() {
        if GestureTrace.GuiObj != 0 {
            try GestureTrace.GuiObj.Show("x" GestureTrace.OriginX " y" GestureTrace.OriginY " w" GestureTrace.Width " h" GestureTrace.Height " NoActivate")
            ; Показ не меняет место окна среди «поверх всех»: если после прошлого
            ; показа наверх поднялось другое такое окно (браузер на весь экран,
            ; чужой оверлей), след оказался бы под ним. Поднимаем явно, без активации.
            ; HWND_TOPMOST = -1; SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE = 0x13
            if GestureTrace.Hwnd
                try DllCall("SetWindowPos", "Ptr", GestureTrace.Hwnd, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0013, "Int")
        }
    }

    static Hide() {
        if GestureTrace.GuiObj != 0 {
            try GestureTrace.GuiObj.Hide()
        }
    }

    static _DestroyVisuals() {
        GestureTrace._StopRender()
        try {
            if (GestureTrace.Pen != 0)
                DllCall("gdiplus\GdipDeletePen", "Ptr", GestureTrace.Pen, "Int")
        }
        try {
            if (GestureTrace.Graphics != 0)
                DllCall("gdiplus\GdipDeleteGraphics", "Ptr", GestureTrace.Graphics, "Int")
        }
        try {
            if (GestureTrace.OldBitmap != 0 && GestureTrace.MemDC != 0)
                DllCall("SelectObject", "Ptr", GestureTrace.MemDC, "Ptr", GestureTrace.OldBitmap, "Ptr")
        }
        try {
            if (GestureTrace.HBitmap != 0)
                DllCall("DeleteObject", "Ptr", GestureTrace.HBitmap, "Ptr")
        }
        try {
            if (GestureTrace.MemDC != 0)
                DllCall("DeleteDC", "Ptr", GestureTrace.MemDC, "Ptr")
        }
        try {
            if (GestureTrace.GuiObj != 0)
                GestureTrace.GuiObj.Destroy()
        }
        GestureTrace.GuiObj := 0
        GestureTrace.Hwnd := 0
        GestureTrace.MemDC := 0
        GestureTrace.HBitmap := 0
        GestureTrace.OldBitmap := 0
        GestureTrace.Bits := 0
        GestureTrace.Graphics := 0
        GestureTrace.Pen := 0
        GestureTrace.Created := false
        GestureTrace.Initialized := false
        GestureTrace.Elements := []
        GestureTrace.GroupState := Map()
        GestureTrace.AnimActive := false
    }

    ; --------------------------------------------------------------------
    ; Настройки
    ; --------------------------------------------------------------------
    static _TraceEnabled() {
        enabled := 1
        try enabled := Config.Settings["GestureTrace"]
        if (enabled == 0 && IsSet(Logger))
            Logger.Once("GestureTrace", "след отключён настройкой GestureTrace=0")
        return (enabled != 0)
    }

    static _GrowthEnabled() {
        growth := 1
        try growth := Config.Settings["GestureTraceGrowth"]
        return (growth != 0)
    }

    static _GetWidth() {
        width := 10
        try width := Number(Config.Settings["GestureTraceWidth"])
        if (width < 1)
            width := 10
        return width
    }

    static _GetOpacity() {
        alpha := 204
        try alpha := Integer(Config.Settings["GestureTraceOpacity"])
        alpha := Max(0, Min(255, alpha))
        return alpha
    }

    static _GetColorRGB() {
        hex := ""
        try hex := Config.Settings["GestureTraceColor"]
        hex := StrReplace(hex, "#")
        if (StrLen(hex) >= 8)
            hex := SubStr(hex, 1, 6)
        if (StrLen(hex) < 6)
            hex := "0080FF"
        r := Integer("0x" SubStr(hex, 1, 2))
        g := Integer("0x" SubStr(hex, 3, 2))
        b := Integer("0x" SubStr(hex, 5, 2))
        return (r << 16) | (g << 8) | b
    }

    static _ReadNumber(key, fallback) {
        raw := Trim(IniFile.GetValue("Settings", key, ""))
        if (raw == "")
            return fallback
        if !RegExMatch(raw, "^-?\d+(\.\d+)?$")
            return fallback
        return Number(raw)
    }

    static _Distance(x1, y1, x2, y2) {
        return Sqrt((x2 - x1) ** 2 + (y2 - y1) ** 2)
    }
}