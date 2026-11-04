; ============================================================================
;  Gestures.ahk
; ============================================================================

class Json {
    static Parse(text) {
        pos := 1
        Json.SkipWS(text, &pos)
        return Json.ParseValue(text, &pos)
    }

    static SkipWS(text, &pos) {
        len := StrLen(text)

        while (pos <= len) {
            ch := SubStr(text, pos, 1)

            if (ch == " " || ch == "`t" || ch == "`n" || ch == "`r")
                pos++
            else
                break
        }
    }

    static ParseValue(text, &pos) {
        Json.SkipWS(text, &pos)

        ch := SubStr(text, pos, 1)

        if (ch == "{")
            return Json.ParseObject(text, &pos)

        if (ch == "[")
            return Json.ParseArray(text, &pos)

        if (ch == '"')
            return Json.ParseString(text, &pos)

        if (SubStr(text, pos, 4) == "true") {
            pos += 4
            return true
        }

        if (SubStr(text, pos, 5) == "false") {
            pos += 5
            return false
        }

        if (SubStr(text, pos, 4) == "null") {
            pos += 4
            return ""
        }

        return Json.ParseNumber(text, &pos)
    }

    static ParseObject(text, &pos) {
        obj := Map()
        pos++

        Json.SkipWS(text, &pos)

        if (SubStr(text, pos, 1) == "}") {
            pos++
            return obj
        }

        Loop {
            Json.SkipWS(text, &pos)
            key := Json.ParseString(text, &pos)

            Json.SkipWS(text, &pos)

            if (SubStr(text, pos, 1) != ":")
                throw Error("JSON: ожидается ':'")

            pos++

            value := Json.ParseValue(text, &pos)
            obj[key] := value

            Json.SkipWS(text, &pos)

            ch := SubStr(text, pos, 1)

            if (ch == ",") {
                pos++
                continue
            }

            if (ch == "}") {
                pos++
                break
            }

            throw Error("JSON: некорректный объект")
        }

        return obj
    }

    static ParseArray(text, &pos) {
        arr := []
        pos++

        Json.SkipWS(text, &pos)

        if (SubStr(text, pos, 1) == "]") {
            pos++
            return arr
        }

        Loop {
            value := Json.ParseValue(text, &pos)
            arr.Push(value)

            Json.SkipWS(text, &pos)

            ch := SubStr(text, pos, 1)

            if (ch == ",") {
                pos++
                continue
            }

            if (ch == "]") {
                pos++
                break
            }

            throw Error("JSON: некорректный массив")
        }

        return arr
    }

    static ParseString(text, &pos) {
        if (SubStr(text, pos, 1) != '"')
            throw Error("JSON: ожидается строка")

        pos++

        out := ""
        len := StrLen(text)

        while (pos <= len) {
            ch := SubStr(text, pos, 1)

            if (ch == '"') {
                pos++
                return out
            }

            if (ch == "\") {
                pos++
                esc := SubStr(text, pos, 1)

                if (esc == "u") {
                    hex := SubStr(text, pos + 1, 4)
                    out .= Chr(Integer("0x" hex))
                    pos += 5
                    continue
                }

                if (esc == '"')
                    out .= Chr(34)
                else if (esc == "\")
                    out .= "\"
                else if (esc == "/")
                    out .= "/"
                else if (esc == "b")
                    out .= Chr(8)
                else if (esc == "f")
                    out .= Chr(12)
                else if (esc == "n")
                    out .= "`n"
                else if (esc == "r")
                    out .= "`r"
                else if (esc == "t")
                    out .= "`t"
                else
                    out .= esc

                pos++
                continue
            }

            out .= ch
            pos++
        }

        throw Error("JSON: незакрытая строка")
    }

    static ParseNumber(text, &pos) {
        if RegExMatch(SubStr(text, pos), "^-?(0|[1-9]\d*)(\.\d+)?([eE][+-]?\d+)?", &m) {
            pos += StrLen(m[0])
            return Number(m[0])
        }

        throw Error("JSON: некорректное число")
    }
}

class PatternConstructor {
    __New(differenceThreshold := 0, distanceThreshold := 0) {
        this.differenceThreshold := differenceThreshold
        this.distanceThreshold := distanceThreshold
        this.Clear()
    }

    Clear() {
        this._extracted := []
        this._hasPrevPoint := false
        this._hasPrevVector := false
        this._hasLastExtracted := false
        this._hasLastPoint := false

        this._prevX := 0
        this._prevY := 0

        this._lastExtractedX := 0
        this._lastExtractedY := 0

        this._lastX := 0
        this._lastY := 0

        this._prevVX := 0
        this._prevVY := 0
    }

    AddPoint(x, y) {
        changeIndicator := 0

        if !this._hasPrevPoint {
            this._lastExtractedX := x
            this._lastExtractedY := y

            this._prevX := x
            this._prevY := y

            this._hasPrevPoint := true
            this._hasLastExtracted := true
        } else {
            newVX := x - this._prevX
            newVY := y - this._prevY

            vectorDistance := Sqrt(newVX * newVX + newVY * newVY)

            if (vectorDistance > this.distanceThreshold) {
                if !this._hasPrevVector {
                    this._prevVX := newVX
                    this._prevVY := newVY
                    this._hasPrevVector := true
                } else {
                    vectorDifference := GestureMath.VectorDirectionDifference(
                        this._prevVX,
                        this._prevVY,
                        newVX,
                        newVY
                    )

                    if (Abs(vectorDifference) > this.differenceThreshold) {
                        this._extracted.Push([
                            this._prevX - this._lastExtractedX,
                            this._prevY - this._lastExtractedY
                        ])

                        this._prevVX := newVX
                        this._prevVY := newVY

                        this._lastExtractedX := this._prevX
                        this._lastExtractedY := this._prevY

                        changeIndicator++
                    }
                }

                this._prevX := x
                this._prevY := y

                changeIndicator++
            }
        }

        this._lastX := x
        this._lastY := y
        this._hasLastPoint := true

        return changeIndicator
    }

    GetPattern() {
        if !this._hasLastPoint || !this._hasLastExtracted
            return []

        pattern := []

        for v in this._extracted
            pattern.Push([v[1], v[2]])

        lastVector := [
            this._lastX - this._lastExtractedX,
            this._lastY - this._lastExtractedY
        ]

        if (lastVector[1] != 0 || lastVector[2] != 0)
            pattern.Push(lastVector)

        return pattern
    }
}

class GestureMath {
    static Pi := 3.141592653589793

    static ArcTan2(y, x) {
        if (x > 0)
            return ATan(y / x)

        if (x < 0) {
            if (y >= 0)
                return ATan(y / x) + GestureMath.Pi
            else
                return ATan(y / x) - GestureMath.Pi
        }

        if (y > 0)
            return GestureMath.Pi / 2

        if (y < 0)
            return -GestureMath.Pi / 2

        return 0
    }

    static VectorDirectionDifference(v1x, v1y, v2x, v2y) {
        angleDifference := GestureMath.ArcTan2(v1x, v1y) - GestureMath.ArcTan2(v2x, v2y)

        if (angleDifference > GestureMath.Pi)
            angleDifference -= 2 * GestureMath.Pi
        else if (angleDifference <= -GestureMath.Pi)
            angleDifference += 2 * GestureMath.Pi

        return angleDifference / GestureMath.Pi
    }

    static PatternMagnitude(pattern) {
        total := 0

        for v in pattern
            total += Sqrt(v[1] * v[1] + v[2] * v[2])

        return total
    }

    static OverlapProportion(minA, maxA, minB, maxB) {
        return Max(0, Min(maxA, maxB) - Max(minA, minB))
    }

    static SimilarityByProportion(patternA, patternB) {
        if (patternA.Length == 0 || patternB.Length == 0)
            return 1

        totalA := GestureMath.PatternMagnitude(patternA)
        totalB := GestureMath.PatternMagnitude(patternB)

        if (totalA <= 0 || totalB <= 0)
            return 1

        totalDifference := 0

        a := 1
        b := 1

        startA := 0
        startB := 0

        while (a <= patternA.Length && b <= patternB.Length) {
            vectorA := patternA[a]
            vectorB := patternB[b]

            magA := Sqrt(vectorA[1] * vectorA[1] + vectorA[2] * vectorA[2])
            magB := Sqrt(vectorB[1] * vectorB[1] + vectorB[2] * vectorB[2])

            if (magA == 0) {
                a++
                continue
            }

            if (magB == 0) {
                b++
                continue
            }

            propA := magA / totalA
            propB := magB / totalB

            endA := startA + propA
            endB := startB + propB

            overlap := GestureMath.OverlapProportion(startA, endA, startB, endB)

            if (endA > endB) {
                b++
                startB := endB
            } else if (endA < endB) {
                a++
                startA := endA
            } else {
                a++
                b++
                startA := endA
                startB := endB
            }

            diff := Abs(GestureMath.VectorDirectionDifference(vectorA[1], vectorA[2], vectorB[1], vectorB[2]))
            totalDifference += diff * overlap
        }

        return totalDifference
    }

    static SimilarityByDTW(patternA, patternB) {
        rows := patternA.Length
        columns := patternB.Length

        if (rows == 0 || columns == 0)
            return 1

        DTW := []

        Loop rows {
            row := []

            Loop columns
                row.Push(1e300)

            DTW.Push(row)
        }

        Loop rows {
            i := A_Index

            Loop columns {
                j := A_Index

                cost := Abs(GestureMath.VectorDirectionDifference(
                    patternA[i][1],
                    patternA[i][2],
                    patternB[j][1],
                    patternB[j][2]
                ))

                if (i > 1 && j > 1)
                    DTW[i][j] := cost + Min(DTW[i - 1][j], DTW[i][j - 1], DTW[i - 1][j - 1])
                else if (i > 1)
                    DTW[i][j] := cost + DTW[i - 1][j]
                else if (j > 1)
                    DTW[i][j] := cost + DTW[i][j - 1]
                else
                    DTW[i][j] := cost
            }
        }

        return DTW[rows][columns] / Max(rows, columns)
    }

    static GetClosestGestureName(pattern, candidateNames, maxDeviation, algorithm) {
        if (pattern.Length == 0)
            return ""

        best := ""

        if (algorithm == "strict") {
            lowest := maxDeviation

            for name, _ in candidateNames {
                gesture := GestureStore.Get(name)

                if !gesture
                    continue

                difference := GestureMath.SimilarityByProportion(pattern, gesture.pattern)

                if (difference < lowest) {
                    lowest := difference
                    best := name
                }
            }

            return best
        }

        if (algorithm == "shape-independent") {
            lowest := maxDeviation

            for name, _ in candidateNames {
                gesture := GestureStore.Get(name)

                if !gesture
                    continue

                difference := GestureMath.SimilarityByDTW(pattern, gesture.pattern)

                if (difference < lowest) {
                    lowest := difference
                    best := name
                }
            }

            return best
        }

        lowest := 1e300

        for name, _ in candidateNames {
            gesture := GestureStore.Get(name)

            if !gesture
                continue

            differenceByDTW := GestureMath.SimilarityByDTW(pattern, gesture.pattern)

            if (differenceByDTW > maxDeviation)
                continue

            differenceByProportion := GestureMath.SimilarityByProportion(pattern, gesture.pattern)
            difference := differenceByDTW + differenceByProportion

            if (difference < lowest) {
                lowest := difference
                best := name
            }
        }

        return best
    }
}

class GestureStore {
    static Gestures := Map()

    static Load(folder) {
        GestureStore.Gestures := Map()

        if (folder == "")
            folder := "Gestures"

        folder := PathUtil.Resolve(folder)

        if !DirExist(folder)
            return

        Loop Files folder "\Gesture*.gst" {
            try {
                text := FileRead(A_LoopFileFullPath, "UTF-8")
                parsed := Json.Parse(text)

                fileBase := GestureStore._FileBaseName(A_LoopFileName)

                name := fileBase
                label := ""
                pattern := []

                if (Type(parsed) == "Map") {
                    if parsed.Has("name") {
                        tmpName := Trim(String(parsed["name"]))
                        if (tmpName != "")
                            name := tmpName
                    }

                    if parsed.Has("label")
                        label := parsed["label"]

                    if parsed.Has("pattern")
                        pattern := parsed["pattern"]
                } else if (Type(parsed) == "Array") {
                    pattern := parsed
                }

                pattern := GestureStore.NormalizePattern(pattern)

                if (pattern.Length == 0)
                    continue

                GestureStore.Add(name, label, pattern)

                upperMain := StrUpper(name)
                upperFile := StrUpper(fileBase)

                if (upperFile != upperMain && GestureStore.Gestures.Has(upperMain))
                    GestureStore.Gestures[upperFile] := GestureStore.Gestures[upperMain]
            } catch as e {
                Logger.Error("GestureStore", "Ошибка загрузки '" A_LoopFileFullPath "': " e.Message)
            }
        }
    }

    static _FileBaseName(fileName) {
        dotPos := InStr(fileName, ".", , -1)

        if (dotPos > 0)
            return SubStr(fileName, 1, dotPos - 1)

        return fileName
    }

    static NormalizePattern(p) {
        out := []

        if (Type(p) != "Array")
            return out

        for v in p {
            if (Type(v) == "Array" && v.Length >= 2 && IsNumber(v[1]) && IsNumber(v[2])) {
                x := Number(v[1])
                y := Number(v[2])

                if (x != 0 || y != 0)
                    out.Push([x, y])
            }
        }

        return out
    }

    static Add(name, label, pattern) {
        name := Trim(String(name))

        if (name == "")
            return

        upper := StrUpper(name)

        obj := {
            name: name,
            label: label,
            pattern: pattern
        }

        GestureStore.Gestures[upper] := obj

        if RegExMatch(upper, "^GESTURE0*(\d+)$", &m) {
            alias := "GESTURE" Integer(m[1])

            if !GestureStore.Gestures.Has(alias)
                GestureStore.Gestures[alias] := obj
        }
    }

    static Get(name) {
        upper := StrUpper(Trim(String(name)))

        if GestureStore.Gestures.Has(upper)
            return GestureStore.Gestures[upper]

        if RegExMatch(upper, "^GESTURE0*(\d+)$", &m) {
            alias := "GESTURE" Integer(m[1])

            if GestureStore.Gestures.Has(alias)
                return GestureStore.Gestures[alias]
        }

        return false
    }
}

class GestureKey {
    static ButtonAliases := Map(
        "lbutton", "LButton",
        "rbutton", "RButton",
        "mbutton", "MButton"
    )

    static IsGestureKey(key) {
        return RegExMatch(key, "i)(^|\+)Gesture")
    }

    static Parse(key) {
        base := key

        if RegExMatch(base, "i)^(.*?)(_l[a-z]\d*)$", &m)
            base := m[1]

        parts := StrSplit(base, "+")

        mods := Map("Ctrl", false, "Alt", false, "Shift", false, "Win", false)
        button := ""
        gesture := ""

        for p in parts {
            t := Trim(p)
            low := StrLower(t)

            if KeyCombo.NameAliases.Has(low) {
                mods[KeyCombo.NameAliases[low]] := true
                continue
            }

            if GestureKey.ButtonAliases.Has(low) {
                button := GestureKey.ButtonAliases[low]
                continue
            }

            if RegExMatch(t, "i)^Gesture") {
                gesture := t
                continue
            }
        }

        modsStr := ""

        for name in KeyCombo.ModOrder {
            if mods[name]
                modsStr .= name "+"
        }

        if (modsStr != "")
            modsStr := SubStr(modsStr, 1, StrLen(modsStr) - 1)

        return {
            isGesture: gesture != "",
            gestureName: gesture,
            button: button,
            mods: modsStr
        }
    }

    static Build(mods, button, gestureName) {
        key := ""

        if (mods != "")
            key .= mods "+"

        if (button != "")
            key .= button "+"

        key .= gestureName

        return KeyCombo.Normalize(key)
    }
}

class GestureResolver {
    static Cache := Map()
    static CacheTtlMs := 120

    static GetCandidateGestureNames(button, mods) {
        cacheKey := button "|" mods "|" WinExist("A") "|" GestureResolver.LayerSig()

        if GestureResolver.Cache.Has(cacheKey) {
            entry := GestureResolver.Cache[cacheKey]

            if (A_TickCount - entry.tick < GestureResolver.CacheTtlMs)
                return entry.names
        }

        names := GestureResolver._Scan(button, mods)

        GestureResolver.Cache[cacheKey] := {
            tick: A_TickCount,
            names: names
        }

        if (GestureResolver.Cache.Count > 200)
            GestureResolver.Cache := Map()

        return names
    }

    static _Scan(button, mods) {
        names := Map()

        suffixes := GestureResolver.ActiveSuffixes()

        for mapObj in GestureResolver.CurrentMaps() {
            for key, _ in mapObj.mp {
                if RegExMatch(key, "i)^(.*?)(_l[a-z]\d*)$", &m) {
                    base := m[1]
                    suffix := m[2]
                } else {
                    base := key
                    suffix := ""
                }

                if !GestureResolver._HasValue(suffixes, suffix)
                    continue

                if mapObj.isDefault && ProfileStore.IsPolicyDisabledForSuffix(mapObj.policy, suffix)
                    continue

                if !GestureKey.IsGestureKey(base)
                    continue

                gk := GestureKey.Parse(base)

                if !gk.isGesture
                    continue

                if (gk.button != button)
                    continue

                if (gk.mods != mods)
                    continue

                names[gk.gestureName] := true
            }
        }

        return names
    }

    static CurrentMaps() {
        maps := []
        activeExe := ""
        try activeExe := WinGetProcessName("A")
        activeExeKey := StrLower(activeExe)
        subEntries := ContextResolver.FindMatchingSubProfileEntries(activeExeKey)
        for subEntry in subEntries {
            maps.Push({mp: subEntry.profile, isDefault: false, policy: ""})
        }
        maps.Push({mp: ProfileStore.GetActive(), isDefault: false, policy: ""})
        firstEntry := (subEntries.Length > 0) ? subEntries[1] : ""
        options := ProfileStore.GetEffectiveOptions(activeExeKey, IsObject(firstEntry) ? firstEntry.sectionKey : "")
        if !options.NoGesture.all
            maps.Push({mp: ProfileStore.GetDefault(), isDefault: true, policy: options.NoGesture})
        return maps
    }

    static ActiveSuffixes() {
        if !Layers.AnyActive()
            return [""]

        suffixes := []

        for letter in Layers.TriggersList {
            state := Layers.States[letter]

            if (state.level > 0)
                suffixes.Push(Layers.SuffixFor(letter, state.level))
        }

        if (suffixes.Length == 0)
            return [""]

        return suffixes
    }

    static LayerSig() {
        s := ""

        for letter in Layers.TriggersList {
            state := Layers.States[letter]

            if (state.level > 0)
                s .= letter state.level ";"
        }

        return s
    }

    static _HasValue(arr, val) {
        for v in arr {
            if (v == val)
                return true
        }
        return false
    }
}

class GestureActions {
    static Execute(spec, keyLabel, suffix) {
        if (spec.value == "")
            return

        OverlayBridge.Route(keyLabel, spec.mode, spec.value, suffix)
        released := GestureActions.PrepareGestureModifiers(keyLabel)

        if InputRouter._ExecuteSpecialCommandIfAny(spec.value) {
            GestureEngine.RestoreKeyboardModifiers(released)
            UI.DebugTip(keyLabel suffix " -> " spec.value)
            return
        }

        if (spec.mode == Mode.FileRun) {
            runMode := spec.HasProp("runMode") ? spec.runMode : ""
            FileRunner.TryRun(spec.value, runMode)
            GestureEngine.RestoreKeyboardModifiers(released)
            UI.DebugTip(keyLabel suffix " [gesture file] -> '" spec.value "'")
            return
        }

        if (spec.mode == Mode.MouseClick) {
            MouseClickAction.ExecuteSpec(spec.value)

            GestureEngine.RestoreKeyboardModifiers(released)
            UI.DebugTip(keyLabel suffix " [gesture mouse] -> '" spec.value "'")
            return
        }

        if (spec.mode == Mode.ConditionalMacro) {
            ConditionalMacros.RunFromGesture(spec.value, released, keyLabel, suffix)
            return
        }

        if AppLauncher.TryActivate(spec.value) {
            GestureEngine.RestoreKeyboardModifiers(released)
            UI.DebugTip(keyLabel suffix " [gesture app] -> '" spec.value "'")
            return
        }

        if (spec.mode == Mode.Macro) {
            GestureActions.RunMacro(spec.value, released, keyLabel, suffix)
            return
        }

        if (spec.mode == Mode.TypeText) {
            KeySender.SendText(spec.value, 1, 0)

            GestureEngine.RestoreKeyboardModifiers(released)
            UI.DebugTip(keyLabel suffix " [gesture text] -> '" spec.value "'")
            return
        }

        if (spec.mode == Mode.Hold) {
            KeySender.TargetDown(spec.value)
            Sleep(Timing.CLICK_HOLD_MS)
            KeySender.TargetUp(spec.value)

            GestureEngine.RestoreKeyboardModifiers(released)
            UI.DebugTip(keyLabel suffix " [gesture hold] -> '" spec.value "'")
            return
        }

        KeySender.ClickTarget(spec.value)

        GestureEngine.RestoreKeyboardModifiers(released)
        UI.DebugTip(keyLabel suffix " [gesture click] -> '" spec.value "'")
    }

    static PrepareGestureModifiers(keyLabel) {
        released := GestureEngine.ReleaseKeyboardModifiers()
        gestureMods := ""
        try {
            parsed := GestureKey.Parse(keyLabel)
            gestureMods := parsed.mods
        }
        if GestureEngine.ModifierReleaseRepeat
            GestureActions.ForceReleaseModifiers(gestureMods)
        if (GestureEngine.ModifierReleaseDelayMs > 0 && gestureMods != "")
            Sleep(GestureEngine.ModifierReleaseDelayMs)
        return released
    }

    static ForceReleaseModifiers(modsStr) {
        if (modsStr == "")
            return

        parts := StrSplit(modsStr, "+")

        Loop parts.Length {
            m := Trim(parts[parts.Length - A_Index + 1])

            if (m == "")
                continue

            if (m == "Win") {
                try Send("{Blind}{LWin up}")
                try Send("{Blind}{RWin up}")
            } else {
                try Send("{Blind}{" m " up}")
            }
        }
    }

    static RunMacro(raw, released, keyLabel, suffix) {
        macroSpec := MacroEngine.ParseLine(raw)

        ; Жест уже отпущен: бесконечные режимы [0]/[-1] → один раз
        if (macroSpec.loopCount == 0 || macroSpec.loopCount == -1)
            macroSpec.loopCount := 1

        ; Завершающий маркер удержания [Nx0]/[Nx-1] → один раз
        if (macroSpec.steps.Length > 0) {
            last := macroSpec.steps[macroSpec.steps.Length]
            if (last.type == "loopMarker" && last.repeatCount <= 0)
                last.repeatCount := 1
        }

        st := {
            forceStop: false,
            held: false
        }

        fn := () => GestureActions._RunMacroAndRestore(macroSpec, st, released)
        SetTimer(fn, -1)

        UI.DebugTip(keyLabel suffix " [gesture macro] -> '" raw "'")
    }

    static _RunMacroAndRestore(spec, st, released) {
        try {
            MacroEngine.RunSpec(spec, st)
        } finally {
            MacroEngine.ReleaseAllMacroHeld(st)
            GestureEngine.RestoreKeyboardModifiers(released)
        }
    }

    static _RunMacroSpec(spec, st) {
        MacroEngine.RunSpec(spec, st)
    }
}

class GestureEngine {
    static Discovered := false
    static ManagedButtons := Map()
    static HasNoButtonGestures := false

    static PollRunning := false
    static PollFn := 0

    static WheelHooksOn := false
    static WheelUpFn := 0
    static WheelDownFn := 0

    static LastEndTick := 0

    static NormalDownEntries := Map()
    static LastNormalClickTick := Map()

    static PollIntervalMs := 8
    static ModPollIntervalMs := 12
    static EndCooldownMs := 150
    static DoubleClickGuardMs := 0

    static ModifierReleaseRepeat := true
    static ModifierReleaseDelayMs := 30

    static S := {
        mode: "inactive",
        button: "",
        mods: "",
        requiredMods: "",
        startX: 0,
        startY: 0,
        lastX: 0,
        lastY: 0,
        passthrough: false,
        pattern: 0
    }

    static Discover() {
        GestureEngine.Discovered := true
        GestureEngine.ManagedButtons := Map()
        GestureEngine.HasNoButtonGestures := false

        if !Config.Settings["GestureEnabled"]
            return

        GestureEngine._ScanProfileMap(ProfileStore.GetDefault())

        for exeKey, profileMap in ProfileStore.Profiles
            GestureEngine._ScanProfileMap(profileMap)

        for exeKey, subList in ProfileStore.SubProfiles {
            for entry in subList
                GestureEngine._ScanProfileMap(entry.profile)
        }
    }

    static _ScanProfileMap(profileMap) {
        for key, _ in profileMap {
            base := key

            if RegExMatch(base, "i)^(.*?)(_l[a-z]\d*)$", &m)
                base := m[1]

            if !GestureKey.IsGestureKey(base)
                continue

            gk := GestureKey.Parse(base)

            if !gk.isGesture
                continue

            if (gk.button != "")
                GestureEngine.ManagedButtons[gk.button] := true
            else
                GestureEngine.HasNoButtonGestures := true
        }
    }

    static Setup() {
        if !Config.Settings["GestureEnabled"]
            return

        GestureEngine.PollIntervalMs := GestureEngine._ReadNumber("GesturePollMs", 8)
        GestureEngine.ModPollIntervalMs := GestureEngine._ReadNumber("GestureModPollMs", 12)
        GestureEngine.EndCooldownMs := GestureEngine._ReadNumber("GestureEndCooldownMs", 150)
        GestureEngine.DoubleClickGuardMs := GestureEngine._ReadNumber("GestureDoubleClickGuardMs", 0)

        GestureEngine.ModifierReleaseRepeat := (Config._ReadBool("GestureModifierReleaseRepeat", 1) != 0)
        GestureEngine.ModifierReleaseDelayMs := Config._ReadInt("GestureModifierReleaseDelayMs", 30, 0, 10000)

        if IsSet(Timing)
            GestureResolver.CacheTtlMs := Max(1, Integer(Timing.GESTURE_RESOLVE_CACHE_MS))

        GestureStore.Load(Config.Settings["GestureFolder"])

        for btn, _ in GestureEngine.ManagedButtons {
            try {
                Hotkey("*" btn, GestureEngine._ButtonDownFactory(btn))
                Hotkey("*" btn " Up", GestureEngine._ButtonUpFactory(btn))
            } catch as e {
                Logger.Error("GestureEngine", "Не удалось зарегистрировать '" btn "': " e.Message)
            }
        }

        GestureEngine.WheelUpFn := (*) => GestureEngine.HandleWheel(true)
        GestureEngine.WheelDownFn := (*) => GestureEngine.HandleWheel(false)

        try {
            Hotkey("*WheelUp", GestureEngine.WheelUpFn, "Off")
            Hotkey("*WheelDown", GestureEngine.WheelDownFn, "Off")
        }

        GestureEngine.PollFn := () => GestureEngine.Poll()

        if GestureEngine.HasNoButtonGestures
            GestureEngine.EnsurePoll()
    }

    static _ButtonDownFactory(btn) {
        return (*) => GestureEngine.HandleButtonDown(btn)
    }

    static _ButtonUpFactory(btn) {
        return (*) => GestureEngine.HandleButtonUp(btn)
    }

    static IsManagedMouseButton(entry) {
        if !GestureEngine.Discovered
            return false

        low := StrLower(entry)

        for btn, _ in GestureEngine.ManagedButtons {
            if (StrLower(btn) == low)
                return true
        }

        return false
    }

    static EnsurePoll() {
        if GestureEngine.PollRunning
            return

        if (GestureEngine.PollFn == 0)
            GestureEngine.PollFn := () => GestureEngine.Poll()

        interval := GestureEngine.HasNoButtonGestures ? GestureEngine.ModPollIntervalMs : GestureEngine.PollIntervalMs

        SetTimer(GestureEngine.PollFn, interval)

        GestureEngine.PollRunning := true
    }

    static StopPollIfIdle() {
        if !GestureEngine.PollRunning
            return

        if (GestureEngine.S.mode == "inactive" && !GestureEngine.HasNoButtonGestures) {
            SetTimer(GestureEngine.PollFn, 0)
            GestureEngine.PollRunning := false
        }
    }

    static EnableWheelHooks() {
        if GestureEngine.WheelHooksOn
            return

        try {
            Hotkey("*WheelUp", GestureEngine.WheelUpFn, "On")
            Hotkey("*WheelDown", GestureEngine.WheelDownFn, "On")
        }

        GestureEngine.WheelHooksOn := true
    }

    static DisableWheelHooks() {
        if !GestureEngine.WheelHooksOn
            return

        try {
            Hotkey("*WheelUp", GestureEngine.WheelUpFn, "Off")
            Hotkey("*WheelDown", GestureEngine.WheelDownFn, "Off")
        }

        GestureEngine.WheelHooksOn := false
    }

    static HandleButtonDown(btn) {
        if !Config.Settings["GestureEnabled"] {
            GestureEngine.FallbackNormalDown(btn, "")
            return
        }

        s := GestureEngine.S

        if (GestureEngine.DoubleClickGuardMs > 0 && s.mode == "inactive" && GestureEngine.LastNormalClickTick.Has(btn)) {
            if (A_TickCount - GestureEngine.LastNormalClickTick[btn] <= GestureEngine.DoubleClickGuardMs) {
                s.mode := "passthrough"
                s.button := btn

                OverlayBridge.Gest("passthru", btn, "", "", "защита двойного клика")
                GestureEngine.SendMouseButton(btn, "down")
                return
            }
        }

        if (s.mode != "inactive") {
            if (s.button == btn) {
                stillHeld := false

                try {
                    stillHeld := GetKeyState(btn, "P")
                }

                if stillHeld
                    return

                GestureEngine.Abort()
            } else {
                GestureEngine.Abort()
            }
        }

        mods := GestureEngine.SnapshotHeldMods()
        candidates := GestureResolver.GetCandidateGestureNames(btn, mods)

        if (candidates.Count == 0) {
            GestureEngine.FallbackNormalDown(btn, mods)
            return
        }

        pt := GestureEngine.GetCursorPos()

        s.mode := "pendingMouse"
        s.button := btn
        s.mods := mods
        s.requiredMods := ""

        s.startX := pt.x
        s.startY := pt.y
        s.lastX := pt.x
        s.lastY := pt.y

        s.passthrough := false

        s.pattern := PatternConstructor(
            Config.Settings["GestureDifferenceThreshold"],
            Config.Settings["GesturePatternDistanceThreshold"]
        )

        GestureEngine.NormalDownEntries[btn] := GestureEngine.FindNormalEntry(btn, mods)

        OverlayBridge.Gest("pend", btn, mods, "", "кнопка перехвачена, ждём движение; кандидатов: " candidates.Count)
        GestureEngine.EnableWheelHooks()
        GestureEngine.EnsurePoll()
    }

    static HandleButtonUp(btn) {
        s := GestureEngine.S

        if (s.mode == "passthrough" && s.button == btn) {
            s.mode := "inactive"
            s.button := ""

            GestureEngine.SendMouseButton(btn, "up")

            if (GestureEngine.DoubleClickGuardMs > 0)
                GestureEngine.LastNormalClickTick[btn] := A_TickCount

            GestureEngine.StopPollIfIdle()
            return
        }

        if ((s.mode == "pendingMouse" || s.mode == "activeMouse") && s.button == btn) {
            GestureEngine.DisableWheelHooks()

            if (s.mode == "pendingMouse") {
                s.mode := "inactive"

                GestureEngine.StopPollIfIdle()
                GestureEngine.PerformNormalClick(btn)
                return
            }

            GestureEngine.TerminateActiveGesture()
            return
        }

        entry := btn

        if GestureEngine.NormalDownEntries.Has(btn) {
            entry := GestureEngine.NormalDownEntries[btn]
            GestureEngine.NormalDownEntries.Delete(btn)
        }

        if !InputRouter.RState.Has(entry) && InputRouter.RState.Has(btn)
            entry := btn

        if InputRouter.RState.Has(entry)
            InputRouter.OnRealKeyUp(entry)

        if (GestureEngine.DoubleClickGuardMs > 0 && entry == btn)
            GestureEngine.LastNormalClickTick[btn] := A_TickCount
    }

    static HandleWheel(isUp) {
        s := GestureEngine.S

        if (s.mode == "pendingMouse") {
            GestureEngine.DisableWheelHooks()

            btn := s.button

            s.mode := "passthrough"
            s.button := btn

            if GestureEngine.NormalDownEntries.Has(btn)
                GestureEngine.NormalDownEntries.Delete(btn)

            GestureEngine.SendMouseButton(btn, "down")
            SendInput(isUp ? "{WheelUp}" : "{WheelDown}")

            GestureEngine.StopPollIfIdle()
            return
        }

        if (s.mode == "activeMouse") {
            return
        }

        SendInput(isUp ? "{WheelUp}" : "{WheelDown}")
    }

    static Poll() {
        s := GestureEngine.S

        if (s.mode == "inactive") {
            if GestureEngine.HasNoButtonGestures
                GestureEngine.TryStartModifierGesture()
            else
                GestureEngine.StopPollIfIdle()

            return
        }

        if (s.mode == "passthrough")
            return

        pt := GestureEngine.GetCursorPos()

        if (s.mode == "pendingMouse") {
            if !GetKeyState(s.button, "P") {
                GestureEngine.HandleButtonUp(s.button)
                return
            }

            if (GestureEngine.Distance(s.startX, s.startY, pt.x, pt.y) > Config.Settings["GestureDistanceThreshold"])
                GestureEngine.BeginActive(pt.x, pt.y)

            return
        }

        if (s.mode == "pendingMods") {
            if !GestureEngine.ModsStillHeld(s.requiredMods) {
                s.mode := "inactive"
                GestureEngine.LastEndTick := A_TickCount

                GestureEngine.StopPollIfIdle()
                return
            }

            if (GestureEngine.Distance(s.startX, s.startY, pt.x, pt.y) > Config.Settings["GestureDistanceThreshold"])
                GestureEngine.BeginActive(pt.x, pt.y)

            return
        }

        if (s.mode == "activeMouse") {
            if !GetKeyState(s.button, "P") {
                GestureEngine.TerminateActiveGesture()
                return
            }
        }

        if (s.mode == "activeMods") {
            if !GestureEngine.ModsStillHeld(s.requiredMods) {
                GestureEngine.TerminateActiveGesture()
                return
            }
        }

        if (s.mode == "activeMouse" || s.mode == "activeMods") {
            if (pt.x != s.lastX || pt.y != s.lastY) {
                s.pattern.AddPoint(pt.x, pt.y)

                if Config.Settings["GestureTrace"] && IsSet(GestureTrace)
                    GestureTrace.UpdatePoint(pt.x, pt.y)

                s.lastX := pt.x
                s.lastY := pt.y
            }
        }
    }

    static TryStartModifierGesture() {
        s := GestureEngine.S

        if (s.mode != "inactive")
            return

        if (A_TickCount - GestureEngine.LastEndTick < GestureEngine.EndCooldownMs)
            return

        if GetKeyState("LButton", "P") || GetKeyState("RButton", "P") || GetKeyState("MButton", "P")
            return

        mods := GestureEngine.CurrentHeldMods()

        if (mods == "")
            return

        candidates := GestureResolver.GetCandidateGestureNames("", mods)

        if (candidates.Count == 0)
            return

        pt := GestureEngine.GetCursorPos()

        s.mode := "pendingMods"
        s.button := ""
        s.mods := mods
        s.requiredMods := mods

        s.startX := pt.x
        s.startY := pt.y
        s.lastX := pt.x
        s.lastY := pt.y

        s.passthrough := false

        s.pattern := PatternConstructor(
            Config.Settings["GestureDifferenceThreshold"],
            Config.Settings["GesturePatternDistanceThreshold"]
        )

        GestureEngine.EnsurePoll()
    }

    static BeginActive(currentX, currentY) {
        s := GestureEngine.S

        if (s.mode == "pendingMouse")
            s.mode := "activeMouse"
        else if (s.mode == "pendingMods")
            s.mode := "activeMods"
        else
            return

        OverlayBridge.Gest("begin", s.button, (s.mode == "activeMouse") ? s.mods : s.requiredMods, "", "порог движения пройден")
        s.pattern.Clear()
        s.pattern.AddPoint(s.startX, s.startY)
        s.pattern.AddPoint(currentX, currentY)

        s.lastX := currentX
        s.lastY := currentY

        if Config.Settings["GestureTrace"] && IsSet(GestureTrace) {
            GestureTrace.Initialize(s.startX, s.startY)
            GestureTrace.UpdatePoint(currentX, currentY)
        }
    }

    static TerminateActiveGesture() {
        s := GestureEngine.S

        if (s.mode != "activeMouse" && s.mode != "activeMods")
            return

        pattern := s.pattern.GetPattern()
        button := s.button
        mods := (s.mode == "activeMouse") ? s.mods : s.requiredMods

        s.mode := "inactive"

        GestureEngine.LastEndTick := A_TickCount
        GestureEngine.DisableWheelHooks()

        if IsSet(GestureTrace)
            GestureTrace.Terminate()

        GestureEngine.StopPollIfIdle()

        if (pattern.Length == 0) {
            OverlayBridge.Gest("nomatch", button, mods, "", "пустой путь")
            return
        }

        candidates := GestureResolver.GetCandidateGestureNames(button, mods)

        if (candidates.Count == 0) {
            OverlayBridge.Gest("nomatch", button, mods, "", "нет кандидатов (профиль/слой изменились?)")
            return
        }

        gestureName := GestureMath.GetClosestGestureName(
            pattern,
            candidates,
            Config.Settings["GestureDeviationTolerance"],
            Config.Settings["GestureMatchingAlgorithm"]
        )

        if (gestureName == "") {
            OverlayBridge.Gest("nomatch", button, mods, "", "не распознан, сегментов: " pattern.Length ", кандидатов: " candidates.Count)
            return
        }

        fullGestureKey := GestureKey.Build(mods, button, gestureName)

        res := TargetResolver.Resolve(fullGestureKey)

        if (res.value == "") {
            OverlayBridge.Gest("nomatch", button, mods, gestureName, "жест распознан, но привязки нет")
            return
        }

        OverlayBridge.Gest("match", button, mods, gestureName, fullGestureKey)

        if (res.letter != "")
            Layers.ConsumeLevel(res.letter)

        spec := TargetResolver.ParseSpec(res.value)

        suffix := (res.letter != "") ? Layers.SuffixFor(res.letter, res.lvl) : ""

        GestureActions.Execute(spec, fullGestureKey, suffix)
    }

    static Abort() {
        s := GestureEngine.S

        if (s.mode != "inactive")
            OverlayBridge.Gest("abort", s.button, s.mods, "", "режим " s.mode)

        s.mode := "inactive"
        s.button := ""
        s.mods := ""
        s.requiredMods := ""
        s.passthrough := false
        s.pattern := 0

        GestureEngine.LastEndTick := A_TickCount
        GestureEngine.NormalDownEntries := Map()

        GestureEngine.DisableWheelHooks()

        if IsSet(GestureTrace)
            GestureTrace.Terminate()

        GestureEngine.StopPollIfIdle()
    }

    static HardReset() {
        s := GestureEngine.S

        try {
            if (s.mode == "passthrough" && s.button != "")
                GestureEngine.SendMouseButton(s.button, "up")
        }

        GestureEngine.NormalDownEntries := Map()

        try GestureEngine.Abort()
    }

    static FallbackNormalDown(btn, mods) {
        entry := GestureEngine.FindNormalEntry(btn, mods)

        if !InputRouter.RState.Has(entry)
            entry := btn

        if InputRouter.RState.Has(entry) {
            GestureEngine.NormalDownEntries[btn] := entry
            InputRouter._ProcessRealKeyDown(entry)
            return
        }

        GestureEngine.S.mode := "passthrough"
        GestureEngine.S.button := btn

        GestureEngine.SendMouseButton(btn, "down")
    }

    static PerformNormalClick(btn) {
        OverlayBridge.Gest("click", btn, "", "", "движения не было - обычный клик")
        entry := btn

        if GestureEngine.NormalDownEntries.Has(btn) {
            entry := GestureEngine.NormalDownEntries[btn]
            GestureEngine.NormalDownEntries.Delete(btn)
        }

        if !InputRouter.RState.Has(entry)
            return

        InputRouter._ProcessRealKeyDown(entry)
        InputRouter.OnRealKeyUp(entry)

        if (GestureEngine.DoubleClickGuardMs > 0 && entry == btn)
            GestureEngine.LastNormalClickTick[btn] := A_TickCount
    }

    static FindNormalEntry(btn, mods) {
        used := (mods != "") ? mods "+" btn : btn
        norm := KeyCombo.Normalize(used)

        if InputRouter.RState.Has(norm)
            return norm

        if (mods != "" && !Layers.AnyActive()) {
            if InputRouter.RState.Has(btn)
                return btn
        }

        return btn
    }

    static SendMouseButton(btn, state) {
        low := StrLower(btn)

        clickName := "left"

        if (low == "rbutton")
            clickName := "right"
        else if (low == "mbutton")
            clickName := "middle"
        else if (low == "xbutton1")
            clickName := "X1"
        else if (low == "xbutton2")
            clickName := "X2"

        try Click(clickName, 1, state)
    }

    static GetCursorPos() {
        pt := Buffer(8, 0)

        DllCall("GetCursorPos", "Ptr", pt)

        return {
            x: NumGet(pt, 0, "Int"),
            y: NumGet(pt, 4, "Int")
        }
    }

    static Distance(x1, y1, x2, y2) {
        return Sqrt((x2 - x1) ** 2 + (y2 - y1) ** 2)
    }

    static CurrentHeldMods() {
        modsStr := ""

        if GetKeyState("Ctrl", "P")
            modsStr .= "Ctrl+"

        if GetKeyState("Alt", "P")
            modsStr .= "Alt+"

        if GetKeyState("Shift", "P")
            modsStr .= "Shift+"

        if (GetKeyState("LWin", "P") || GetKeyState("RWin", "P"))
            modsStr .= "Win+"

        if (modsStr != "")
            modsStr := SubStr(modsStr, 1, StrLen(modsStr) - 1)

        return modsStr
    }
    
    static SnapshotHeldMods() {
        modsStr := ""
        if GetKeyState("Ctrl")
            modsStr .= "Ctrl+"
        if GetKeyState("Alt")
            modsStr .= "Alt+"
        if GetKeyState("Shift")
            modsStr .= "Shift+"
        if (GetKeyState("LWin") || GetKeyState("RWin"))
            modsStr .= "Win+"
        if (modsStr != "")
            modsStr := SubStr(modsStr, 1, StrLen(modsStr) - 1)
        return modsStr
    }

    static ModsStillHeld(requiredMods) {
        if (requiredMods == "")
            return false

        for m in StrSplit(requiredMods, "+") {
            m := Trim(m)

            if (m == "")
                continue

            if (m == "Win") {
                if !(GetKeyState("LWin", "P") || GetKeyState("RWin", "P"))
                    return false
            } else {
                if !GetKeyState(m, "P")
                    return false
            }
        }

        return true
    }

    static ReleaseKeyboardModifiers() {
        released := []

        keys := ["Ctrl", "Alt", "Shift", "LWin", "RWin"]

        for k in keys {
            try {
                if GetKeyState(k, "P") {
                    Send("{Blind}{" k " up}")
                    released.Push(k)
                }
            }
        }

        return released
    }

    static RestoreKeyboardModifiers(released) {
        for k in released {
            try {
                if GetKeyState(k, "P")
                    Send("{Blind}{" k " down}")
            }
        }
    }

    static _ReadNumber(key, fallback) {
        raw := Trim(IniFile.GetValue("Settings", key, ""))

        if (raw == "")
            return fallback

        if !RegExMatch(raw, "^-?\d+(\.\d+)?$")
            return fallback

        return Number(raw)
    }
}