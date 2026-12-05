#Warn All, Off
; ============================================================================
;  CursorAnimation.ahk
;  Модуль анимации перемещения курсора + кисть + зажатие кнопки мыши по сегментам.
;  v7: профиль скорости, связь параметров модификаторов со скоростью,
;      продольная составляющая путевых модов, "Поступь" (stride), "Инерция" (inertia).
; ============================================================================

class CursorAnimator {

    static Animations := Map()
    static Loaded := false
    static Folder := ""
    static DefaultMs := 500
    static DefaultMsMin := 0
    static DefaultMsMax := 0
    static Fps := 60
    static QpcFreq := 0
    static PeakDispCache := Map()
    static PeakAlongDispCache := Map()

    ; ========================================================================
    ;  ЗАГРУЗКА И НАСТРОЙКИ
    ; ========================================================================
    static Load() {
        CursorAnimator.Folder := PathUtil.Resolve(Config.Settings["AnimFolder"])
        CursorAnimator.Folder := RTrim(CursorAnimator.Folder, "\")
        CursorAnimator.Fps := Config.Settings["AnimFps"]
        if (CursorAnimator.Fps < 1)
            CursorAnimator.Fps := 60
        rawDefault := Config.Settings["AnimDefaultMs"]
        CursorAnimator._ParseDefaultMs(rawDefault)
        CursorAnimator.Animations := Map()
        if !DirExist(CursorAnimator.Folder) {
            CursorAnimator._CheckDefaultAnim()
            return
        }
        Loop Files, CursorAnimator.Folder "\*.anim", "R" {
            try {
                content := FileRead(A_LoopFileFullPath, "UTF-8")
                data := Json.Parse(content)
                animName := StrLower(A_LoopFileName)
                animName := RegExReplace(animName, "i)\.anim$", "")
                CursorAnimator.Animations[animName] := data
                CursorAnimator._CachePeakDisp(animName, data)
            } catch as e {
                Logger.Error("CursorAnimator", "Ошибка загрузки '" A_LoopFileFullPath "': " e.Message)
            }
        }
        CursorAnimator.Loaded := true
        CursorAnimator._CheckDefaultAnim()
    }

    ; Имя анимации по умолчанию для Mouse() без Anim= (настройка AnimMouse) или "".
    static DefaultAnimName() {
        try return Config.Settings["AnimMouse"]
        return ""
    }

    static _CheckDefaultAnim() {
        name := CursorAnimator.DefaultAnimName()
        if (name != "" && !CursorAnimator.Animations.Has(StrLower(name)))
            Logger.Error("CursorAnimator", "AnimMouse = " name ": файл " name ".anim не найден в '" CursorAnimator.Folder "' - анимация по умолчанию не применяется")
    }

    static ReloadOne(animName) {
        lowName := StrLower(animName)
        filePath := CursorAnimator.Folder "\" animName ".anim"
        if !FileExist(filePath) {
            Logger.Error("CursorAnimator", "Файл не найден для ReloadOne: " filePath)
            return false
        }
        try {
            content := FileRead(filePath, "UTF-8")
            data := Json.Parse(content)
            CursorAnimator.Animations[lowName] := data
            CursorAnimator._CachePeakDisp(lowName, data)
            return true
        } catch as e {
            Logger.Error("CursorAnimator", "ReloadOne ошибка '" filePath "': " e.Message)
            return false
        }
    }

    static _CachePeakDisp(lowName, data) {
        smoothing := CursorAnimator._GetInt(data, "smoothing", 64)
        pathPts := CursorAnimator._ExtractCurvePoints(data, "path_curve")
        if (pathPts.Length < 2) {
            CursorAnimator.PeakDispCache[lowName] := 0
            CursorAnimator.PeakAlongDispCache[lowName] := 0
            return
        }
        pathEval := CursorAnimator._EvaluateCurve(pathPts, smoothing * 2)
        pathTable := CursorAnimator._BuildArcLengthTable(pathEval)
        peak := 0
        peakAlong := 0
        samples := 200
        Loop samples + 1 {
            u := (A_Index - 1) / samples
            pt := CursorAnimator._PathPointAt(pathTable, u)
            d := Abs(pt.y)
            if (d > peak)
                peak := d
            dAlong := Abs(pt.x - u)
            if (dAlong > peakAlong)
                peakAlong := dAlong
        }
        CursorAnimator.PeakDispCache[lowName] := peak
        CursorAnimator.PeakAlongDispCache[lowName] := peakAlong
    }

    static _ParseDefaultMs(raw) {
        raw := Trim(String(raw))
        if RegExMatch(raw, "^(\d+)\s*-\s*(\d+)$", &m) {
            CursorAnimator.DefaultMsMin := Integer(m[1])
            CursorAnimator.DefaultMsMax := Integer(m[2])
            CursorAnimator.DefaultMs := 0
        } else if IsInteger(raw) {
            CursorAnimator.DefaultMs := Integer(raw)
            CursorAnimator.DefaultMsMin := 0
            CursorAnimator.DefaultMsMax := 0
        } else {
            CursorAnimator.DefaultMs := 500
            CursorAnimator.DefaultMsMin := 0
            CursorAnimator.DefaultMsMax := 0
        }
    }

    static GetDefaultDuration() {
        if (CursorAnimator.DefaultMsMin > 0 && CursorAnimator.DefaultMsMax >= CursorAnimator.DefaultMsMin)
            return Random(CursorAnimator.DefaultMsMin, CursorAnimator.DefaultMsMax)
        return CursorAnimator.DefaultMs
    }

    ; ========================================================================
    ;  КИСТЬ: ЧТЕНИЕ ДАННЫХ
    ; ========================================================================
    static _ExtractBrush(data) {
        brush := {enabled: false, stops: [], ranges: []}
        if !IsObject(data)
            return brush
        if !CursorAnimator._GetBool(data, "brush_mode", false)
            return brush
        if !data.Has("brush_stops") || !data.Has("brush_ranges")
            return brush
        rawStops := data["brush_stops"]
        rawRanges := data["brush_ranges"]
        if !IsObject(rawStops) || !IsObject(rawRanges)
            return brush
        anyEnabled := false
        stops := []
        for s in rawStops {
            if !IsObject(s)
                continue
            stops.Push({
                u: CursorAnimator._GetFloat(s, "u", 0),
                color: CursorAnimator._ParseColor(CursorAnimator._GetStr(s, "color", "#ffffff")),
                width: CursorAnimator._GetFloat(s, "width", 10),
                opacity: CursorAnimator._GetInt(s, "opacity", 200)
            })
        }
        ranges := []
        for r in rawRanges {
            if !IsObject(r)
                continue
            en := CursorAnimator._GetBool(r, "enabled", false)
            if en
                anyEnabled := true
            ranges.Push({
                u0: CursorAnimator._GetFloat(r, "u0", 0),
                u1: CursorAnimator._GetFloat(r, "u1", 1),
                enabled: en,
                persist: CursorAnimator._GetBool(r, "persist", true),
                fadeLife: CursorAnimator._GetInt(r, "fade_lifetime", 0),
                wFade: CursorAnimator._GetInt(r, "width_fade_time", 0),
                stepMs: CursorAnimator._GetInt(r, "step_ms", 0),
                minDist: CursorAnimator._GetFloat(r, "min_distance", 0),
                growth: CursorAnimator._GetBool(r, "growth", true),
                endFade: CursorAnimator._GetInt(r, "end_fade_ms", 0)
            })
        }
        brush.enabled := anyEnabled && (stops.Length > 0) && (ranges.Length > 0)
        brush.stops := stops
        brush.ranges := ranges
        return brush
    }

    static _ExtractHoldRanges(data) {
        if !IsObject(data) || !data.Has("hold_ranges")
            return []
        raw := data["hold_ranges"]
        if !IsObject(raw)
            return []
        ranges := []
        for r in raw {
            if IsObject(r)
                ranges.Push({u0: CursorAnimator._GetFloat(r, "u0", 0), u1: CursorAnimator._GetFloat(r, "u1", 1)})
        }
        return ranges
    }

    static _IsHoldAt(holdRanges, u) {
        for r in holdRanges {
            if (u >= r.u0 && u <= r.u1)
                return true
        }
        return false
    }

    static _ParseColor(hex) {
        hex := StrReplace(hex, "#")
        if (StrLen(hex) >= 8)
            hex := SubStr(hex, 1, 6)
        if (StrLen(hex) < 6)
            hex := "ffffff"
        r := Integer("0x" SubStr(hex, 1, 2))
        g := Integer("0x" SubStr(hex, 3, 2))
        b := Integer("0x" SubStr(hex, 5, 2))
        return (r << 16) | (g << 8) | b
    }

    static _BrushRangeAt(brush, u) {
        idx := -1
        rng := ""
        for i, r in brush.ranges {
            if (u >= r.u0 && u <= r.u1) {
                idx := i
                rng := r
                break
            }
        }
        if (idx == -1 && brush.ranges.Length > 0) {
            idx := brush.ranges.Length
            rng := brush.ranges[idx]
        }
        return {idx: idx, rng: rng}
    }

    static _BrushStyleAt(brush, u) {
        stops := brush.stops
        if (stops.Length == 0)
            return ""
        if (u <= stops[1].u)
            return stops[1]
        if (u >= stops[stops.Length].u)
            return stops[stops.Length]
        Loop stops.Length - 1 {
            i := A_Index
            a := stops[i]
            b := stops[i + 1]
            if (u >= a.u && u <= b.u) {
                span := b.u - a.u
                t := (span <= 0.000001) ? 0 : (u - a.u) / span
                ar := (a.color >> 16) & 0xFF
                ag := (a.color >> 8) & 0xFF
                ab := a.color & 0xFF
                br := (b.color >> 16) & 0xFF
                bg := (b.color >> 8) & 0xFF
                bb := b.color & 0xFF
                r := Round(ar + (br - ar) * t)
                g := Round(ag + (bg - ag) * t)
                bl := Round(ab + (bb - ab) * t)
                return {
                    u: u,
                    color: (r << 16) | (g << 8) | bl,
                    width: a.width + (b.width - a.width) * t,
                    opacity: Round(a.opacity + (b.opacity - a.opacity) * t)
                }
            }
        }
        return stops[stops.Length]
    }

    ; ========================================================================
    ;  ЗАЖАТИЕ КНОПКИ МЫШИ: утилиты
    ; ========================================================================
    static _NowMs() {
        c := 0
        DllCall("QueryPerformanceCounter", "Int64*", &c)
        if (CursorAnimator.QpcFreq == 0) {
            f := 0
            DllCall("QueryPerformanceFrequency", "Int64*", &f)
            CursorAnimator.QpcFreq := (f > 0) ? f : 1000
        }
        return c * 1000.0 / CursorAnimator.QpcFreq
    }

    static _ClickName(button) {
        m := Map("LButton", "left", "RButton", "right", "MButton", "middle", "XButton1", "x1", "XButton2", "x2")
        if m.Has(button)
            return m[button]
        return "left"
    }

    static _ClickBtn(clickName, state) {
        try {
            Click(clickName, 1, state)
        } catch {
            try Click(clickName " " state)
        }
    }

    ; ========================================================================
    ;  ГЛАВНЫЙ МЕТОД: АНИМАЦИЯ
    ;  Возвращает true, если анимация сама управляла кнопкой мыши (зажатие
    ;  по сегментам) — тогда MouseActions не делает свой down/up/click.
    ; ========================================================================
    static Animate(fromX, fromY, toX, toY, durationMs, animName, st := "", mouseButton := "") {
        if (durationMs < 16) {
            MouseMove(toX, toY, 0)
            return false
        }
        lowName := StrLower(animName)
        if !CursorAnimator.Animations.Has(lowName) {
            MouseMove(toX, toY, 0)
            return false
        }
        data := CursorAnimator.Animations[lowName]
        dx := toX - fromX
        dy := toY - fromY
        dist := Sqrt(dx * dx + dy * dy)
        if (dist < 1) {
            MouseMove(toX, toY, 0)
            return false
        }
        smoothing := CursorAnimator._GetInt(data, "smoothing", 64)
        hybridWeight := CursorAnimator._GetFloat(data, "hybrid_weight", 0.0)
        fixedDeviation := CursorAnimator._GetFloat(data, "fixed_deviation", 120.0)
        hybridWeightAlong := CursorAnimator._GetFloat(data, "hybrid_weight_along", 0.0)
        fixedDeviationAlong := CursorAnimator._GetFloat(data, "fixed_deviation_along", 120.0)
        pathPts := CursorAnimator._ExtractCurvePoints(data, "path_curve")
        speedPts := CursorAnimator._ExtractCurvePoints(data, "speed_curve")
        modifiers := CursorAnimator._ExtractModifiers(data)
        if (pathPts.Length < 2 || speedPts.Length < 2) {
            MouseMove(toX, toY, 0)
            return false
        }
        pathEval := CursorAnimator._EvaluateCurve(pathPts, smoothing * 2)
        speedEval := CursorAnimator._EvaluateCurve(speedPts, smoothing * 2)
        pathTable := CursorAnimator._BuildArcLengthTable(pathEval)
        speedTable := CursorAnimator._BuildSpeedTable(speedEval)
        peakDisp := CursorAnimator.PeakDispCache.Has(lowName) ? CursorAnimator.PeakDispCache[lowName] : 0
        peakAlongDisp := CursorAnimator.PeakAlongDispCache.Has(lowName) ? CursorAnimator.PeakAlongDispCache[lowName] : 0
        seed := CursorAnimator._GenerateSeed()

        frameCount := Max(2, Round(durationMs / (1000 / CursorAnimator.Fps)))

        ; --- v7: профиль скорости + таблица финального прогресса (Поступь) ---
        velTable := CursorAnimator._BuildVelocityTable(speedTable)
        velTable.maxCycles := frameCount * 0.4
        speedModsAll := CursorAnimator._FilterMods(modifiers, "speed")
        progTable := CursorAnimator._BuildProgressTable(speedTable, speedModsAll, velTable, seed)
        screenDiag := Sqrt(A_ScreenWidth * A_ScreenWidth + A_ScreenHeight * A_ScreenHeight)

        brush := CursorAnimator._ExtractBrush(data)
        brushActive := brush.enabled && IsObject(GestureTrace)
        holdRanges := CursorAnimator._ExtractHoldRanges(data)
        hasHold := (mouseButton != "") && (holdRanges.Length > 0)
        managedHold := hasHold
        afterlife := CursorAnimator._GetInt(data, "brush_afterlife_ms", 0)

        if brushActive
            GestureTrace.AnimBegin()

        frames := []
        Loop frameCount + 1 {
            t := (A_Index - 1) / frameCount
            pos := CursorAnimator._ComputePosition(
                t, fromX, fromY, toX, toY, dist,
                pathTable, speedTable, progTable, modifiers,
                hybridWeight, fixedDeviation, peakDisp,
                hybridWeightAlong, fixedDeviationAlong, peakAlongDisp, seed,
                velTable, screenDiag
            )
            frames.Push(pos)
        }
        stepMs := durationMs / frameCount
        oldCoordMode := A_CoordModeMouse
        CoordMode("Mouse", "Screen")
        DllCall("Winmm\timeBeginPeriod", "UInt", 1)
        lastRangeIdx := -1
        buttonDown := false
        clickName := hasHold ? CursorAnimator._ClickName(mouseButton) : ""
        t0 := CursorAnimator._NowMs()
        try {
            for i, pos in frames {
                if IsObject(st) {
                    try {
                        if st.forceStop {
                            if (buttonDown) {
                                CursorAnimator._ClickBtn(clickName, "up")
                                buttonDown := false
                            }
                            MouseMove(toX, toY, 0)
                            if brushActive
                                GestureTrace.AnimEnd(afterlife)
                            return managedHold
                        }
                    }
                }
                MouseMove(Round(pos.x), Round(pos.y), 0)
                ; --- зажатие кнопки мыши по сегментам ---
                if hasHold {
                    shouldHold := CursorAnimator._IsHoldAt(holdRanges, pos.u)
                    if (shouldHold && !buttonDown) {
                        CursorAnimator._ClickBtn(clickName, "down")
                        buttonDown := true
                    } else if (!shouldHold && buttonDown) {
                        CursorAnimator._ClickBtn(clickName, "up")
                        buttonDown := false
                    }
                }
                ; --- кисть ---
                if brushActive {
                    info := CursorAnimator._BrushRangeAt(brush, pos.u)
                    gi := info.idx
                    rng := info.rng
                    if (rng != "" && rng.enabled) {
                        if (gi != lastRangeIdx) {
                            if (lastRangeIdx != -1) {
                                prevRng := ""
                                if (lastRangeIdx >= 1 && lastRangeIdx <= brush.ranges.Length)
                                    prevRng := brush.ranges[lastRangeIdx]
                                if (prevRng != "" && !prevRng.persist)
                                    GestureTrace.AnimClearGroup(lastRangeIdx)
                                if (prevRng != "" && prevRng.enabled)
                                    GestureTrace.AnimBridgeGroup(lastRangeIdx, gi)
                            }
                            lastRangeIdx := gi
                        }
                        style := CursorAnimator._BrushStyleAt(brush, pos.u)
                        if (style != "") {
                            GestureTrace.AnimPoint(
                                Round(pos.x), Round(pos.y),
                                style.color, style.width, style.opacity,
                                rng.fadeLife, rng.wFade, gi,
                                rng.growth, rng.stepMs, rng.minDist, rng.endFade
                            )
                        }
                    } else {
                        lastRangeIdx := gi
                    }
                }
                ; кадры привязаны к часам: общая длительность = durationMs,
                ; ошибки Sleep и время MouseMove не накапливаются
                if (i < frames.Length) {
                    wait := t0 + i * stepMs - CursorAnimator._NowMs()
                    if (wait >= 1)
                        Sleep(Floor(wait))
                }
            }
        } finally {
            if (buttonDown) {
                CursorAnimator._ClickBtn(clickName, "up")
                buttonDown := false
            }
            DllCall("Winmm\timeEndPeriod", "UInt", 1)
            CoordMode("Mouse", oldCoordMode)
        }
        MouseMove(toX, toY, 0)
        if brushActive
            GestureTrace.AnimEnd(afterlife)
        return managedHold
    }

    ; ========================================================================
    ;  ВЫЧИСЛЕНИЕ ПОЗИЦИИ КАДРА (возвращает и u — позицию вдоль пути)
    ; ========================================================================
    static _ComputePosition(t, ax, ay, bx, by, dist, pathTable, speedTable, progTable, modifiers, hybridWeight, fixedDeviation, peakDisp, hybridWeightAlong, fixedDeviationAlong, peakAlongDisp, seed, vel, screenDiag) {
        t := CursorAnimator._Clamp01(t)
        ; финальный прогресс: Поступь (если есть) уже включена в progTable
        if IsObject(progTable) {
            u := CursorAnimator._SpeedAt(progTable, t)
        } else {
            u := CursorAnimator._SpeedAt(speedTable, t)
            speedMods := CursorAnimator._FilterMods(modifiers, "speed")
            if (speedMods.Length > 0)
                u := u + CursorAnimator._SpeedModAdjust(t, u, speedMods, seed, vel)
        }
        ; Концы пути закреплены: курсор стартует ровно в A и приходит ровно в B,
        ; что бы ни делали модификаторы и форма кривой скорости.
        if (t <= 0)
            u := 0
        else if (t >= 1)
            u := 1
        pt := CursorAnimator._PathPointAt(pathTable, u)
        alongFrac := pt.x
        perpFrac := pt.y
        pathMods := CursorAnimator._FilterMods(modifiers, "path")
        perpMod := 0
        alongMod := 0
        extraPx := 0
        if (pathMods.Length > 0) {
            offsets := CursorAnimator._PathModOffsets(u, pathMods, seed, vel, screenDiag)
            perpMod := offsets.perp
            alongMod := offsets.along
            extraPx := offsets.extraPx
        }
        ux := (bx - ax) / dist
        uy := (by - ay) / dist
        px := uy
        py := -ux
        wPerp := CursorAnimator._Clamp01(hybridWeight)
        if (wPerp <= 0) {
            effPerp := dist
        } else {
            if (peakDisp < 1e-6)
                fixedEffPerp := fixedDeviation
            else
                fixedEffPerp := fixedDeviation / peakDisp
            effPerp := CursorAnimator._Lerp(dist, fixedEffPerp, wPerp)
        }
        wAlong := CursorAnimator._Clamp01(hybridWeightAlong)
        if (wAlong <= 0) {
            effAlong := dist
        } else {
            if (peakAlongDisp < 1e-6)
                fixedEffAlong := fixedDeviationAlong
            else
                fixedEffAlong := fixedDeviationAlong / peakAlongDisp
            effAlong := CursorAnimator._Lerp(dist, fixedEffAlong, wAlong)
        }
        perpPos := (perpFrac + perpMod) * effPerp
        alongPos := u * dist + (alongFrac - u) * effAlong + alongMod * effAlong + extraPx
        if (wPerp > 0 && peakDisp < 1e-6)
            perpPos += wPerp * fixedDeviation * Sin(3.14159265 * CursorAnimator._Clamp01(u))
        return {
            x: ax + ux * alongPos + px * perpPos,
            y: ay + uy * alongPos + py * perpPos,
            u: u
        }
    }

    ; ========================================================================
    ;  КРИВЫЕ: ОЦЕНКА
    ; ========================================================================
    static _ExtractCurvePoints(data, key) {
        if !data.Has(key)
            return []
        curveData := data[key]
        if !IsObject(curveData) || !curveData.Has("points")
            return []
        rawPts := curveData["points"]
        if !IsObject(rawPts)
            return []
        pts := []
        for p in rawPts {
            if IsObject(p)
                pts.Push({
                    x: CursorAnimator._GetFloat(p, "x", 0),
                    y: CursorAnimator._GetFloat(p, "y", 0),
                    mode: CursorAnimator._GetStr(p, "mode", "corner"),
                    handle_in: CursorAnimator._GetHandle(p, "handle_in"),
                    handle_out: CursorAnimator._GetHandle(p, "handle_out")
                })
        }
        return pts
    }

    static _GetHandle(p, key) {
        if !p.Has(key)
            return ""
        h := p[key]
        if !IsObject(h) || h.Length < 2
            return ""
        return {x: Number(h[1]), y: Number(h[2])}
    }

    static _EvaluateCurve(pts, smoothing) {
        if (pts.Length < 2)
            return [{x: 0, y: 0}, {x: 1, y: 0}]
        result := []
        Loop pts.Length - 1 {
            i := A_Index
            p0 := pts[i]
            p1 := pts[i + 1]
            if (p0.mode == "corner" && p1.mode == "corner") {
                steps := Max(2, smoothing // Max(1, pts.Length - 1))
                Loop steps + 1 {
                    s := (A_Index - 1) / steps
                    result.Push({
                        x: p0.x + (p1.x - p0.x) * s,
                        y: p0.y + (p1.y - p0.y) * s
                    })
                }
            } else {
                hOut := p0.handle_out != "" ? p0.handle_out : {x: 0, y: 0}
                hIn := p1.handle_in != "" ? p1.handle_in : {x: 0, y: 0}
                c1x := p0.x + hOut.x
                c1y := p0.y + hOut.y
                c2x := p1.x + hIn.x
                c2y := p1.y + hIn.y
                steps := Max(4, smoothing)
                Loop steps + 1 {
                    s := (A_Index - 1) / steps
                    pos := CursorAnimator._CubicBezier(p0.x, p0.y, c1x, c1y, c2x, c2y, p1.x, p1.y, s)
                    result.Push(pos)
                }
            }
        }
        if (result.Length == 0)
            result := [{x: 0, y: 0}, {x: 1, y: 0}]
        return result
    }

    static _CubicBezier(p0x, p0y, c1x, c1y, c2x, c2y, p1x, p1y, t) {
        u := 1 - t
        u2 := u * u
        u3 := u2 * u
        t2 := t * t
        t3 := t2 * t
        return {
            x: u3 * p0x + 3 * u2 * t * c1x + 3 * u * t2 * c2x + t3 * p1x,
            y: u3 * p0y + 3 * u2 * t * c1y + 3 * u * t2 * c2y + t3 * p1y
        }
    }

    ; ========================================================================
    ;  ARC-LENGTH ТАБЛИЦА ДЛЯ PATH
    ; ========================================================================
    static _BuildArcLengthTable(evalPts) {
        if (evalPts.Length < 2)
            return {xs: [0, 1], ys: [0, 0], cum: [0, 1], total: 1}
        xs := []
        ys := []
        cum := [0]
        total := 0
        for i, p in evalPts {
            xs.Push(p.x)
            ys.Push(p.y)
            if (i > 1) {
                dx := p.x - evalPts[i - 1].x
                dy := p.y - evalPts[i - 1].y
                total += Sqrt(dx * dx + dy * dy)
                cum.Push(total)
            }
        }
        if (total < 1e-9)
            total := 1e-9
        return {xs: xs, ys: ys, cum: cum, total: total}
    }

    static _PathPointAt(table, u) {
        if (table.total < 1e-9)
            return {x: table.xs[1], y: table.ys[1]}
        target := u * table.total
        if (target <= 0) {
            if (table.xs.Length >= 2) {
                dx := table.xs[2] - table.xs[1]
                dy := table.ys[2] - table.ys[1]
                seg := Sqrt(dx * dx + dy * dy)
                if (seg > 1e-9)
                    return {x: table.xs[1] + dx / seg * target, y: table.ys[1] + dy / seg * target}
            }
            return {x: table.xs[1], y: table.ys[1]}
        }
        if (target >= table.total) {
            extra := target - table.total
            n := table.xs.Length
            if (n >= 2) {
                dx := table.xs[n] - table.xs[n - 1]
                dy := table.ys[n] - table.ys[n - 1]
                seg := Sqrt(dx * dx + dy * dy)
                if (seg > 1e-9)
                    return {x: table.xs[n] + dx / seg * extra, y: table.ys[n] + dy / seg * extra}
            }
            return {x: table.xs[n], y: table.ys[n]}
        }
        idx := CursorAnimator._BisectLeft(table.cum, target)
        if (idx <= 1)
            idx := 2
        if (idx > table.cum.Length)
            idx := table.cum.Length
        segLen := table.cum[idx] - table.cum[idx - 1]
        if (segLen < 1e-9)
            return {x: table.xs[idx], y: table.ys[idx]}
        t := (target - table.cum[idx - 1]) / segLen
        return {
            x: table.xs[idx - 1] + (table.xs[idx] - table.xs[idx - 1]) * t,
            y: table.ys[idx - 1] + (table.ys[idx] - table.ys[idx - 1]) * t
        }
    }

    static _BisectLeft(arr, val) {
        lo := 1
        hi := arr.Length + 1
        while (lo < hi) {
            mid := (lo + hi) // 2
            if (arr[mid] < val)
                lo := mid + 1
            else
                hi := mid
        }
        return lo
    }

    ; ========================================================================
    ;  SPEED ТАБЛИЦА
    ; ========================================================================
    static _BuildSpeedTable(evalPts) {
        xs := []
        ys := []
        for p in evalPts {
            if (xs.Length > 0 && p.x <= xs[xs.Length])
                continue
            xs.Push(p.x)
            ys.Push(p.y)
        }
        if (xs.Length < 2) {
            xs := [0, 1]
            ys := [0, 1]
        }
        return {xs: xs, ys: ys}
    }

    static _SpeedAt(table, x) {
        if (table.xs.Length == 0)
            return 0
        if (x <= table.xs[1])
            return table.ys[1]
        if (x >= table.xs[table.xs.Length])
            return table.ys[table.ys.Length]
        idx := CursorAnimator._BisectLeft(table.xs, x)
        if (idx <= 1)
            idx := 2
        if (idx > table.xs.Length)
            idx := table.xs.Length
        x0 := table.xs[idx - 1]
        x1 := table.xs[idx]
        y0 := table.ys[idx - 1]
        y1 := table.ys[idx]
        if (x1 == x0)
            return y1
        return y0 + (y1 - y0) * (x - x0) / (x1 - x0)
    }

    ; ========================================================================
    ;  ПРОФИЛЬ СКОРОСТИ (по базовой кривой скорости) — v7
    ;  Возвращает {ts, vs, us, uvs}: v(t) и v(u), нормированные 0..1.
    ; ========================================================================
    static _BuildVelocityTable(speedTable) {
        n := 256
        ts := []
        bases := []
        vs := []
        peak := 0
        Loop n + 1 {
            t := (A_Index - 1) / n
            ts.Push(t)
            bases.Push(CursorAnimator._SpeedAt(speedTable, t))
        }
        Loop n + 1 {
            i := A_Index - 1
            i0 := Max(0, i - 1)
            i1 := Min(n, i + 1)
            dt := ts[i1 + 1] - ts[i0 + 1]
            d := (dt > 1e-9) ? Abs(bases[i1 + 1] - bases[i0 + 1]) / dt : 0
            vs.Push(d)
            if (d > peak)
                peak := d
        }
        vnorm := []
        Loop n + 1
            vnorm.Push((peak < 1e-9) ? 0 : vs[A_Index] / peak)
        ; u -> v: при неоднозначности берём максимум; затем сортировка по u
        us := []
        uvs := []
        Loop n + 1 {
            u := CursorAnimator._Clamp01(bases[A_Index])
            vv := vnorm[A_Index]
            found := false
            Loop us.Length {
                if (Abs(us[A_Index] - u) < 0.000000001) {
                    if (vv > uvs[A_Index])
                        uvs[A_Index] := vv
                    found := true
                    break
                }
            }
            if (!found) {
                us.Push(u)
                uvs.Push(vv)
            }
        }
        Loop us.Length - 1 {
            i := A_Index + 1
            ku := us[i]
            kv := uvs[i]
            j := i - 1
            while (j >= 1 && us[j] > ku) {
                us[j + 1] := us[j]
                uvs[j + 1] := uvs[j]
                j--
            }
            us[j + 1] := ku
            uvs[j + 1] := kv
        }
        if (us.Length == 0) {
            us := [0, 1]
            uvs := [0, 0]
        } else {
            if (us[1] > 0) {
                first := uvs[1]
                us.InsertAt(1, 0)
                uvs.InsertAt(1, first)
            }
            if (us[us.Length] < 1) {
                last := uvs[uvs.Length]
                us.Push(1)
                uvs.Push(last)
            }
        }
        return {ts: ts, vs: vnorm, us: us, uvs: uvs}
    }

    static _VelocityAtT(vel, t) {
        if !IsObject(vel)
            return 0
        return CursorAnimator._Clamp01(CursorAnimator._InterpTable(vel.ts, vel.vs, t))
    }

    static _VelocityAtU(vel, u) {
        if !IsObject(vel)
            return 0
        return CursorAnimator._Clamp01(CursorAnimator._InterpTable(vel.us, vel.uvs, u))
    }

    static _InterpTable(xs, ys, x) {
        n := xs.Length
        if (n == 0)
            return 0
        if (x <= xs[1])
            return ys[1]
        if (x >= xs[n])
            return ys[n]
        idx := CursorAnimator._BisectLeft(xs, x)
        if (idx <= 1)
            idx := 2
        if (idx > n)
            idx := n
        x0 := xs[idx - 1]
        x1 := xs[idx]
        y0 := ys[idx - 1]
        y1 := ys[idx]
        if (x1 == x0)
            return y1
        return y0 + (y1 - y0) * (x - x0) / (x1 - x0)
    }

    ; Множитель связи параметра со скоростью: c ∈ [-1,1], v ∈ [0,1] → [0,1]
    static _SpeedMult(coupling, v) {
        c := CursorAnimator._Clamp(coupling, -1.0, 1.0)
        vv := CursorAnimator._Clamp01(v)
        target := (c >= 0) ? vv : 1.0 - vv
        return (1.0 - Abs(c)) + Abs(c) * target
    }

    ; ========================================================================
    ;  ПОСТУПЬ (stride): таблица финального прогресса — v7
    ;  Возвращает {xs, ys} или "" если модификаторов "stride" нет.
    ; ========================================================================
    static _BuildProgressTable(speedTable, speedMods, vel, seed) {
        strides := []
        additive := []
        for m in speedMods {
            if (m.type == "stride")
                strides.Push(m)
            else
                additive.Push(m)
        }
        if (strides.Length == 0)
            return ""
        n := 512
        ts := []
        bases := []
        cur := []
        Loop n + 1 {
            t := (A_Index - 1) / n
            b := CursorAnimator._SpeedAt(speedTable, t)
            ts.Push(t)
            bases.Push(b)
            cur.Push(b + CursorAnimator._SpeedModAdjust(t, b, additive, seed, vel))
        }
        for k, smod in strides {
            strength := CursorAnimator._Clamp01(smod.amplitude)
            modsOnly := (smod.mode == "mods_only")
            ; allowance: насколько итог может "проседать" вслед за базовой кривой
            allow := []
            peak := -1e18
            Loop n + 1 {
                if (bases[A_Index] > peak)
                    peak := bases[A_Index]
                allow.Push(modsOnly ? peak - bases[A_Index] : 0)
            }
            targets := []
            outPeak := cur[1]
            targets.Push(cur[1])
            Loop n {
                i := A_Index + 1
                flr := outPeak - allow[i]
                tg := Max(cur[i], flr)
                if (tg > outPeak)
                    outPeak := tg
                targets.Push(tg)
            }
            if (!modsOnly) {
                ; режим "всё": срезать за пределами 0..1
                Loop n + 1
                    targets[A_Index] := CursorAnimator._Clamp01(targets[A_Index])
            }
            coup := smod.amp_coupling
            Loop n + 1 {
                s := CursorAnimator._Clamp01(strength * CursorAnimator._SpeedMult(coup, CursorAnimator._VelocityAtT(vel, ts[A_Index])))
                cur[A_Index] := CursorAnimator._Lerp(cur[A_Index], targets[A_Index], s)
            }
        }
        return {xs: ts, ys: cur}
    }

    ; ========================================================================
    ;  МОДИФИКАТОРЫ
    ; ========================================================================
    static _ExtractModifiers(data) {
        if !data.Has("modifiers")
            return []
        rawMods := data["modifiers"]
        if !IsObject(rawMods)
            return []
        mods := []
        for m in rawMods {
            if !IsObject(m)
                continue
            enabled := CursorAnimator._GetBool(m, "enabled", true)
            if !enabled
                continue
            mods.Push({
                idx: mods.Length + 1,
                type: CursorAnimator._GetStr(m, "type", "noise"),
                target: CursorAnimator._GetStr(m, "target", "path"),
                scale: CursorAnimator._GetFloat(m, "scale", 1.0),
                amplitude: CursorAnimator._GetFloat(m, "amplitude", 0.3),
                smoothness: CursorAnimator._GetFloat(m, "smoothness", 0.5),
                seed_mode: CursorAnimator._GetStr(m, "seed_mode", "time"),
                seed_value: CursorAnimator._GetInt(m, "seed_value", 0),
                amplitude_along: CursorAnimator._GetFloat(m, "amplitude_along", 0.0),
                amp_coupling: CursorAnimator._GetFloat(m, "amp_coupling", 0.0),
                along_coupling: CursorAnimator._GetFloat(m, "along_coupling", 0.0),
                scale_coupling: CursorAnimator._GetFloat(m, "scale_coupling", 0.0),
                smooth_coupling: CursorAnimator._GetFloat(m, "smooth_coupling", 0.0),
                mode: CursorAnimator._GetStr(m, "mode", "all"),
                pct_min: CursorAnimator._GetFloat(m, "pct_min", 0.0),
                pct_max: CursorAnimator._GetFloat(m, "pct_max", 3.0)
            })
        }
        return mods
    }

    static _FilterMods(mods, target) {
        result := []
        for m in mods {
            if (m.target == target)
                result.Push(m)
        }
        return result
    }

    static _ModSeed(m, idx, globalSeed) {
        base := (m.seed_mode == "fixed") ? m.seed_value : globalSeed
        typeIdx := CursorAnimator._ModTypeIndex(m.type)
        ; idx берём из самого модификатора (позиция в файле): сид не зависит
        ; от фильтрации по target и от наличия "stride".
        return Mod(Integer(base) + m.idx * 7919 + typeIdx * 104729, 0x7FFFFFFF)
    }

    static _ModTypeIndex(type) {
        ; ПОРЯДОК ДОЛЖЕН СОВПАДАТЬ С MODIFIER_TYPES В models.py!
        types := ["noise", "jerk", "tremor", "overshoot", "drift", "hesitation", "stride", "inertia"]
        for i, t in types {
            if (t == type)
                return i - 1
        }
        return 0
    }

    ; Частота дрожи (периодов на весь путь). Не выше ~0.4 периода на кадр,
    ; иначе по кадрам получается алиасинг и вместо дрожи — случайные рывки.
    static _TremorFreq(sc, vel) {
        f := 8 + 30 * sc
        if (IsObject(vel) && vel.HasProp("maxCycles"))
            f := Min(f, Max(2, vel.maxCycles))
        return f
    }

    ; Путевые модификаторы. Возвращает {perp, along, extraPx}:
    ;  perp/along — доли effPerp/effAlong, extraPx — абсолютные пиксели (Инерция).
    ; Все параметры модулируются скоростью курсора через *_coupling.
    static _PathModOffsets(u, mods, globalSeed, vel, screenDiag) {
        perp := 0
        along := 0
        extraPx := 0
        u := CursorAnimator._Clamp01(u)
        w := CursorAnimator._EndpointWindow(u)
        v := CursorAnimator._VelocityAtU(vel, u)
        for idx, m in mods {
            ms := CursorAnimator._ModSeed(m, idx, globalSeed)
            ms2 := ms + 77701
            sc := Max(0.01, m.scale * CursorAnimator._SpeedMult(m.scale_coupling, v))
            amp := m.amplitude * CursorAnimator._SpeedMult(m.amp_coupling, v)
            ampAl := m.amplitude_along * CursorAnimator._SpeedMult(m.along_coupling, v)
            sm := CursorAnimator._Clamp01(CursorAnimator._Clamp01(m.smoothness) * CursorAnimator._SpeedMult(m.smooth_coupling, v))
            if (m.type == "noise") {
                perp += amp * 0.5 * CursorAnimator._ValueNoise(ms, u * (2 + 6 * sc), sm) * w
                along += ampAl * 0.5 * CursorAnimator._ValueNoise(ms2, u * (2 + 6 * sc), sm) * w
            } else if (m.type == "tremor") {
                freq := CursorAnimator._TremorFreq(sc, vel)
                phase := CursorAnimator._Hash01(ms, 0) * 3.14159265
                sineVal := Sin(2 * 3.14159265 * u * freq + phase)
                noiseVal := CursorAnimator._ValueNoise(ms + 31337, u * freq * 0.5, 0.0)
                shape := CursorAnimator._Lerp(noiseVal, sineVal, sm)
                perp += amp * 0.12 * shape * w
                phase2 := CursorAnimator._Hash01(ms2, 0) * 3.14159265
                sineVal2 := Sin(2 * 3.14159265 * u * freq + phase2)
                noiseVal2 := CursorAnimator._ValueNoise(ms2 + 31337, u * freq * 0.5, 0.0)
                shape2 := CursorAnimator._Lerp(noiseVal2, sineVal2, sm)
                along += ampAl * 0.12 * shape2 * w
            } else if (m.type == "jerk") {
                n := Max(1, Round(sc * 3))
                width := CursorAnimator._Lerp(0.02, 0.08, sm)
                Loop n {
                    j := A_Index
                    pj := 0.1 + 0.8 * (CursorAnimator._Hash01(ms, j * 2 + 1) * 0.5 + 0.5)
                    sg := (CursorAnimator._Hash01(ms, j * 2 + 2) >= 0) ? 1 : -1
                    perp += sg * amp * 0.36 * Exp(-(((u - pj) / width) ** 2)) * w
                    pj2 := 0.1 + 0.8 * (CursorAnimator._Hash01(ms2, j * 2 + 1) * 0.5 + 0.5)
                    sg2 := (CursorAnimator._Hash01(ms2, j * 2 + 2) >= 0) ? 1 : -1
                    along += sg2 * ampAl * 0.36 * Exp(-(((u - pj2) / width) ** 2)) * w
                }
            } else if (m.type == "drift") {
                direction := (CursorAnimator._Hash01(ms, 3) >= 0) ? 1 : -1
                exponent := CursorAnimator._Lerp(3.0, 1.0, sm)
                shape := Sin(3.14159265 * u) ** exponent
                perp += direction * amp * 1.0 * shape * w
                direction2 := (CursorAnimator._Hash01(ms2, 3) >= 0) ? 1 : -1
                along += direction2 * ampAl * 1.0 * shape * w
            } else if (m.type == "overshoot") {
                ww := Min(0.9, Max(0.05, 0.3 * sc))
                if (u > 1 - ww) {
                    phase := (u - (1 - ww)) / ww
                    smoothShape := Sin(3.14159265 * phase)
                    decay := Exp(-4.0 * phase)
                    oscShape := Sin(2 * 3.14159265 * phase * 2.0) * decay
                    shape := CursorAnimator._Lerp(oscShape, smoothShape, sm)
                    along += amp * 0.6 * shape
                    perp += ampAl * 0.36 * shape
                }
            } else if (m.type == "inertia") {
                ; Инерционный перескок точки назначения: чем выше скорость,
                ; тем дальше пролёт мимо B. Отклонение — % от диагонали экрана.
                ww := Min(0.9, Max(0.05, 0.3 * sc))
                if (u > 1 - ww) {
                    phase := (u - (1 - ww)) / ww
                    exponent := CursorAnimator._Lerp(3.0, 1.0, sm)
                    env := Sin(3.14159265 * phase) ** exponent
                    ; скорость подхода (на входе в окно), а не локальная у самой точки B,
                    ; где кривая скорости почти всегда уже затухла
                    vA := CursorAnimator._VelocityAtU(vel, 1 - ww)
                    devPct := m.pct_min + (m.pct_max - m.pct_min) * CursorAnimator._Clamp01(vA)
                    devPx := CursorAnimator._Clamp(devPct, 0, 100) / 100 * screenDiag
                    extraPx += devPx * env
                }
            }
        }
        return {perp: perp, along: along, extraPx: extraPx}
    }

    ; Скоростные модификаторы (аддитивные; "stride" обрабатывается отдельно).
    static _SpeedModAdjust(t, baseP, mods, globalSeed, vel) {
        adj := 0
        w := CursorAnimator._EndpointWindow(t)
        v := CursorAnimator._VelocityAtT(vel, t)
        for idx, m in mods {
            if (m.type == "stride")
                continue
            ms := CursorAnimator._ModSeed(m, idx, globalSeed)
            sc := Max(0.01, m.scale * CursorAnimator._SpeedMult(m.scale_coupling, v))
            amp := m.amplitude * CursorAnimator._SpeedMult(m.amp_coupling, v)
            sm := CursorAnimator._Clamp01(CursorAnimator._Clamp01(m.smoothness) * CursorAnimator._SpeedMult(m.smooth_coupling, v))
            if (m.type == "hesitation") {
                ph := 0.3 + 0.4 * (CursorAnimator._Hash01(ms, 5) * 0.5 + 0.5)
                width := CursorAnimator._Lerp(0.04, 0.3, sm)
                adj -= amp * 0.4 * Exp(-(((baseP - ph) / width) ** 2)) * w
            } else if (m.type == "noise") {
                adj += amp * 0.08 * CursorAnimator._ValueNoise(ms, t * (2 + 6 * sc), sm) * w
            } else if (m.type == "jerk") {
                n := Max(1, Round(sc * 3))
                width := CursorAnimator._Lerp(0.02, 0.08, sm)
                Loop n {
                    j := A_Index
                    pj := 0.1 + 0.8 * (CursorAnimator._Hash01(ms, j * 2 + 1) * 0.5 + 0.5)
                    sg := (CursorAnimator._Hash01(ms, j * 2 + 2) >= 0) ? 1 : -1
                    adj += sg * amp * 0.06 * Exp(-(((t - pj) / width) ** 2)) * w
                }
            } else if (m.type == "tremor") {
                freq := CursorAnimator._TremorFreq(sc, vel)
                phase := CursorAnimator._Hash01(ms, 0) * 3.14159265
                sineVal := Sin(2 * 3.14159265 * t * freq + phase)
                noiseVal := CursorAnimator._ValueNoise(ms + 31337, t * freq * 0.5, 0.0)
                shape := CursorAnimator._Lerp(noiseVal, sineVal, sm)
                adj += amp * 0.02 * shape * w
            } else if (m.type == "drift") {
                exponent := CursorAnimator._Lerp(3.0, 1.0, sm)
                shape := Sin(3.14159265 * t) ** exponent
                adj += amp * 0.1 * shape * w
            } else if (m.type == "overshoot") {
                ww := Min(0.9, Max(0.05, 0.3 * sc))
                if (t > 1 - ww) {
                    phase := (t - (1 - ww)) / ww
                    smoothShape := Sin(3.14159265 * phase)
                    decay := Exp(-4.0 * phase)
                    oscShape := Sin(2 * 3.14159265 * phase * 2.0) * decay
                    shape := CursorAnimator._Lerp(oscShape, smoothShape, sm)
                    adj += amp * 0.25 * shape
                }
            }
        }
        return adj
    }

    ; ========================================================================
    ;  SEED И ШУМ
    ; ========================================================================
    static _GenerateSeed() {
        return Mod(Integer(A_TickCount * 1000 + Random(0, 999)), 0x7FFFFFFF)
    }

    static _Hash01(seed, k) {
        n := (Integer(seed) * 1103515245 + Integer(k) * 12345 + 7) & 0xFFFFFFFF
        n := n ^ (n >> 13)
        n := (n * 0x5BD1E995) & 0xFFFFFFFF
        n := n ^ (n >> 15)
        return (n / 0xFFFFFFFF) * 2.0 - 1.0
    }

    static _ValueNoise(seed, x, smooth := 1.0) {
        i := Floor(x)
        f := x - i
        a := CursorAnimator._Hash01(seed, i)
        b := CursorAnimator._Hash01(seed, i + 1)
        u := CursorAnimator._Lerp(f, CursorAnimator._Smoothstep(f), CursorAnimator._Clamp01(smooth))
        return a + (b - a) * u
    }

    static _EndpointWindow(p, edge := 0.10) {
        p := CursorAnimator._Clamp01(p)
        if (edge <= 0)
            return 1.0
        if (p < edge) {
            t := p / edge
            return CursorAnimator._Smoothstep(t)
        }
        if (p > 1 - edge) {
            t := (1 - p) / edge
            return CursorAnimator._Smoothstep(t)
        }
        return 1.0
    }

    ; ========================================================================
    ;  МАТЕМАТИЧЕСКИЕ УТИЛИТЫ
    ; ========================================================================
    static _Smoothstep(t) => t * t * (3 - 2 * t)
    static _Lerp(a, b, t) => a + (b - a) * CursorAnimator._Clamp01(t)
    static _Clamp01(v) => CursorAnimator._Clamp(v, 0.0, 1.0)
    static _Clamp(v, lo, hi) => Max(lo, Min(hi, v))

    ; ========================================================================
    ;  УТИЛИТЫ ЧТЕНИЯ ДАННЫХ
    ; ========================================================================
    static _GetInt(obj, key, default := 0) {
        if !IsObject(obj) || !obj.Has(key)
            return default
        v := obj[key]
        if IsInteger(v)
            return Integer(v)
        if IsNumber(v)
            return Round(Number(v))
        return default
    }

    static _GetFloat(obj, key, default := 0.0) {
        if !IsObject(obj) || !obj.Has(key)
            return default
        v := obj[key]
        if IsNumber(v)
            return Number(v)
        return default
    }

    static _GetStr(obj, key, default := "") {
        if !IsObject(obj) || !obj.Has(key)
            return default
        return String(obj[key])
    }

    static _GetBool(obj, key, default := true) {
        if !IsObject(obj) || !obj.Has(key)
            return default
        v := obj[key]
        if (v == true || v == 1)
            return true
        if (v == false || v == 0)
            return false
        return default
    }

    ; ========================================================================
    ;  ПРОВЕРКА НАЛИЧИЯ Anim= В СТРОКЕ
    ; ========================================================================
    ; Будет ли этот Mouse(...) анимироваться: явный Anim=имя, либо (если Anim= нет
    ; совсем) анимация по умолчанию AnimMouse. Anim=0 / Anim=none - нет.
    static HasAnimInSpec(raw) {
        if RegExMatch(raw, "i)Anim\s*=\s*([A-Za-z0-9_-]+)", &m)
            return !(m[1] = "0" || StrLower(m[1]) = "none")
        return (CursorAnimator.DefaultAnimName() != "")
    }

    static ExtractAnimName(raw) {
        if RegExMatch(raw, "i)Anim\s*=\s*([A-Za-z0-9_-]+)", &m)
            return m[1]
        return ""
    }
}