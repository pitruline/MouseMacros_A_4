#Warn All, Off
; ============================================================================
;  MouseActions.ahk
; ============================================================================

class MouseClickSpec {
    static Buttons := Map(
        "lbutton", "LButton",
        "rbutton", "RButton",
        "mbutton", "MButton",
        "xbutton1", "XButton1",
        "xbutton2", "XButton2"
    )

    static CenterWords := Map("center", 1, "centr", 1, "centre", 1, "c", 1, "центр", 1)

    static ImageExts := Map(
        "png", 1,
        "bmp", 1,
        "jpg", 1,
        "jpeg", 1,
        "gif", 1,
        "tif", 1,
        "tiff", 1,
        "ico", 1
    )

    static LooksLikeMouse(raw) {
        return RegExMatch(raw, "i)^Mouse\s*\(")
    }

    static IsSingleMouseCommand(raw) {
        if !MouseClickSpec.LooksLikeMouse(raw)
            return false

        if !RegExMatch(raw, "i)^Mouse\(.*\)\s*(\[\d+\])?$")
            return false

        return (MacroEngine.SplitString(raw).Length == 1)
    }

    static TryParse(raw) {
        raw := Trim(raw)
        if !RegExMatch(raw, "i)^Mouse\((.*)\)\s*(?:\[(\d+)\])?$", &m)
            return ""
        inner := Trim(m[1])
        count := (m[2] != "") ? Max(1, Integer(m[2])) : 1

        ; Извлекаем Anim=name до основного парсинга
        animName := ""
        animExplicit := false
        if RegExMatch(inner, "i),\s*Anim\s*=\s*([A-Za-z0-9_-]+)(?:\.anim)?", &animMatch) {
            animName := animMatch[1]
            animExplicit := true
            inner := RegExReplace(inner, "i),\s*Anim\s*=\s*[A-Za-z0-9_-]+(?:\.anim)?", "")
            ; Anim=0 / Anim=none - явно без анимации (отменяет AnimMouse)
            if (animName = "0" || StrLower(animName) = "none")
                animName := ""
        }
        ; Нет Anim= вообще - подставляем анимацию по умолчанию (настройка AnimMouse)
        if (!animExplicit && IsSet(CursorAnimator))
            animName := CursorAnimator.DefaultAnimName()

        spec := {
            isImage: false,
            x: 0,
            y: 0,
            xPercent: false,
            yPercent: false,
            button: "LButton",
            buttonExplicit: false,
            action: "click",
            coordMode: MouseClickSpec._DefaultCoordMode(),
            relative: false,
            restore: false,
            mempos: false,
            count: count,
            img: "",
            animName: animName
        }

        rest := ""
        if (SubStr(inner, 1, 1) == "[") {
            closePos := InStr(inner, "]")
            if (closePos == 0)
                return ""
            block := SubStr(inner, 2, closePos - 2)
            rest := Trim(SubStr(inner, closePos + 1))
            rest := RegExReplace(rest, "^\s*,\s*", "")
            spec.isImage := true
            if !MouseClickSpec._ParseImageBlock(block, spec)
                return ""
        } else {
            rest := inner
        }

        parts := []
        for p in StrSplit(rest, ",") {
            for q in StrSplit(Trim(p), " ") {
                q := Trim(q)
                if (q != "")
                    parts.Push(q)
            }
        }

        if !spec.isImage {
            if (parts.Length < 2)
                return ""
            c1 := MouseClickSpec._ParseCoordToken(parts[1])
            c2 := MouseClickSpec._ParseCoordToken(parts[2])
            if !c1 || !c2
                return ""
            spec.x := c1.value
            spec.xPercent := c1.percent
            spec.y := c2.value
            spec.yPercent := c2.percent
            buttonExplicit := false
            actionSet := false
            Loop parts.Length - 2 {
                token := parts[A_Index + 2]
                low := StrLower(token)
                if MouseClickSpec.Buttons.Has(low) {
                    if buttonExplicit
                        return ""
                    spec.button := MouseClickSpec.Buttons[low]
                    buttonExplicit := true
                    continue
                }
                if (low == "down" || low == "up") {
                    if actionSet
                        return ""
                    spec.action := low
                    actionSet := true
                    continue
                }
                if (low == "restore") {
                    spec.restore := true
                    continue
                }
                if (low == "mempos") {
                    spec.mempos := true
                    continue
                }
                if (low == "screen" || low == "window" || low == "client") {
                    spec.coordMode := low
                    continue
                }
                if (low == "relative") {
                    spec.relative := true
                    continue
                }
                return ""
            }
            if (parts.Length < 3) {
                spec.action := "move"
            } else {
                if (!buttonExplicit && !actionSet)
                    spec.action := "move"
                else if (!buttonExplicit && actionSet)
                    spec.button := "LButton"
                else if (buttonExplicit && !actionSet)
                    spec.action := "click"
            }
            
            spec.buttonExplicit := buttonExplicit
            
        } else {
            if (parts.Length < 1)
                return ""
            low := StrLower(parts[1])
            if !MouseClickSpec.Buttons.Has(low)
                return ""
            spec.button := MouseClickSpec.Buttons[low]
            spec.buttonExplicit := true
            actionSet := false
            Loop parts.Length - 1 {
                opt := StrLower(parts[A_Index + 1])
                if (opt == "down" || opt == "up") {
                    if actionSet
                        return ""
                    spec.action := opt
                    actionSet := true
                } else if (opt == "restore") {
                    spec.restore := true
                } else if (opt == "mempos") {
                    spec.mempos := true
                } else if (opt == "screen" || opt == "window" || opt == "client") {
                    spec.coordMode := opt
                } else if (opt == "relative") {
                    spec.relative := true
                } else {
                    return ""
                }
            }
        }
        return spec
    }

    static _ParseCoordToken(token) {
        token := Trim(token)

        if (token == "")
            return false

        percent := false

        if (SubStr(token, -1) == "%") {
            percent := true
            token := SubStr(token, 1, StrLen(token) - 1)
        }

        if !RegExMatch(token, "^-?\d+(\.\d+)?$")
            return false

        return {value: Number(token), percent: percent}
    }

    static _ParseImageBlock(block, spec) {
        elems := []

        for p in StrSplit(block, ",") {
            p := Trim(p)
            if (p != "")
                elems.Push(p)
        }

        if (elems.Length < 5)
            return false

        coords := []
        percs := []

        Loop 4 {
            c := MouseClickSpec._ParseCoordToken(elems[A_Index])
            if !c
                return false

            coords.Push(c.value)
            percs.Push(c.percent)
        }

        tail := []

        Loop elems.Length - 4
            tail.Push(elems[A_Index + 4])

        variation := -1

        if (tail.Length >= 2 && IsInteger(tail[tail.Length]) && MouseClickSpec._LooksLikeImageName(tail[tail.Length - 1]))
            variation := Integer(tail.Pop())

        if (tail.Length == 0)
            return false

        if !MouseClickSpec._LooksLikeImageName(tail[tail.Length])
            return false

        imageName := tail.Pop()

        img := {
            x1: coords[1],
            y1: coords[2],
            x2: coords[3],
            y2: coords[4],
            x1p: percs[1],
            y1p: percs[2],
            x2p: percs[3],
            y2p: percs[4],
            file: imageName,
            variation: variation,
            clickCenter: false,
            offX: 0,
            offY: 0
        }

        if (tail.Length == 0) {
            img.clickCenter := true
        } else if (tail.Length == 1) {
            if !MouseClickSpec.CenterWords.Has(StrLower(tail[1]))
                return false
            img.clickCenter := true
        } else if (tail.Length == 2) {
            if !IsInteger(tail[1]) || !IsInteger(tail[2])
                return false
            img.offX := Integer(tail[1])
            img.offY := Integer(tail[2])
        } else {
            return false
        }

        spec.img := img
        return true
    }

    static _LooksLikeImageName(name) {
        dotPos := InStr(name, ".", , -1)
        if (dotPos == 0)
            return false

        return MouseClickSpec.ImageExts.Has(StrLower(SubStr(name, dotPos + 1)))
    }

    static _DefaultCoordMode() {
        raw := StrLower(Trim(IniFile.GetValue("Settings", "MouseClickCoordMode", "")))

        if (raw == "window" || raw == "client")
            return raw

        return "screen"
    }

    static ImageFolder() {
        raw := Trim(IniFile.GetValue("Settings", "MouseImageFolder", ""))

        if (raw == "")
            raw := "MouseImages"

        return PathUtil.Resolve(raw)
    }
}

class MouseImageSearch {
    static GdipToken := 0
    static SizeCache := Map()

    static ResolveImagePath(name) {
        name := Trim(name)

        if (name == "")
            return ""

        if (InStr(name, "\") || InStr(name, ":"))
            return FileExist(name) ? name : ""

        full := MouseClickSpec.ImageFolder() "\" name
        return FileExist(full) ? full : ""
    }

    static Find(img, searchMode, &px, &py, offsetX := 0, offsetY := 0) {
        path := MouseImageSearch.ResolveImagePath(img.file)

        if (path == "") {
            MouseClickAction._ErrorTip("Mouse: файл '" img.file "' НЕ найден в папке с картинками")
            Logger.Error("MouseImageSearch", "Файл картинки не найден: " img.file)
            return false
        }

        area := MouseClickAction._GetAreaRect(searchMode)

        x1 := MouseImageSearch._ResolveX(img.x1, img.x1p, area, offsetX)
        y1 := MouseImageSearch._ResolveY(img.y1, img.y1p, area, offsetY)
        x2 := MouseImageSearch._ResolveX(img.x2, img.x2p, area, offsetX)
        y2 := MouseImageSearch._ResolveY(img.y2, img.y2p, area, offsetY)

        if (x2 < x1) {
            tmp := x1
            x1 := x2
            x2 := tmp
        }

        if (y2 < y1) {
            tmp := y1
            y1 := y2
            y2 := tmp
        }

        w := 0, h := 0
        if MouseImageSearch.GetImageSize(path, &w, &h) {
            rw := x2 - x1
            rh := y2 - y1
            if (w > rw || h > rh) {
                MouseClickAction._ErrorTip("Mouse: область " rw "x" rh " МЕНЬШЕ картинки " w "x" h)
                Logger.Error("MouseImageSearch", "Область " rw "x" rh " меньше картинки " img.file " (" w "x" h ")")
                return false
            }
        } else {
            Logger.Error("MouseImageSearch", "Find: не удалось получить размер картинки для проверки области: " img.file)
        }

        oldPixelCoord := A_CoordModePixel
        CoordMode("Pixel", searchMode)

        foundX := 0, foundY := 0
        result := 0

        try {
            imageParam := path
            variation := img.variation

            if (variation < 0)
                variation := MouseImageSearch._DefaultVariation()

            if (variation > 0)
                imageParam := "*" variation " " path

            result := ImageSearch(&foundX, &foundY, x1, y1, x2, y2, imageParam)
        } catch as e {
            Logger.Error("MouseImageSearch", "ImageSearch: " e.Message)
            result := 0
        }

        CoordMode("Pixel", oldPixelCoord)

        if (result != 1) {
            MouseClickAction._ErrorTip("Mouse: '" img.file "' не найдена НА ЭКРАНЕ в этой области")
            Logger.Error("MouseImageSearch", "Не найдена на экране: " img.file " (код " result "), область " x1 "," y1 "-" x2 "," y2)
            return false
        }

        if img.clickCenter {
            if !MouseImageSearch.GetImageSize(path, &w, &h) {
                MouseClickAction._ErrorTip("Mouse: не удалось получить размер '" img.file "' — клик в центр невозможен")
                Logger.Error("MouseImageSearch", "clickCenter: не удалось получить размер картинки: " path)
                return false
            }
            px := foundX + w // 2
            py := foundY + h // 2
        } else {
            px := foundX + img.offX
            py := foundY + img.offY
        }

        return true
    }

    static _ResolveX(value, isPercent, area, offset) {
        if isPercent {
            base := (value >= 0) ? area.left + area.width * value / 100 : area.right + area.width * value / 100
            return Round(base + offset)
        }

        base := value

        if (offset == 0 && base < 0)
            base := area.right + base

        return Round(base + offset)
    }

    static _ResolveY(value, isPercent, area, offset) {
        if isPercent {
            base := (value >= 0) ? area.top + area.height * value / 100 : area.bottom + area.height * value / 100
            return Round(base + offset)
        }

        base := value

        if (offset == 0 && base < 0)
            base := area.bottom + base

        return Round(base + offset)
    }

    static _DefaultVariation() {
        raw := Trim(IniFile.GetValue("Settings", "MouseImageVariation", ""))

        if (raw == "" || !IsInteger(raw))
            return 0

        return Max(0, Min(255, Integer(raw)))
    }

    static GetImageSize(path, &w, &h) {
        if MouseImageSearch.SizeCache.Has(path) {
            w := MouseImageSearch.SizeCache[path].w
            h := MouseImageSearch.SizeCache[path].h
            return true
        }
        MouseImageSearch.EnsureGdiPlus()
        if (MouseImageSearch.GdipToken == 0) {
            Logger.Error("MouseImageSearch", "GetImageSize: GDI+ не инициализирован, размер картинки недоступен: " path)
            return false
        }
        pBitmap := 0
        status := DllCall("gdiplus\GdipCreateBitmapFromFile", "Str", path, "Ptr*", &pBitmap, "Int")
        if (status != 0 || pBitmap == 0) {
            Logger.Error("MouseImageSearch", "GetImageSize: GdipCreateBitmapFromFile не удался (статус " status ") для: " path)
            return false
        }
        w := 0, h := 0
        statusW := DllCall("gdiplus\GdipGetImageWidth", "Ptr", pBitmap, "UInt*", &w, "Int")
        statusH := DllCall("gdiplus\GdipGetImageHeight", "Ptr", pBitmap, "UInt*", &h, "Int")
        DllCall("gdiplus\GdipDisposeImage", "Ptr", pBitmap, "Int")
        if (statusW != 0 || statusH != 0) {
            Logger.Error("MouseImageSearch", "GetImageSize: GdipGetImageWidth/Height не удались (статусы " statusW "/" statusH ") для: " path)
            w := 0, h := 0
            return false
        }
        if (w <= 0 || h <= 0) {
            Logger.Error("MouseImageSearch", "GetImageSize: некорректный размер " w "x" h " для: " path)
            w := 0, h := 0
            return false
        }
        MouseImageSearch.SizeCache[path] := {w: w, h: h}
        return true
    }

    static EnsureGdiPlus() {
        if (MouseImageSearch.GdipToken != 0)
            return
        si := Buffer(32, 0)
        NumPut("UInt", 1, si, 0)
        token := 0
        status := DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", si, "Ptr", 0, "Int")
        if (status == 0 && token != 0) {
            MouseImageSearch.GdipToken := token
        } else {
            Logger.Error("MouseImageSearch", "GdiplusStartup не удался (статус " status "). Поиск по картинке и определение размеров недоступны.")
        }
    }
}

class MouseClickAction {
    static ExecuteSpec(raw, st := "") {
        spec := MouseClickSpec.TryParse(raw)
        if (spec == "") {
            Logger.Error("MouseClick", "Не удалось разобрать: " raw)
            MouseClickAction._ErrorTip("Mouse: ошибка синтаксиса")
            return false
        }
        ; Фикс утечки: если у этого Mouse() нет Anim=,
        ; гарантированно чистим возможный мусор от предыдущего прерванного шага
        if (spec.animName == "" && IsObject(st)) {
            try {
                if st.HasProp("pendingAnimDuration")
                    st.DeleteProp("pendingAnimDuration")
            }
        }
        success := true
        Loop spec.count {
            if MouseClickAction._ShouldStop(st) {
                success := false
                break
            }
            if !MouseClickAction._ExecuteOne(spec, st) {
                success := false
                break
            }
            if (A_Index < spec.count)
                Sleep(Timing.RAPID_TAP_GAP_MS)
        }
        return success
    }

    static _ExecuteOne(spec, st := "") {
        clickMode := spec.coordMode
        if spec.isImage {
            if spec.relative {
                CoordMode("Mouse", "Screen")
                MouseGetPos(&cursorX, &cursorY)
                found := MouseImageSearch.Find(spec.img, "screen", &px, &py, cursorX, cursorY)
                clickMode := "screen"
            } else {
                found := MouseImageSearch.Find(spec.img, clickMode, &px, &py)
            }
            if !found
                return false
        } else if spec.relative {
            CoordMode("Mouse", "Screen")
            MouseGetPos(&cx, &cy)
            area := MouseClickAction._GetAreaRect("screen")
            dx := MouseClickAction._ResolveOffsetX(spec.x, spec.xPercent, area)
            dy := MouseClickAction._ResolveOffsetY(spec.y, spec.yPercent, area)
            px := cx + dx
            py := cy + dy
            clickMode := "screen"
        } else {
            area := MouseClickAction._GetAreaRect(clickMode)
            px := MouseClickAction._ResolvePointX(spec.x, spec.xPercent, area)
            py := MouseClickAction._ResolvePointY(spec.y, spec.yPercent, area)
        }

        oldMouseCoord := A_CoordModeMouse
        CoordMode("Mouse", "Screen")
        MouseGetPos(&curX, &curY)

        shouldRestore := false
        restoreX := 0
        restoreY := 0
        if spec.restore {
            shouldRestore := true
            if (spec.action == "up") {
                if (IsObject(st) && st.HasProp("mouseDownPos") && IsObject(st.mouseDownPos)) {
                    restoreX := st.mouseDownPos.x
                    restoreY := st.mouseDownPos.y
                    st.mouseDownPos := ""
                } else {
                    restoreX := curX
                    restoreY := curY
                }
            } else {
                if (IsObject(st) && st.HasProp("mouseMemPos") && IsObject(st.mouseMemPos)) {
                    restoreX := st.mouseMemPos.x
                    restoreY := st.mouseMemPos.y
                    st.mouseMemPos := ""
                } else {
                    restoreX := curX
                    restoreY := curY
                }
            }
        }

        if IsObject(st) {
            if (spec.action == "down")
                st.mouseDownPos := {x: curX, y: curY}
            if spec.mempos
                st.mouseMemPos := {x: curX, y: curY}
        }

        clickName := KeySender.MouseClickName(spec.button)
        ; ==== АНИМАЦИЯ ПЕРЕМЕЩЕНИЯ ====
        managedHold := false
        if (spec.animName != "" && IsSet(CursorAnimator)) {
            durationMs := 0
            if IsObject(st) {
                try {
                    if st.HasProp("pendingAnimDuration")
                        durationMs := st.pendingAnimDuration
                }
            }
            pendingMs := durationMs
            if (durationMs <= 0)
                durationMs := CursorAnimator.GetDefaultDuration()
            if IsObject(st) {
                try {
                    if st.HasProp("pendingAnimDuration")
                        st.DeleteProp("pendingAnimDuration")
                }
            }
            CoordMode("Mouse", "Screen")
            MouseGetPos(&fromX, &fromY)
            targetX := px
            targetY := py
            if (clickMode == "window") {
                try WinGetPos(&ox, &oy, , , "A")
                targetX := px + ox
                targetY := py + oy
            } else if (clickMode == "client") {
                try WinGetClientPos(&ox, &oy, , , "A")
                targetX := px + ox
                targetY := py + oy
            }
            ; Кнопка передаётся анимации ТОЛЬКО если она явно указана в Mouse(...)
            holdButton := spec.buttonExplicit ? spec.button : ""
            ; Если анимировать нечего (курсор уже на месте или файла анимации нет),
            ; Animate() не ждёт; поглощённую задержку (delay перед Mouse) отрабатываем сами.
            if (pendingMs > 0 && (Abs(targetX - fromX) + Abs(targetY - fromY) < 1
                || !CursorAnimator.Animations.Has(StrLower(spec.animName)))) {
                if IsObject(st)
                    MacroEngine._WaitWithStop(pendingMs, st)
                else
                    Sleep(pendingMs)
            }
            managedHold := CursorAnimator.Animate(fromX, fromY, targetX, targetY, durationMs, spec.animName, st, holdButton)
        } else {
            if IsObject(st) {
                try {
                    if st.HasProp("pendingAnimDuration")
                        st.DeleteProp("pendingAnimDuration")
                }
            }
            CoordMode("Mouse", clickMode)
            MouseMove(px, py, 0)
        }
        ; ==== КОНЕЦ АНИМАЦИИ ====
        if managedHold {
            ; Кнопкой управляла анимация (зажатие по сегментам) — она уже отпущена внутри.
            ; Свой down/up/click не делаем, чтобы не было двойного клика.
        } else if (spec.action == "move") {
        } else if (spec.action == "down") {
            MouseClickAction._ClickButton(clickName, "down")
        } else if (spec.action == "up") {
            MouseClickAction._ClickButton(clickName, "up")
        } else {
            MouseClickAction._ClickButton(clickName, "down")
            Sleep(Timing.CLICK_HOLD_MS)
            MouseClickAction._ClickButton(clickName, "up")
        }

        if shouldRestore {
            CoordMode("Mouse", "Screen")
            MouseMove(restoreX, restoreY, 0)
        }
        CoordMode("Mouse", oldMouseCoord)
        return true
    }

    static _ClickButton(clickName, state) {
        try {
            Click(clickName, 1, state)
        } catch {
            try Click(clickName " " state)
        }
    }

    static _ResolvePointX(value, isPercent, area) {
        if isPercent {
            if (value >= 0)
                return Round(area.left + area.width * value / 100)
            return Round(area.right + area.width * value / 100)
        }

        if (value < 0)
            return Round(area.right + value)

        return Round(value)
    }

    static _ResolvePointY(value, isPercent, area) {
        if isPercent {
            if (value >= 0)
                return Round(area.top + area.height * value / 100)
            return Round(area.bottom + area.height * value / 100)
        }

        if (value < 0)
            return Round(area.bottom + value)

        return Round(value)
    }

    static _ResolveOffsetX(value, isPercent, area) {
        if isPercent
            return Round(area.width * value / 100)
        return Round(value)
    }

    static _ResolveOffsetY(value, isPercent, area) {
        if isPercent
            return Round(area.height * value / 100)
        return Round(value)
    }

    static _GetAreaRect(coordMode) {
        if (coordMode == "screen") {
            left := SysGet(76)
            top := SysGet(77)
            width := SysGet(78)
            height := SysGet(79)

            return {
                left: left,
                top: top,
                right: left + width,
                bottom: top + height,
                width: width,
                height: height
            }
        }

        if (coordMode == "window") {
            try {
                WinGetPos(&wx, &wy, &ww, &wh, "A")

                return {
                    left: 0,
                    top: 0,
                    right: ww,
                    bottom: wh,
                    width: ww,
                    height: wh
                }
            }

            return {left: 0, top: 0, right: 0, bottom: 0, width: 0, height: 0}
        }

        try {
            WinGetClientPos(&cx, &cy, &cw, &ch, "A")

            return {
                left: 0,
                top: 0,
                right: cw,
                bottom: ch,
                width: cw,
                height: ch
            }
        }

        return {left: 0, top: 0, right: 0, bottom: 0, width: 0, height: 0}
    }

    static _GetAreaEdges(coordMode) {
        rect := MouseClickAction._GetAreaRect(coordMode)
        return {right: rect.right, bottom: rect.bottom}
    }

    static _ErrorTip(msg) {
        Toast.Show(msg, 18, Timing.ERROR_TIP_MS, , , "error")
    }

    static _ShouldStop(st) {
        if !IsObject(st)
            return false

        try return st.forceStop

        return false
    }
}

class MousePosTool {
    static TipOn := false
    static TipTimer := 0
    static TipIndex := 19

    static CopyTipIndex := 20
    static CopyTipTimer := 0

    static RegionTipIndex := 20
    static RegionActive := false
    static RegionAnchorX := 0
    static RegionAnchorY := 0
    static RegionGui := 0
    static RegionBorderGuis := []
    static RegionTimer := 0

    static RegionScaleX := 1
    static RegionScaleY := 1
    static RegionBorderX := 0
    static RegionBorderY := 0
    static RegionCalibrated := false

    static ToggleTip() {
        MousePosTool.TipOn := !MousePosTool.TipOn

        if MousePosTool.TipOn {
            if (MousePosTool.TipTimer == 0)
                MousePosTool.TipTimer := () => MousePosTool.UpdateTip()

            SetTimer(MousePosTool.TipTimer, 100)
            MousePosTool.UpdateTip()
            A_TrayMenu.Check("Отображение позиции мыши")
        } else {
            SetTimer(MousePosTool.TipTimer, 0)
            Toast.Hide(MousePosTool.TipIndex)
            A_TrayMenu.Uncheck("Отображение позиции мыши")
        }
    }

    static UpdateTip() {
        oldCoord := A_CoordModeMouse

        CoordMode("Mouse", "Screen")
        MouseGetPos(&sx, &sy)

        scrLeft := SysGet(76)
        scrTop := SysGet(77)
        scrWidth := SysGet(78)
        scrHeight := SysGet(79)
        scrRight := scrLeft + scrWidth
        scrBottom := scrTop + scrHeight

        hasWin := false
        try hasWin := WinExist("A") != 0

        gotWin := false
        gotClient := false
        wx := 0, wy := 0, cx := 0, cy := 0
        ww := 0, wh := 0, cw := 0, ch := 0

        if hasWin {
            try {
                CoordMode("Mouse", "Window")
                MouseGetPos(&wx, &wy)

                WinGetPos(&wpx, &wpy, &ww, &wh, "A")
                gotWin := true

                CoordMode("Mouse", "Client")
                MouseGetPos(&cx, &cy)

                WinGetClientPos(&cpx, &cpy, &cw, &ch, "A")
                gotClient := true
            }
        }

        CoordMode("Mouse", oldCoord)

        spX := MousePosTool._Percent(sx, scrLeft, scrWidth)
        spY := MousePosTool._Percent(sy, scrTop, scrHeight)

        rows := [{t: "title", text: "Позиция курсора"}]
        rows.Push({t: "kv", k: "Screen", v: "X " sx " (" (sx - scrRight) ") " spX "%   Y " sy " (" (sy - scrBottom) ") " spY "%"})

        if gotWin {
            wpX := MousePosTool._Percent(wx, 0, ww)
            wpY := MousePosTool._Percent(wy, 0, wh)
            rows.Push({t: "kv", k: "Window", v: "X " wx " (" (wx - ww) ") " wpX "%   Y " wy " (" (wy - wh) ") " wpY "%"})
        } else {
            rows.Push({t: "kv", k: "Window", v: "—"})
        }

        if gotClient {
            cpX := MousePosTool._Percent(cx, 0, cw)
            cpY := MousePosTool._Percent(cy, 0, ch)
            rows.Push({t: "kv", k: "Client", v: "X " cx " (" (cx - cw) ") " cpX "%   Y " cy " (" (cy - ch) ") " cpY "%"})
        } else {
            rows.Push({t: "kv", k: "Client", v: "—"})
        }

        ; Без координат: подсказка сама плавно едет за курсором (Toast, UiTipsFollow).
        Toast.Rich(MousePosTool.TipIndex, rows, 0, "info")
    }

    static Copy(valueRaw) {
        value := Trim(valueRaw)

        ; Старый формат со скобками: CopyMouseMacros(LButton, screen)
        if RegExMatch(value, "i)^CopyMouseMacros\s*\((.*)\)\s*$", &m) {
            MousePosTool._CopyOld(m[1])
            return
        }

        ; Интерактивное меню ИЛИ завершение выделения области
        if (value == "CopyMouseMacros") {
            ; ЕСЛИ СЕЙЧАС ИДЁТ ВЫДЕЛЕНИЕ ОБЛАСТИ — фиксируем результат
            if MousePosTool.RegionActive {
                MousePosTool._CopyRegionToggle()
                return
            }
            CopyMenu.Open()
            return
        }

        ; Старые суффиксы: CopyMouseMacros0, CopyMouseMacros00, CopyMouseMacros11..33
        if RegExMatch(value, "i)^CopyMouseMacros(\d+)$", &m) {
            suffix := m[1]
            if (suffix == "0") {
                MousePosTool._CopyAll()
                return
            }
            if (suffix == "00") {
                MousePosTool._CopyRegionToggle()
                return
            }
            if (StrLen(suffix) == 2) {
                modeDigit := SubStr(suffix, 1, 1)
                typeDigit := SubStr(suffix, 2, 1)
                MousePosTool._CopySpecific(modeDigit, typeDigit)
                return
            }
        }

        UI.DebugTip("CopyMouseMacros: неизвестный вариант '" value "'")
    }

    static _CopyOld(params) {
        button := "LButton"
        mode := MouseClickSpec._DefaultCoordMode()

        if (params != "") {
            for p in StrSplit(params, ",") {
                t := Trim(p)
                if (t == "")
                    continue

                low := StrLower(t)

                if MouseClickSpec.Buttons.Has(low)
                    button := MouseClickSpec.Buttons[low]
                else if (low == "screen" || low == "window" || low == "client")
                    mode := low
                else {
                    UI.DebugTip("CopyMouseMacros: неизвестный параметр '" t "'")
                    return
                }
            }
        }

        pt := MousePosTool._GetPointForMode(mode)

        str := "Mouse(" pt.x "," pt.y "," button

        if (pt.usedMode != "screen")
            str .= "," pt.usedMode

        str .= ")"

        A_Clipboard := str

        note := (pt.usedMode != mode) ? "  (нет окна — screen)" : ""
        MousePosTool._ShowCopyTip(str note)
    }

    static _CopySpecific(modeDigit, typeDigit) {
        mode := ""

        if (modeDigit == "1")
            mode := "screen"
        else if (modeDigit == "2")
            mode := "window"
        else if (modeDigit == "3")
            mode := "client"
        else {
            UI.DebugTip("CopyMouseMacros: неизвестный режим '" modeDigit "'")
            return
        }

        if (typeDigit != "1" && typeDigit != "2" && typeDigit != "3") {
            UI.DebugTip("CopyMouseMacros: неизвестный тип '" typeDigit "'")
            return
        }

        pt := MousePosTool._GetPointForMode(mode)
        line := MousePosTool._BuildPointLine(pt, Integer(typeDigit), "LButton")

        A_Clipboard := line

        note := (pt.usedMode != mode) ? "  (нет окна — screen)" : ""
        MousePosTool._ShowCopyTip(line note)
    }

    static _CopyAll() {
        lines := []

        hasWin := false
        try hasWin := WinExist("A") != 0

        modes := ["screen"]

        if hasWin {
            modes.Push("window")
            modes.Push("client")
        }

        for mode in modes {
            pt := MousePosTool._GetPointForMode(mode)

            lines.Push(MousePosTool._BuildPointLine(pt, 1, "LButton"))
            lines.Push(MousePosTool._BuildPointLine(pt, 2, "LButton"))
            lines.Push(MousePosTool._BuildPointLine(pt, 3, "LButton"))
        }

        text := MousePosTool._JoinLines(lines)
        A_Clipboard := text

        MousePosTool._ShowCopyTip("вариантов: " lines.Length)
    }

    static _CopyRegionToggle() {
        if !MousePosTool.RegionActive {
            Toast.Hide(MousePosTool.CopyTipIndex)

            CoordMode("Mouse", "Screen")
            MouseGetPos(&x, &y)

            MousePosTool.RegionActive := true
            MousePosTool.RegionAnchorX := x
            MousePosTool.RegionAnchorY := y

            MousePosTool._RegionCreateGui()
            MousePosTool._RegionUpdate()

            if (MousePosTool.RegionTimer == 0)
                MousePosTool.RegionTimer := () => MousePosTool._RegionUpdate()

            fps := MousePosTool._RegionFps()
            interval := Max(5, Round(1000 / fps))
            SetTimer(MousePosTool.RegionTimer, interval)

            Toast.Rich(MousePosTool.RegionTipIndex, [
                {t: "title", text: "Выделение области"},
                {t: "text", text: "Наведите мышь на второй угол."},
                {t: "foot", text: "Повторное нажатие завершит выделение"}
            ], 0, "info")
            return
        }

        CoordMode("Mouse", "Screen")
        MouseGetPos(&x2, &y2)

        MousePosTool.RegionActive := false

        if (MousePosTool.RegionTimer != 0) {
            SetTimer(MousePosTool.RegionTimer, 0)
            MousePosTool.RegionTimer := 0
        }

        if (MousePosTool.RegionGui != 0) {
            try MousePosTool.RegionGui.Hide()
        }

        MousePosTool._RegionHideBorder()

        Toast.Hide(MousePosTool.RegionTipIndex)

        MousePosTool._CopyRegion(MousePosTool.RegionAnchorX, MousePosTool.RegionAnchorY, x2, y2)
    }

    static _RegionCreateGui() {
        if (MousePosTool.RegionGui != 0)
            return

        fillColor := MousePosTool._RegionFillColor()
        borderColor := MousePosTool._RegionBorderColor()
        fillOpacity := MousePosTool._RegionFillOpacity()

        g := Gui("+AlwaysOnTop -Caption +ToolWindow +Disabled +E0x080800A0")
        try g.Opt("-DPIScale")

        if (fillColor != -1)
            g.BackColor := fillColor
        else
            g.BackColor := 0x000000

        g.Show("x0 y0 w100 h100 Hide NoActivate")

        try WinSetTransparent(fillOpacity, g.Hwnd)

        MousePosTool.RegionGui := g

        MousePosTool._RegionCalibrate(g)

        MousePosTool.RegionBorderGuis := []

        Loop 4 {
            b := Gui("+AlwaysOnTop -Caption +ToolWindow +Disabled +E0x080800A0")
            try b.Opt("-DPIScale")

            if (borderColor != -1)
                b.BackColor := borderColor
            else
                b.BackColor := 0x000000

            b.Show("x0 y0 w1 h1 Hide NoActivate")

            try WinSetTransparent(255, b.Hwnd)

            MousePosTool.RegionBorderGuis.Push(b)
        }
    }

    static _RegionCalibrate(g) {
        MousePosTool.RegionScaleX := 1
        MousePosTool.RegionScaleY := 1
        MousePosTool.RegionBorderX := 0
        MousePosTool.RegionBorderY := 0
        MousePosTool.RegionCalibrated := true

        try {
            g.Show("x0 y0 w100 h100 Hide NoActivate")
            WinGetPos(&x1, &y1, &w1, &h1, "ahk_id " g.Hwnd)

            g.Show("x0 y0 w200 h200 Hide NoActivate")
            WinGetPos(&x2, &y2, &w2, &h2, "ahk_id " g.Hwnd)

            sx := (w2 - w1) / 100
            sy := (h2 - h1) / 100

            if (sx > 0.05)
                MousePosTool.RegionScaleX := sx

            if (sy > 0.05)
                MousePosTool.RegionScaleY := sy

            MousePosTool.RegionBorderX := w1 - 100 * MousePosTool.RegionScaleX
            MousePosTool.RegionBorderY := h1 - 100 * MousePosTool.RegionScaleY

            g.Show("x0 y0 w1 h1 Hide NoActivate")
        } catch {
            dpi := 96
            try dpi := A_ScreenDPI

            scale := dpi / 96

            if (scale > 0.05) {
                MousePosTool.RegionScaleX := scale
                MousePosTool.RegionScaleY := scale
            }
        }
    }

    static _RegionUpdate() {
        if !MousePosTool.RegionActive || MousePosTool.RegionGui == 0
            return

        CoordMode("Mouse", "Screen")
        MouseGetPos(&cx, &cy)

        ax := MousePosTool.RegionAnchorX
        ay := MousePosTool.RegionAnchorY

        x := Min(ax, cx)
        y := Min(ay, cy)
        w := Abs(cx - ax)
        h := Abs(cy - ay)

        if (w < 1)
            w := 1

        if (h < 1)
            h := 1

        fillColor := MousePosTool._RegionFillColor()
        fillOpacity := MousePosTool._RegionFillOpacity()

        if (fillColor != -1 && fillOpacity > 0) {
            req := MousePosTool._RegionToReq(x, y, w, h, true)

            try MousePosTool.RegionGui.Show("x" req.x " y" req.y " w" req.w " h" req.h " NoActivate")
            try WinSetTransparent(fillOpacity, MousePosTool.RegionGui.Hwnd)
        } else {
            try MousePosTool.RegionGui.Hide()
        }

        borderColor := MousePosTool._RegionBorderColor()
        borderWidth := MousePosTool._RegionBorderWidth()

        if (borderColor != -1 && borderWidth > 0 && MousePosTool.RegionBorderGuis.Length == 4) {
            t := Min(borderWidth, w, h)

            if (t > 0) {
                topRect := [x, y, w, t]
                bottomRect := [x, y + h - t, w, t]
                leftRect := [x, y, t, h]
                rightRect := [x + w - t, y, t, h]

                rects := [topRect, bottomRect, leftRect, rightRect]

                Loop 4 {
                    r := rects[A_Index]
                    req := MousePosTool._RegionToReq(r[1], r[2], r[3], r[4], false)

                    try MousePosTool.RegionBorderGuis[A_Index].Show("x" req.x " y" req.y " w" req.w " h" req.h " NoActivate")
                }

                return
            }
        }

        MousePosTool._RegionHideBorder()
    }

    static _RegionHideBorder() {
        for b in MousePosTool.RegionBorderGuis {
            try b.Hide()
        }
    }

    static _RegionToReq(x, y, w, h, useBorder := true) {
        sx := MousePosTool.RegionScaleX
        sy := MousePosTool.RegionScaleY

        if (sx <= 0)
            sx := 1

        if (sy <= 0)
            sy := 1

        bx := useBorder ? MousePosTool.RegionBorderX : 0
        by := useBorder ? MousePosTool.RegionBorderY : 0

        reqX := Round(x / sx)
        reqY := Round(y / sy)
        reqW := Round((w - bx) / sx)
        reqH := Round((h - by) / sy)

        if (reqW < 1)
            reqW := 1

        if (reqH < 1)
            reqH := 1

        return {x: reqX, y: reqY, w: reqW, h: reqH}
    }

    static _RegionFillColor() {
        raw := Trim(IniFile.GetValue("Settings", "RegionFillColor", "#FF0000"))
        return MousePosTool._ParseColor(raw, 0xFF0000)
    }

    static _RegionBorderColor() {
        raw := Trim(IniFile.GetValue("Settings", "RegionBorderColor", "#FFFF00"))
        return MousePosTool._ParseColor(raw, 0xFFFF00)
    }

    static _RegionFillOpacity() {
        raw := Trim(IniFile.GetValue("Settings", "RegionFillOpacity", "80"))

        if (raw == "")
            return 80

        if (SubStr(raw, -1) == "%") {
            numText := SubStr(raw, 1, StrLen(raw) - 1)

            if RegExMatch(numText, "^\d+(\.\d+)?$") {
                val := 255 * Number(numText) / 100
                return Max(0, Min(255, Round(val)))
            }

            return 80
        }

        if IsInteger(raw)
            return Max(0, Min(255, Integer(raw)))

        if RegExMatch(raw, "^\d+(\.\d+)?$")
            return Max(0, Min(255, Round(Number(raw))))

        return 80
    }

    static _RegionBorderWidth() {
        raw := Trim(IniFile.GetValue("Settings", "RegionBorderWidth", "2"))

        if (raw == "")
            return 2

        if (raw == "0")
            return 0

        if (SubStr(raw, -1) == "%") {
            numText := SubStr(raw, 1, StrLen(raw) - 1)

            if RegExMatch(numText, "^\d+(\.\d+)?$") {
                screenWidth := SysGet(78)
                val := screenWidth * Number(numText) / 100
                return Max(0, Round(val))
            }

            return 2
        }

        if RegExMatch(raw, "^\d+(\.\d+)?$")
            return Max(0, Round(Number(raw)))

        return 2
    }

    static _RegionFps() {
        raw := Trim(IniFile.GetValue("Settings", "RegionFps", "30"))

        if (raw == "")
            return 30

        if IsInteger(raw)
            return Max(1, Min(240, Integer(raw)))

        return 30
    }

    static _ParseColor(raw, defaultColor) {
        orig := Trim(raw)

        if (orig == "")
            return defaultColor

        if (orig == "0")
            return -1

        if RegExMatch(orig, "i)^0x([0-9a-f]{6})$")
            return Integer(orig)

        hex := StrReplace(orig, "#")

        if RegExMatch(hex, "i)^[0-9a-f]{6}$")
            return Integer("0x" hex)

        if IsInteger(orig)
            return Integer(orig)

        return defaultColor
    }

    static _CopyRegion(ax, ay, bx, by) {
        left := Min(ax, bx)
        top := Min(ay, by)
        right := Max(ax, bx)
        bottom := Max(ay, by)

        lines := []

        modes := ["screen", "window", "client"]

        for mode in modes {
            m := MousePosTool._GetModeMetrics(mode)

            if !m.valid
                continue

            if m.absolute {
                pixL := left
                pixT := top
                pixR := right
                pixB := bottom

                relL := left - m.originX
                relT := top - m.originY
                relR := right - m.originX
                relB := bottom - m.originY
            } else {
                pixL := left - m.originX
                pixT := top - m.originY
                pixR := right - m.originX
                pixB := bottom - m.originY

                relL := pixL
                relT := pixT
                relR := pixR
                relB := pixB
            }

            lines.Push("Mouse([" pixL "," pixT "," pixR "," pixB ", centr, image.png],LButton," mode ")")
            lines.Push("Mouse([" pixL - m.right "," pixT - m.bottom "," pixR - m.right "," pixB - m.bottom ", centr, image.png],LButton," mode ")")

            pL := MousePosTool._Percent(relL, 0, m.width)
            pT := MousePosTool._Percent(relT, 0, m.height)
            pR := MousePosTool._Percent(relR, 0, m.width)
            pB := MousePosTool._Percent(relB, 0, m.height)

            lines.Push("Mouse([" pL "%," pT "%," pR "%," pB "%, centr, image.png],LButton," mode ")")
        }

        if (lines.Length == 0) {
            UI.DebugTip("CopyMouseMacros00: не удалось получить данные области")
            return
        }

        text := MousePosTool._JoinLines(lines)
        A_Clipboard := text

        MousePosTool._ShowCopyTip("область, вариантов: " lines.Length)
    }

    static _GetModeMetrics(mode) {
        if (mode == "screen") {
            left := SysGet(76)
            top := SysGet(77)
            width := SysGet(78)
            height := SysGet(79)

            return {
                valid: true,
                absolute: true,
                originX: left,
                originY: top,
                width: width,
                height: height,
                right: left + width,
                bottom: top + height
            }
        }

        if (mode == "window") {
            try {
                WinGetPos(&wx, &wy, &ww, &wh, "A")

                return {
                    valid: true,
                    absolute: false,
                    originX: wx,
                    originY: wy,
                    width: ww,
                    height: wh,
                    right: ww,
                    bottom: wh
                }
            }

            return {valid: false}
        }

        if (mode == "client") {
            try {
                WinGetClientPos(&cx, &cy, &cw, &ch, "A")

                return {
                    valid: true,
                    absolute: false,
                    originX: cx,
                    originY: cy,
                    width: cw,
                    height: ch,
                    right: cw,
                    bottom: ch
                }
            }

            return {valid: false}
        }

        return {valid: false}
    }

    static _BuildPointLine(pt, type, button) {
        xText := ""
        yText := ""

        if (type == 1) {
            xText := pt.x
            yText := pt.y
        } else if (type == 2) {
            xText := pt.x - pt.area.right
            yText := pt.y - pt.area.bottom
        } else if (type == 3) {
            xText := MousePosTool._Percent(pt.x, pt.area.left, pt.area.width) "%"
            yText := MousePosTool._Percent(pt.y, pt.area.top, pt.area.height) "%"
        }

        return "Mouse(" xText "," yText "," button "," pt.usedMode ")"
    }

    static _GetPointForMode(mode) {
        oldCoord := A_CoordModeMouse

        hasWin := false
        try hasWin := WinExist("A") != 0

        usedMode := mode

        if (mode != "screen" && !hasWin)
            usedMode := "screen"

        CoordMode("Mouse", usedMode)
        MouseGetPos(&x, &y)

        CoordMode("Mouse", oldCoord)

        area := MouseClickAction._GetAreaRect(usedMode)

        return {
            x: x,
            y: y,
            usedMode: usedMode,
            area: area,
            hasWin: hasWin
        }
    }

    static _Percent(pos, left, size) {
        if (size <= 0)
            return 0

        p := (pos - left) / size * 100
        p := Round(p)

        if (p < 0)
            p := 0

        if (p > 100)
            p := 100

        return p
    }

    static _JoinLines(lines) {
        out := ""

        for i, l in lines
            out .= (i > 1 ? "`n" : "") l

        return out
    }

    static _ShowCopyTip(text) {
        Toast.Show("Скопировано: " text, MousePosTool.CopyTipIndex, Timing.DEBUG_TIP_MS, , , "ok")
    }
}

class CopyMenu {
    static Active := false
    static Stage := 0
    static SelectedMode := ""
    static TipIndex := 17
    static MenuTimer := 0
    static ZeroWaitTimer := 0
    static ZeroWaiting := false
    static Registered := false

    static Open() {
        if CopyMenu.Active || CopyMenu.ZeroWaiting
            return
        if MousePosTool.RegionActive
            return

        CopyMenu.Active := true
        CopyMenu.Stage := 0
        CopyMenu.SelectedMode := ""

        CopyMenu._EnsureHotkeys()
        CopyMenu._EnableHotkeys()
        CopyMenu._ShowModeTip()

        CopyMenu.MenuTimer := () => CopyMenu._OnTimeout()
        SetTimer(CopyMenu.MenuTimer, -Config.Settings["CopyMenuTimeoutMs"])
    }

    static _EnsureHotkeys() {
        if CopyMenu.Registered
            return
        CopyMenu.Registered := true

        Loop 10 {
            digit := A_Index - 1
            try Hotkey("$" digit, CopyMenu._MakeDigitHandler(digit))
            try Hotkey("$Numpad" digit, CopyMenu._MakeDigitHandler(digit))
        }
        try Hotkey("$Escape", CopyMenu._MakeEscHandler())
    }

    static _MakeDigitHandler(digit) {
        return (*) => CopyMenu._OnDigit(digit)
    }

    static _MakeEscHandler() {
        return (*) => CopyMenu._Cancel()
    }

    static _EnableHotkeys() {
        Loop 10 {
            digit := A_Index - 1
            try Hotkey("$" digit, "On")
            try Hotkey("$Numpad" digit, "On")
        }
        try Hotkey("$Escape", "On")
    }

    static _DisableHotkeys() {
        Loop 10 {
            digit := A_Index - 1
            try Hotkey("$" digit, "Off")
            try Hotkey("$Numpad" digit, "Off")
        }
        try Hotkey("$Escape", "Off")
    }

    static _ShowModeTip() {
        Toast.Menu(CopyMenu.TipIndex, "Копирование координат", [
            ["1", "screen"],
            ["2", "window"],
            ["3", "client"],
            ["0", "все режимы, ещё раз 0 — область"]
        ], "Esc — отмена")
    }

    static _ShowTypeTip() {
        Toast.Menu(CopyMenu.TipIndex, "Выберите тип", [
            ["1", "обычные координаты"],
            ["2", "отрицательные"],
            ["3", "проценты"]
        ], "Esc — отмена")
    }

    static _OnDigit(digit) {
        ; Режим ожидания второго 0 (после копирования всех вариантов)
        if CopyMenu.ZeroWaiting {
            if (digit == 0) {
                CopyMenu._StopZeroWait()
                CopyMenu._Close()
                MousePosTool._CopyRegionToggle()
                return
            }
            ; Любая другая цифра во время ожидания — игнорируем
            return
        }

        if !CopyMenu.Active
            return

        ; Этап 0: выбор режима
        if (CopyMenu.Stage == 0) {
            if (digit == 0) {
                ; СРАЗУ копируем все варианты в буфер
                MousePosTool._CopyAll()

                ; Показываем подсказку про второй 0
                Toast.Rich(CopyMenu.TipIndex, [
                    {t: "title", text: "Скопированы все варианты"},
                    {t: "key", key: "0", text: "ещё раз — выделение области"}
                ], 0, "ok")

                ; Запускаем ожидание второго 0
                CopyMenu.ZeroWaiting := true
                CopyMenu.ZeroWaitTimer := () => CopyMenu._OnZeroTimeout()
                SetTimer(CopyMenu.ZeroWaitTimer, -Config.Settings["CopyMenuDoubleTapMs"])

                ; Останавливаем общий таймаут меню
                if (CopyMenu.MenuTimer != 0) {
                    SetTimer(CopyMenu.MenuTimer, 0)
                    CopyMenu.MenuTimer := 0
                }
                return
            }

            if (digit >= 1 && digit <= 3) {
                CopyMenu.SelectedMode := String(digit)
                CopyMenu.Stage := 1
                CopyMenu._ShowTypeTip()

                ; Перезапуск таймаута для второго выбора
                if (CopyMenu.MenuTimer != 0)
                    SetTimer(CopyMenu.MenuTimer, 0)
                CopyMenu.MenuTimer := () => CopyMenu._OnTimeout()
                SetTimer(CopyMenu.MenuTimer, -Config.Settings["CopyMenuTimeoutMs"])
                return
            }
            return
        }

        ; Этап 1: выбор типа
        if (CopyMenu.Stage == 1) {
            if (digit >= 1 && digit <= 3) {
                savedMode := CopyMenu.SelectedMode
                CopyMenu._Close()
                MousePosTool._CopySpecific(savedMode, String(digit))
                return
            }
            return
        }
    }

    static _OnZeroTimeout() {
        CopyMenu.ZeroWaiting := false
        CopyMenu.ZeroWaitTimer := 0
        CopyMenu._Close()
    }

    static _StopZeroWait() {
        if (CopyMenu.ZeroWaitTimer != 0) {
            SetTimer(CopyMenu.ZeroWaitTimer, 0)
            CopyMenu.ZeroWaitTimer := 0
        }
        CopyMenu.ZeroWaiting := false
    }

    static _OnTimeout() {
        CopyMenu._Close()
    }

    static _Cancel() {
        CopyMenu._Close()
    }

    static _Close() {
        if (CopyMenu.MenuTimer != 0) {
            SetTimer(CopyMenu.MenuTimer, 0)
            CopyMenu.MenuTimer := 0
        }
        CopyMenu._StopZeroWait()
        CopyMenu.Active := false
        CopyMenu.Stage := 0
        CopyMenu.SelectedMode := ""
        CopyMenu._DisableHotkeys()
        Toast.Hide(CopyMenu.TipIndex)
    }
}