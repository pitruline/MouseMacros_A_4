#Warn All, Off
; ============================================================================
;  InputRouting.ahk
; ============================================================================

class MouseRouter {
    static States := Map()

    static MouseNames := Map(
        "lbutton", true,
        "rbutton", true,
        "mbutton", true,
        "xbutton1", true,
        "xbutton2", true
    )

    static IsMouseButton(name) {
        low := StrLower(Trim(name))
        return MouseRouter.MouseNames.Has(low)
    }

    static SetupButton(btn) {
        if !MouseRouter.States.Has(btn) {
            MouseRouter.States[btn] := {
                btn: btn,
                physicalDown: false,
                syntheticDown: false,
                pendingRelease: false,
                lastDownTime: 0,
                lastUpTime: 0,
                releaseTimerFn: 0,
                held: false,
                handled: false,
                passthrough: false,
                mode: Mode.Click,
                target: "",
                extraMods: [],
                macroThreadFn: 0,
                forceStop: false
            }
        }

        try {
            Hotkey("*" btn, MouseRouter._MakeDownHandler(btn))
            Hotkey("*" btn " Up", MouseRouter._MakeUpHandler(btn))
        } catch as e {
            UiDialog.MsgBox("Не удалось зарегистрировать кнопку мыши '" btn "'`n" e.Message, "MouseMacros", "Iconx")
        }
    }

    static _MakeDownHandler(btn) {
        return (*) => MouseRouter.OnButtonDown(btn)
    }

    static _MakeUpHandler(btn) {
        return (*) => MouseRouter.OnButtonUp(btn)
    }

    static _ReleaseTimerFactory(btn) {
        return () => MouseRouter.OnReleaseTimer(btn)
    }

    static SendMouseButton(btn, state) {
        low := StrLower(btn)

        clickName := "left"

        if (low == "lbutton")
            clickName := "left"
        else if (low == "rbutton")
            clickName := "right"
        else if (low == "mbutton")
            clickName := "middle"
        else if (low == "xbutton1")
            clickName := "X1"
        else if (low == "xbutton2")
            clickName := "X2"

        try {
            Click(clickName, 1, state)
        } catch {
            try Click(clickName " " state)
        }
    }

    static OnButtonDown(btn) {
        st := MouseRouter.States[btn]
        now := A_TickCount

        debounce := Config.GetDebounce(btn)

        if (st.syntheticDown) {
            st.physicalDown := true
            return
        }

        if (st.lastDownTime != 0 && now - st.lastDownTime < debounce)
            return

        if (st.lastUpTime != 0 && now - st.lastUpTime < debounce)
            return

        st.lastDownTime := now
        st.physicalDown := true
        st.syntheticDown := true
        st.pendingRelease := false

        if (st.releaseTimerFn != 0) {
            SetTimer(st.releaseTimerFn, 0)
            st.releaseTimerFn := 0
        }

        MouseRouter.StartAction(btn, st)
    }

    static OnButtonUp(btn) {
        st := MouseRouter.States[btn]

        if (!st.syntheticDown) {
            st.physicalDown := false
            st.lastUpTime := A_TickCount
            return
        }

        st.physicalDown := false

        debounce := Config.GetDebounce(btn)

        if (debounce <= 0) {
            MouseRouter.ReleaseAction(btn)
            return
        }

        if (st.releaseTimerFn != 0)
            SetTimer(st.releaseTimerFn, 0)

        st.releaseTimerFn := MouseRouter._ReleaseTimerFactory(btn)
        st.pendingRelease := true

        SetTimer(st.releaseTimerFn, -debounce)
    }

    static OnReleaseTimer(btn) {
        st := MouseRouter.States[btn]

        st.releaseTimerFn := 0
        st.pendingRelease := false

        if (!st.syntheticDown)
            return

        if (!st.physicalDown) {
            MouseRouter.ReleaseAction(btn)
            return
        }

        phys := false
        try phys := GetKeyState(btn, "P")

        if (!phys) {
            st.physicalDown := false
            MouseRouter.ReleaseAction(btn)
            return
        }

        st.pendingRelease := true
        st.releaseTimerFn := MouseRouter._ReleaseTimerFactory(btn)

        SetTimer(
            st.releaseTimerFn,
            -Max(Config.GetDebounce(btn) * Timing.RELEASE_POLL_MULTIPLIER, Timing.RELEASE_POLL_FLOOR_MS)
        )
    }

    static ReleaseAction(btn) {
        st := MouseRouter.States[btn]

        if (st.releaseTimerFn != 0) {
            SetTimer(st.releaseTimerFn, 0)
            st.releaseTimerFn := 0
        }

        st.pendingRelease := false

        wasSynthetic := st.syntheticDown

        st.syntheticDown := false
        st.physicalDown := false
        st.lastUpTime := A_TickCount
        st.held := false

        if (wasSynthetic) {
            OverlayBridge.Rel(btn, "up")
            if (st.passthrough)
                MouseRouter.SendMouseButton(btn, "up")
            else if (st.mode == Mode.Hold)
                KeySender.TargetUp(st.target, st)
        }

        st.target := ""
        st.mode := Mode.Click
        st.passthrough := false
        st.handled := false
    }

    static StopAll() {
        for btn, st in MouseRouter.States {
            st.forceStop := true

            ; Отпускаем всё, что макрос зажал через (клавиша)down.
            MacroEngine.ReleaseAllMacroHeld(st)

            if (st.syntheticDown) {
                MouseRouter.ReleaseAction(btn)
            } else {
                if (st.releaseTimerFn != 0) {
                    SetTimer(st.releaseTimerFn, 0)
                    st.releaseTimerFn := 0
                }

                st.pendingRelease := false
                st.physicalDown := false
                st.held := false
                st.handled := false
                st.passthrough := false
                st.mode := Mode.Click
                st.target := ""
            }
        }
    }

    static StartAction(btn, st) {
        st.forceStop := false
        st.held := true
        st.handled := true
        st.passthrough := false
        st.mode := Mode.Click
        st.target := ""
        st.extraMods := []

        modPrefix := TargetResolver.BuildHeldModifierPrefix()
        usedKey := (modPrefix != "") ? modPrefix . btn : btn

        res := {value: "", letter: "", lvl: 0}

        if (modPrefix != "") {
            res := TargetResolver.Resolve(usedKey)

            if (res.value == "" && !Layers.AnyActive()) {
                usedKey := btn
                res := TargetResolver.Resolve(btn)
            }
        } else {
            res := TargetResolver.Resolve(btn)
        }

        if (res.value == "") {
            if (Layers.AnyActive()) {
                OverlayBridge.Route(usedKey, "layerblock")
                st.held := false
                st.mode := Mode.Click
                UI.DebugTip(usedKey " -> (нет привязки на активном слое)")
                return
            }

            st.passthrough := true
            st.mode := Mode.Click
            st.held := true

            OverlayBridge.Route(usedKey, "passthrough")
            MouseRouter.SendMouseButton(btn, "down")

            UI.DebugTip(usedKey " -> (как обычно)")
            return
        }

        if (res.letter != "")
            Layers.ConsumeLevel(res.letter)

        spec := TargetResolver.ParseSpec(res.value)
        suffix := (res.letter != "") ? Layers.SuffixFor(res.letter, res.lvl) : ""

        kind := ActionDispatcher.Dispatch(spec, st, usedKey, suffix)

        if (kind != "macro" && kind != "hold")
            st.held := false
    }
}

class InputRouter {
    static FState := Map()
    static RState := Map()

    static Setup() {
        if IsSet(Logger) {
            try Logger.Init()
            try Logger.Startup()
        }

        if IsSet(GestureEngine) && !GestureEngine.Discovered
            GestureEngine.Discover()

        for entry in Config.InputKeys {
            if MouseRouter.IsMouseButton(entry) {
                if !(IsSet(GestureEngine) && GestureEngine.IsManagedMouseButton(entry))
                    MouseRouter.SetupButton(entry)

                continue
            }

            if !InputRouter.FState.Has(entry) {
                InputRouter.FState[entry] := {
                    held: false,
                    handled: false,
                    target: "",
                    fnUsed: false,
                    mode: Mode.Click,
                    extraMods: [],
                    macroThreadFn: 0,
                    forceStop: false,
                    releaseTimerFn: 0,
                    lastImpulse: 0,
                    macroAlive: false
                }
            }

            fnum := entry

            try {
                Hotkey("*" fnum, InputRouter._MakeImpulseHandler(fnum))
                ; Up импульсной клавиши глотаем: иначе «лишний» Up уходит в ОС рядом с зажатым Win.
                try Hotkey("*" fnum " Up", (*) => 0)
            } catch as e {
                UiDialog.MsgBox("Не удалось зарегистрировать '" fnum "'`n" e.Message, "MouseMacros", "Iconx")
            }
        }

        for letter, trig in Layers.TriggersMap {
            ahkSyntax := KeyCombo.ToAhkHotkeySyntax(trig)

            if (ahkSyntax == "")
                continue

            try {
                Hotkey("*" ahkSyntax, InputRouter._MakeLayerTriggerHandler(letter))
            } catch as e {
                UiDialog.MsgBox("Ошибка регистрации LayerTrigger '" trig "': " e.Message, "MouseMacros", "Iconx")
            }
        }

        scoped := (Trim(IniFile.GetValue("Settings", "ScopedRealKeys", "1")) != "0")
        InputRouter.BuildRealKeyScope()

        for entry in InputRouter.DiscoverRealKeyNames() {
            ahkKeyName := KeyCombo.ToAhkHotkeySyntax(entry)

            if (ahkKeyName == "")
                continue

            if !InputRouter.RState.Has(entry) {
                InputRouter.RState[entry] := {
                    held: false,
                    target: "",
                    mode: Mode.Click,
                    passthrough: false,
                    extraMods: [],
                    handled: false,
                    macroThreadFn: 0,
                    forceStop: false,
                    releaseTimerFn: 0,
                    lastReleaseTime: 0,
                    lastImpulse: 0
                }
            }

            if IsSet(GestureEngine) && GestureEngine.IsManagedMouseButton(entry)
                continue

            isWheel := InputRouter.IsWheelKey(entry)

            try {
                if scoped {
                    ; Клавиша перехватывается только там, где у неё есть привязка;
                    ; в остальных окнах она идёт в систему нативно.
                    HotIf(InputRouter._MakeScopeCondition(entry, false))
                }
                Hotkey(ahkKeyName, InputRouter._MakeRealKeyHandler(entry, "down"))

                if !isWheel {
                    if scoped
                        HotIf(InputRouter._MakeScopeCondition(entry, true))
                    Hotkey(ahkKeyName " Up", InputRouter._MakeRealKeyHandler(entry, "up"))
                }
            } catch as e {
                UiDialog.MsgBox("Не удалось зарегистрировать '" entry "'`n" e.Message, "MouseMacros", "Iconx")
            }
            HotIf()
        }

        if IsSet(GestureEngine) {
            for btn, _ in GestureEngine.ManagedButtons {
                if !InputRouter.RState.Has(btn) {
                    InputRouter.RState[btn] := {
                        held: false,
                        target: "",
                        mode: Mode.Click,
                        passthrough: false,
                        extraMods: [],
                        handled: false,
                        macroThreadFn: 0,
                        forceStop: false,
                        releaseTimerFn: 0,
                        lastReleaseTime: 0,
                        lastImpulse: 0
                    }
                }
            }
        }
    }

    static StripLayerSuffix(key) {
        if RegExMatch(key, "i)^(.*)_l[a-z][0-9]*$", &m)
            return m[1]
        return key
    }

    static IsImpulseButtonPattern(key) {
        base := InputRouter.StripLayerSuffix(key)
        parts := StrSplit(base, "+")
        baseKey := StrLower(parts[parts.Length])

        for k in Config.InputKeys {
            if (baseKey == StrLower(k))
                return true
        }

        return false
    }

    static IsWheelKey(key) {
        base := InputRouter.StripLayerSuffix(key)
        parts := StrSplit(base, "+")
        baseKey := StrLower(parts[parts.Length])

        return (
            baseKey == "wheeldown" ||
            baseKey == "wheelup" ||
            baseKey == "wheelleft" ||
            baseKey == "wheelright"
        )
    }

    static IsMouseKey(key) {
        base := InputRouter.StripLayerSuffix(key)
        parts := StrSplit(base, "+")

        if (parts.Length == 0)
            return false

        last := StrLower(parts[parts.Length])

        return MouseRouter.MouseNames.Has(last)
    }

    ; ------------------------------------------------------------------
    ;  Область действия «настоящих» клавиш (для HotIf)
    ;  RealKeyScope[ключ] = {global: bool, exes: Map(exe -> true)}
    ;  global: ключ задан в [default]; exes: профили/подпрофили приложений.
    ;  Это надмножество: точное решение по-прежнему принимает Resolve.
    ; ------------------------------------------------------------------
    static RealKeyScope := Map()

    static BuildRealKeyScope() {
        scope := Map()
        add := (key, exeKey) => InputRouter._ScopeAdd(scope, key, exeKey)

        for profName, profileMap in ProfileStore.Profiles {
            for k, v in profileMap
                add(InputRouter.StripLayerSuffix(k), StrLower(profName))
        }

        for exeKey, subList in ProfileStore.SubProfiles {
            for entry in subList {
                for k, v in entry.profile
                    add(InputRouter.StripLayerSuffix(k), StrLower(exeKey))
            }
        }

        InputRouter.RealKeyScope := scope
    }

    static _ScopeAdd(scope, key, exeKey) {
        if !scope.Has(key)
            scope[key] := {global: false, exes: Map()}

        if (exeKey == "default")
            scope[key].global := true
        else
            scope[key].exes[exeKey] := true
    }

    ; Нужно ли сейчас перехватывать клавишу. forUp: отпускание ловим и
    ; тогда, когда клавиша уже зажата (окно могло смениться между down и up).
    static ShouldCaptureRealKey(entry, forUp := false) {
        if forUp && InputRouter.RState.Has(entry) && InputRouter.RState[entry].held
            return true

        if Layers.AnyActive()
            return true

        if !InputRouter.RealKeyScope.Has(entry)
            return true

        sc := InputRouter.RealKeyScope[entry]
        if sc.global
            return true

        exe := ""
        try exe := WinGetProcessName("A")
        return sc.exes.Has(StrLower(exe))
    }

    static _MakeScopeCondition(entry, forUp) {
        return (*) => InputRouter.ShouldCaptureRealKey(entry, forUp)
    }

    static DiscoverRealKeyNames() {
        names := Map()

        for profName, profileMap in ProfileStore.Profiles {
            for k, v in profileMap {
                base := InputRouter.StripLayerSuffix(k)

                if InputRouter.IsImpulseButtonPattern(base)
                    continue

                if RegExMatch(base, "i)(^|\+)Gesture")
                    continue

                names[base] := true
            }
        }

        for exeKey, subList in ProfileStore.SubProfiles {
            for entry in subList {
                for k, v in entry.profile {
                    base := InputRouter.StripLayerSuffix(k)

                    if InputRouter.IsImpulseButtonPattern(base)
                        continue

                    if RegExMatch(base, "i)(^|\+)Gesture")
                        continue

                    names[base] := true
                }
            }
        }

        result := []

        for name, _ in names
            result.Push(name)

        return result
    }

    static StopAllRunningMacros() {
        OverlayBridge.Stop("StopAllRunningMacros")
        for btn, st in InputRouter.FState {
            st.forceStop := true

            ; Отпускаем зажатые через (клавиша)down клавиши.
            MacroEngine.ReleaseAllMacroHeld(st)

            if (st.releaseTimerFn != 0) {
                try SetTimer(st.releaseTimerFn, 0)
                st.releaseTimerFn := 0
            }

            if (st.mode == Mode.Hold && st.target != "") {
                try KeySender.TargetUp(st.target, st)
            }

            st.held := false
            st.handled := false
            st.target := ""
            st.mode := Mode.Click
        }

        for entry, st in InputRouter.RState {
            st.forceStop := true

            ; Отпускаем зажатые через (клавиша)down клавиши.
            MacroEngine.ReleaseAllMacroHeld(st)

            if (st.releaseTimerFn != 0) {
                try SetTimer(st.releaseTimerFn, 0)
                st.releaseTimerFn := 0
            }

            if (st.mode == Mode.Hold && st.target != "") {
                try KeySender.TargetUp(st.target, st)
            }

            st.held := false
            st.handled := false
            st.target := ""
            st.mode := Mode.Click
        }

        MouseRouter.StopAll()
        ActionCycler.ResetAll()
        UI.DebugTip("⏹ Все макросы остановлены")
    }

    static HardResetMouse() {
        for entry, st in InputRouter.RState {
            if !InputRouter.IsMouseKey(entry)
                continue

            ; Отпускаем зажатые через (клавиша)down клавиши.
            MacroEngine.ReleaseAllMacroHeld(st)

            if (st.releaseTimerFn != 0) {
                try SetTimer(st.releaseTimerFn, 0)
                st.releaseTimerFn := 0
            }

            if st.passthrough {
                try KeySender.PassthroughUp(entry)
            } else if (st.held && st.mode == Mode.Hold && st.target != "") {
                try KeySender.TargetUp(st.target, st)
            }

            st.held := false
            st.handled := false
            st.passthrough := false
            st.target := ""
            st.mode := Mode.Click
            st.forceStop := true
        }

        if IsSet(MouseRouter) {
            for btn, st in MouseRouter.States {
                MacroEngine.ReleaseAllMacroHeld(st)
                try MouseRouter.ReleaseAction(btn)
            }
        }
    }

    static _MakeImpulseHandler(fnum) {
        return (*) => InputRouter.OnImpulseDown(fnum)
    }

    static OnImpulseDown(btn) {
        st := InputRouter.FState[btn]

        debounceMs := Config.GetDebounce(btn)
        extendMs := st.handled ? Max(debounceMs, Timing.SPECIAL_ACTION_MIN_LOCK_MS) : debounceMs

        delta := A_TickCount - st.lastImpulse

        if (st.lastImpulse != 0 && delta >= 0 && delta < debounceMs) {
            st.lastImpulse := A_TickCount

            if (st.releaseTimerFn != 0)
                SetTimer(st.releaseTimerFn, 0)

            st.releaseTimerFn := InputRouter._ReleaseTimerFactory(btn)
            SetTimer(st.releaseTimerFn, -extendMs)

            return
        }

        st.lastImpulse := A_TickCount

        if st.held {
            if (st.releaseTimerFn != 0)
                SetTimer(st.releaseTimerFn, 0)

            st.releaseTimerFn := InputRouter._ReleaseTimerFactory(btn)
            SetTimer(st.releaseTimerFn, -extendMs)

            return
        }

        modPrefix := TargetResolver.BuildHeldModifierPrefix()
        usedKey := (modPrefix != "") ? modPrefix . btn : btn

        if (modPrefix != "")
            KeySender.BreakModifierTap(KeyCombo.Parse(modPrefix . btn).mods)

        res := {value: "", letter: "", lvl: 0}

        if (modPrefix != "") {
            res := TargetResolver.Resolve(modPrefix . btn)
        } else {
            res := TargetResolver.Resolve(btn)
        }

        if (res.value == "") {
            OverlayBridge.Route(usedKey, "nobind")
            UI.DebugTip(usedKey " -> (нет привязки)")
            return
        }

        if (res.letter != "")
            Layers.ConsumeLevel(res.letter)

        spec := TargetResolver.ParseSpec(res.value)

        InputRouter._StartPress(st, btn, spec, res.letter, res.lvl, usedKey)
    }

    static _ReleaseTimerFactory(btn) {
        return () => InputRouter.OnReleaseTimeout(btn)
    }

    static OnReleaseTimeout(btn) {
        st := InputRouter.FState[btn]

        if !st.held
            return

        OverlayBridge.Rel(btn, "timer")
        st.held := false
        st.handled := false

        if (st.mode == Mode.Hold)
            KeySender.TargetUp(st.target, st)

        st.target := ""
    }

    static _StartPress(st, btn, spec, layerLetter, layerLvl, debugKey) {
        suffix := (layerLetter != "") ? Layers.SuffixFor(layerLetter, layerLvl) : ""

        st.held := true
        st.forceStop := false

        kind := ActionDispatcher.Dispatch(spec, st, btn, suffix)

        if (kind == "special") {
            st.handled := true

            lockMs := Max(Config.GetDebounce(btn), Timing.SPECIAL_ACTION_MIN_LOCK_MS)

            st.releaseTimerFn := InputRouter._ReleaseTimerFactory(btn)
            SetTimer(st.releaseTimerFn, -lockMs)

            return
        }

        if (kind == "fileRun")
            st.held := false

        st.releaseTimerFn := InputRouter._ReleaseTimerFactory(btn)
        SetTimer(st.releaseTimerFn, -Config.GetDebounce(btn))
    }

    static _ExecuteSpecialCommandIfAny(value) {
        value := Trim(value)

        if (value == "HotkeyReload") {
            InputRouter.StopAllRunningMacros()
            Reload()
            return true
        }

        if (value == "HotkeyOpenSettings") {
            UI.OpenSettingsInEditor()
            return true
        }

        if (value == "AddNewProfile") {
            InputRouter.AddActiveProfile()
            return true
        }

        if (value == "AddNewSubProfile") {
            InputRouter.AddActiveSubProfile()
            return true
        }

        if RegExMatch(value, "i)^CopyMouseMacros") {
            MousePosTool.Copy(value)
            return true
        }

        return false
    }

    static AddActiveProfile() {
        exe := ""
        try exe := WinGetProcessName("A")

        if (exe == "") {
            UI.DebugTip("AddNewProfile: нет активного процесса")
            return
        }

        lowerExe := StrLower(exe)

        if IniFile.Sections.Has(lowerExe) {
            UI.DebugTip("AddNewProfile: профиль уже существует [" exe "]")
            return
        }

        content := ""

        try {
            content := FileRead(Config.IniPath, "UTF-8")
        } catch as e {
            Logger.Error("AddNewProfile", "Не удалось прочитать settings.ini: " e.Message)
            UI.DebugTip("AddNewProfile: ошибка чтения settings.ini")
            return
        }

        lineEnd := InStr(content, "`r`n") ? "`r`n" : "`n"

        if (content != "" && !RegExMatch(content, "(\r\n|\n)$"))
            content .= lineEnd

        content .= lineEnd . "[" exe "]" lineEnd

        try {
            tmpPath := Config.IniPath ".tmp"

            if FileExist(tmpPath)
                FileDelete(tmpPath)

            FileAppend(content, tmpPath, "UTF-8")
            FileMove(tmpPath, Config.IniPath, 1)
        } catch as e {
            Logger.Error("AddNewProfile", "Не удалось записать профиль в settings.ini: " e.Message)
            UI.DebugTip("AddNewProfile: ошибка записи в settings.ini")
            return
        }

        IniFile.Sections[lowerExe] := []
        IniFile.SectionNamesOrder.Push(exe)
        ProfileStore.Profiles[lowerExe] := Map()

        UI.DebugTip("AddNewProfile: добавлен профиль [" exe "]")
    }

    static AddActiveSubProfile() {
        exe := ""
        try exe := WinGetProcessName("A")

        if (exe == "") {
            UI.DebugTip("AddNewSubProfile: нет активного процесса")
            return
        }

        exeKey := StrLower(exe)

        if !Config.ContextRules.Has(exeKey) {
            UI.DebugTip("AddNewSubProfile: нет правила в [ContextRules]")
            return
        }

        rule := Config.ContextRules[exeKey]
        ctx := ContextResolver._GetContextString(exeKey, rule)

        ctx := StrReplace(ctx, "`r", "")
        ctx := StrReplace(ctx, "`n", "")
        ctx := StrReplace(ctx, "[", "")
        ctx := StrReplace(ctx, "]", "")
        ctx := Trim(ctx)

        if (ctx == "") {
            UI.DebugTip("AddNewSubProfile: пустой контекст")
            return
        }

        subSectionName := exe " : " ctx
        subSectionKey := StrLower(subSectionName)

        if IniFile.Sections.Has(subSectionKey) {
            UI.DebugTip("AddNewSubProfile: подпрофиль уже существует")
            return
        }

        content := ""

        try {
            content := FileRead(Config.IniPath, "UTF-8")
        } catch as e {
            Logger.Error("AddNewSubProfile", "Ошибка чтения: " e.Message)
            UI.DebugTip("AddNewSubProfile: ошибка чтения settings.ini")
            return
        }

        lineEnd := InStr(content, "`r`n") ? "`r`n" : "`n"
        lines := StrSplit(content, "`n", "`r")

        insertIndex := -1
        mainSectionFound := false
        targetLower := "[" StrLower(exe) "]"

        for i, line in lines {
            if (StrLower(Trim(line)) == targetLower) {
                insertIndex := i
                mainSectionFound := true
                break
            }
        }

        newContent := ""

        if mainSectionFound {
            for i, line in lines {
                if (i == insertIndex) {
                    newContent .= "[" subSectionName "]" lineEnd
                }

                newContent .= line

                if (i < lines.Length)
                    newContent .= lineEnd
            }
        } else {
            if (content != "" && !RegExMatch(content, "(\r\n|\n)$"))
                newContent := content . lineEnd
            else
                newContent := content

            newContent .= lineEnd . "[" subSectionName "]" lineEnd . "[" exe "]" lineEnd
        }

        try {
            tmpPath := Config.IniPath ".tmp"

            if FileExist(tmpPath)
                FileDelete(tmpPath)

            FileAppend(newContent, tmpPath, "UTF-8")
            FileMove(tmpPath, Config.IniPath, 1)
        } catch as e {
            Logger.Error("AddNewSubProfile", "Ошибка записи: " e.Message)
            UI.DebugTip("AddNewSubProfile: ошибка записи")
            return
        }

        IniFile.Sections[subSectionKey] := []

        if !IniFile.Sections.Has(exeKey) {
            IniFile.Sections[exeKey] := []
            ProfileStore.Profiles[exeKey] := Map()
        }

        mainOrderIndex := -1

        for i, name in IniFile.SectionNamesOrder {
            if (StrLower(name) == exeKey) {
                mainOrderIndex := i
                break
            }
        }

        if (mainOrderIndex != -1) {
            newOrder := []

            for i, name in IniFile.SectionNamesOrder {
                if (i == mainOrderIndex)
                    newOrder.Push(subSectionName)

                newOrder.Push(name)
            }

            IniFile.SectionNamesOrder := newOrder
        } else {
            IniFile.SectionNamesOrder.Push(subSectionName)
            IniFile.SectionNamesOrder.Push(exe)
        }

        if !ProfileStore.SubProfiles.Has(exeKey)
            ProfileStore.SubProfiles[exeKey] := []

        ProfileStore.SubProfiles[exeKey].Push({
            match: StrLower(ctx),
            profile: Map(),
            sectionKey: subSectionKey
        })

        UI.DebugTip("AddNewSubProfile: добавлен [" subSectionName "]")
    }

    static _MakeLayerTriggerHandler(currentLetter) {
        return (*) => InputRouter._HandleLayerTrigger(currentLetter)
    }

    static _HandleLayerTrigger(currentLetter) {
        trig := Layers.TriggersMap[currentLetter]

        if InStr(trig, "+")
            KeySender.BreakModifierTap(KeyCombo.Parse(trig).mods)

        Layers.ActivateOrLevelUp(currentLetter)
    }

    static _MakeRealKeyHandler(entryName, phase) {
        if (phase == "down")
            return (*) => InputRouter.OnRealKeyDown(entryName)

        return (*) => InputRouter.OnRealKeyUp(entryName)
    }

    static OnRealKeyDown(entry) {
        InputRouter._ProcessRealKeyDown(entry)

        if InputRouter.IsWheelKey(entry)
            SetTimer(() => InputRouter.OnRealKeyUp(entry), -Timing.WHEEL_RELEASE_MS)
    }

    static _ProcessRealKeyDown(entry) {
        if !InputRouter.RState.Has(entry)
            return

        st := InputRouter.RState[entry]

        isWheel := InputRouter.IsWheelKey(entry)
        isMouse := InputRouter.IsMouseKey(entry)

        if st.handled && !isWheel
            return

        if !isWheel && (A_TickCount - st.lastReleaseTime < Timing.KEY_BOUNCE_MS)
            return

        if InStr(entry, "+")
            KeySender.BreakModifierTap(KeyCombo.Parse(entry).mods)

        st.forceStop := false
        st.held := true

        res := TargetResolver.Resolve(entry)

        if (res.letter != "")
            Layers.ConsumeLevel(res.letter)

        spec := TargetResolver.ParseSpec(res.value)
        suffix := (res.letter != "") ? Layers.SuffixFor(res.letter, res.lvl) : ""

        if (res.value == "") {
            if isMouse {
                st.passthrough := true
                OverlayBridge.Route(entry, "passthrough", "", suffix)
                KeySender.PassthroughDown(entry)

                UI.DebugTip(entry suffix " -> (как обычно)")
                return
            }

            if Layers.AnyActive() {
                OverlayBridge.Route(entry, "layerblock", "", suffix)
                st.handled := true
                st.held := false
                st.target := ""
                st.mode := Mode.Click

                UI.DebugTip(entry suffix " -> (нет привязки на активном слое)")
                return
            }

            st.passthrough := true
            OverlayBridge.Route(entry, "passthrough", "", suffix)
            KeySender.PassthroughDown(entry)

            UI.DebugTip(entry suffix " -> (как обычно)")
            return
        }

        st.passthrough := false

        kind := ActionDispatcher.Dispatch(spec, st, entry, suffix)

        st.handled := true

        if (kind == "special" || kind == "fileRun")
            st.held := false
    }

    static OnRealKeyUp(entry) {
        if !InputRouter.RState.Has(entry)
            return

        st := InputRouter.RState[entry]

        OverlayBridge.Rel(entry, "up")
        st.handled := false
        st.held := false
        st.lastReleaseTime := A_TickCount

        if st.passthrough {
            KeySender.PassthroughUp(entry)
            st.passthrough := false
            return
        }

        if (st.mode == Mode.Hold)
            KeySender.TargetUp(st.target, st)

        st.target := ""
        st.mode := Mode.Click
    }
}