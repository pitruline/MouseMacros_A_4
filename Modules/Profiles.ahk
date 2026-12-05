#Warn All, Off
; ============================================================================
;  Profiles.ahk
; ============================================================================

class ProfileStore {
    static Profiles := Map()
    static SubProfiles := Map()
    static Options := Map()
    static Duplicates := Map()

    static GetActive() {
        exe := ""
        try exe := WinGetProcessName("A")
        key := StrLower(exe)
        return ProfileStore.Profiles.Has(key) ? ProfileStore.Profiles[key] : Map()
    }

    static GetDefault() => ProfileStore.Profiles["default"]

    static Load() {
        reserved := Map("input", true, "settings", true, "programpaths", true, "contextrules", true)
        ProfileStore.Options := Map()

        for sectionName in IniFile.GetSectionNames() {
            if reserved.Has(StrLower(sectionName))
                continue

            if RegExMatch(sectionName, "^(.+?)\s*:\s*(.+)$", &m) {
                exeKey := StrLower(Trim(m[1]))
                matchText := StrLower(Trim(m[2]))
                profileMap := ProfileStore._ParseSectionBody(sectionName)

                if !ProfileStore.SubProfiles.Has(exeKey)
                    ProfileStore.SubProfiles[exeKey] := []

                ProfileStore.SubProfiles[exeKey].Push({
                    match: matchText,
                    profile: profileMap,
                    sectionKey: StrLower(sectionName)
                })
                continue
            }

            ProfileStore.Profiles[StrLower(sectionName)] := ProfileStore._ParseSectionBody(sectionName)
        }

        if !ProfileStore.Profiles.Has("default")
            ProfileStore.Profiles["default"] := Map()
    }

    static _ParseSectionBody(sectionName) {
        profileMap := Map()
        dupList := []
        opts := Map()
        ProfileStore.Duplicates[sectionName] := dupList

        currentLogicalLine := ""

        for rawLine in IniFile.GetLines(sectionName) {
            processedLine := MacroTexts.ExtractFromLine(rawLine)
            trimmed := Trim(processedLine)

            if (trimmed == "" || SubStr(trimmed, 1, 1) == ";")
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
                ProfileStore._SaveLogicalLine(currentLogicalLine, profileMap, dupList, opts)
                currentLogicalLine := ""
            }
        }

        if (currentLogicalLine != "")
            ProfileStore._SaveLogicalLine(currentLogicalLine, profileMap, dupList, opts)

        ProfileStore.Options[StrLower(sectionName)] := opts
        return profileMap
    }

    static _SaveLogicalLine(logicalLine, profileMap, dupList, opts) {
        semiPos := InStr(logicalLine, ";")
        logicalLine := (semiPos > 1) ? Trim(SubStr(logicalLine, 1, semiPos - 1)) : Trim(logicalLine)

        if (logicalLine == "")
            return

        eqPos := InStr(logicalLine, "=")
        if !eqPos
            return

        k := Trim(SubStr(logicalLine, 1, eqPos - 1))
        v := Trim(SubStr(logicalLine, eqPos + 1))
        lowerK := StrLower(k)

        if (lowerK == "nodefaultprofiles") {
            opts["NoDefaultProfiles"] := ProfileStore.ParseDefaultPolicy(v)
            return
        }

        if (lowerK == "nogesturedefaultprofiles") {
            opts["NoGestureDefaultProfiles"] := ProfileStore.ParseDefaultPolicy(v)
            return
        }

        if (lowerK == "textctrl_v") {
            opts["TextCtrl_v"] := ProfileStore.ParseTextCtrlV(v)
            return
        }

        if (lowerK == "keyupguard") {
            if (IsInteger(v))
                opts["KeyUpGuard"] := Integer(v)
            return
        }

        normalizedKey := KeyCombo.Normalize(k)

        if profileMap.Has(normalizedKey) {
            prevValue := profileMap[normalizedKey]
            dupList.Push("Ключ: " normalizedKey "`n  Предыдущее: " prevValue "`n  Новое: " v)
        }

        profileMap[normalizedKey] := v
    }

    static ParseDefaultPolicy(raw) {
        policy := {all: false, noLayer: false, layers: []}
        raw := Trim(raw)

        if (raw == "")
            return policy

        for part in StrSplit(raw, ",") {
            t := Trim(part)
            if (t == "")
                continue

            low := StrLower(t)

            if (low == "-1") {
                policy.all := true
                policy.noLayer := false
                policy.layers := []
                return policy
            }

            if (low == "0")
                continue

            if (low == "1") {
                policy.noLayer := true
                continue
            }

            layerName := ProfileStore.NormalizeLayerName(low)
            if !ProfileStore._HasValue(policy.layers, layerName)
                policy.layers.Push(layerName)
        }

        return policy
    }

    static ParseTextCtrlV(raw) {
        low := StrLower(Trim(raw))
        return (low == "1" || low == "true" || low == "yes")
    }

    static NormalizeLayerName(name) {
        name := Trim(String(name))
        if (SubStr(name, 1, 1) == "_")
            name := SubStr(name, 2)
        return StrLower(name)
    }

    static IsPolicyDisabledForSuffix(policy, suffix) {
        if !IsObject(policy)
            return false

        if policy.all
            return true

        norm := ProfileStore.NormalizeLayerName(suffix)

        if (norm == "")
            return policy.noLayer

        for layer in policy.layers {
            if (layer == norm)
                return true
        }

        return false
    }

    static GetEffectiveOptions(exeKey, subSectionKey := "") {
        effective := {
            NoDefault: ProfileStore.ParseDefaultPolicy("0"),
            NoGesture: ProfileStore.ParseDefaultPolicy("0"),
            TextCtrlV: false,
            KeyUpGuard: ""
        }
        ProfileStore._ApplySectionOptions(exeKey, effective)
        if (subSectionKey != "" && subSectionKey != exeKey)
            ProfileStore._ApplySectionOptions(subSectionKey, effective)
        return effective
    }

    static _ApplySectionOptions(sectionKey, effective) {
        if (sectionKey == "" || !ProfileStore.Options.Has(sectionKey))
            return
        opts := ProfileStore.Options[sectionKey]
        if opts.Has("NoDefaultProfiles")
            effective.NoDefault := opts["NoDefaultProfiles"]
        if opts.Has("NoGestureDefaultProfiles")
            effective.NoGesture := opts["NoGestureDefaultProfiles"]
        if opts.Has("TextCtrl_v")
            effective.TextCtrlV := opts["TextCtrl_v"]
        if opts.Has("KeyUpGuard")
            effective.KeyUpGuard := opts["KeyUpGuard"]
    }

    static MapHasLayerSuffixKeys(mp) {
        if !IsObject(mp)
            return false

        for k, _ in mp {
            if RegExMatch(k, "i)_l[a-z]\d*$")
                return true
        }

        return false
    }

    static _HasValue(arr, val) {
        for v in arr {
            if (v == val)
                return true
        }
        return false
    }

    static WarnDuplicatesIfConfigured() {
        if !Config.Settings["WarnDuplicates"]
            return

        dupMessages := []

        for section, msgs in ProfileStore.Duplicates {
            if msgs.Length > 0 {
                header := "[" section "]"
                for msg in msgs
                    dupMessages.Push(header "`n" msg "`n")
            }
        }

        if dupMessages.Length == 0
            return

        fullMsg := "ВНИМАНИЕ: Обнаружены дубликаты комбинаций.`n`n"
        for m in dupMessages
            fullMsg .= m

        UiDialog.MsgBox(fullMsg, "MouseMacros – Дубликаты", 48)
    }

    static WarnOrphanSubProfiles() {
        if !Config.Settings["WarnDuplicates"]
            return

        orphans := []

        for exeKey in ProfileStore.SubProfiles {
            if !Config.ContextRules.Has(exeKey)
                orphans.Push(exeKey)
        }

        if orphans.Length == 0
            return

        msg := "ВНИМАНИЕ: для этих подпрофилей нет правила в [ContextRules],`n"
             . "поэтому они никогда не сработают:`n`n"

        for exeKey in orphans
            msg .= "  [" exeKey " : ...]`n"

        msg .= "`nДобавь в [ContextRules] строку вида:`n"
             . orphans[1] " = url`nили`n" orphans[1] " = udp:ПОРТ"

        UiDialog.MsgBox(msg, "MouseMacros – Подпрофили без контекста", 48)
    }
}

class KeyCombo {
    static ModOrder := ["Ctrl", "Alt", "Shift", "Win"]

    static NameAliases := Map(
        "ctrl", "Ctrl",
        "control", "Ctrl",
        "alt", "Alt",
        "shift", "Shift",
        "win", "Win"
    )

    static SendAliases := Map(
        "ctrl", "Ctrl",
        "control", "Ctrl",
        "alt", "Alt",
        "shift", "Shift",
        "win", "LWin"
    )

    static Normalize(key) {
        layerSuffix := ""

        if RegExMatch(key, "i)^(.*?)(_l[a-z]\d*)$", &m) {
            key := m[1]
            layerSuffix := m[2]
        }

        parts := StrSplit(key, "+")
        if (parts.Length == 0)
            return key . layerSuffix

        have := Map("Ctrl", false, "Alt", false, "Shift", false, "Win", false)
        otherParts := []

        for part in parts {
            name := StrLower(Trim(part))
            if KeyCombo.NameAliases.Has(name)
                have[KeyCombo.NameAliases[name]] := true
            else
                otherParts.Push(Trim(part))
        }

        canon := ""

        for name in KeyCombo.ModOrder {
            if have[name]
                canon .= name "+"
        }

        for op in otherParts
            canon .= op "+"

        if (canon != "")
            canon := SubStr(canon, 1, StrLen(canon) - 1)

        return canon . layerSuffix
    }

    static Parse(target) {
        parts := StrSplit(target, "+")

        allMods := true
        for part in parts {
            if !KeyCombo.SendAliases.Has(StrLower(Trim(part))) {
                allMods := false
                break
            }
        }

        if (allMods) {
            mods := []
            for part in parts
                mods.Push(KeyCombo.SendAliases[StrLower(Trim(part))])
            return {mods: mods, key: ""}
        }

        key := parts[parts.Length]
        mods := []

        Loop parts.Length - 1 {
            name := StrLower(Trim(parts[A_Index]))
            if KeyCombo.SendAliases.Has(name)
                mods.Push(KeyCombo.SendAliases[name])
        }

        return {mods: mods, key: key}
    }

    static ToAhkHotkeySyntax(entry) {
        parts := StrSplit(entry, "+")
        if (parts.Length == 0)
            return ""

        symbols := Map("ctrl", "^", "control", "^", "alt", "!", "shift", "+", "win", "#")

        if (parts.Length == 1) {
            lowPart := StrLower(Trim(parts[1]))
            switch lowPart {
                case "ctrl", "control": return "*Ctrl"
                case "alt": return "*Alt"
                case "shift": return "*Shift"
                case "win": return "*LWin"
            }
        }

        key := parts[parts.Length]
        mods := ""

        Loop parts.Length - 1 {
            name := StrLower(Trim(parts[A_Index]))
            if symbols.Has(name)
                mods .= symbols[name]
        }

        return mods key
    }

    static VkNames := Map(
        ",", "vkBC", ".", "vkBE", "/", "vkBF", "\", "vkDC",
        ";", "vkBA", "'", "vkDE", "[", "vkDB", "]", "vkDD",
        "-", "vkBD", "=", "vkBB", "``", "vkC0"
    )

    static SpecialKeyName(key) => KeyCombo.VkNames.Has(key) ? KeyCombo.VkNames[key] : key
}

class Layers {
    static TriggersMap := Map()
    static TriggersList := []
    static States := Map()

    static HeldKeys := [
        "Ctrl", "Alt", "Shift", "LWin", "RWin",
        "LButton", "RButton", "MButton", "XButton1", "XButton2",
        "Insert", "NumpadEnter"
    ]

    static SetupFromSettings() {
        triggersRaw := Config.Settings["LayerTriggers"]
        if (triggersRaw == "")
            return

        idx := 0

        for trig in StrSplit(triggersRaw, ",") {
            trig := Trim(trig)
            if (trig == "")
                continue

            idx++
            letter := Chr(96 + idx)
            Layers.TriggersMap[letter] := trig
            Layers.TriggersList.Push(letter)
            Layers.States[letter] := {level: 0, timer: 0}
        }
    }

    static SuffixFor(letter, level) {
        if (level <= 0)
            return ""
        return (level == 1) ? "_l" letter : "_l" letter level
    }

    static ActivateOrLevelUp(letter) {
        InputRouter.StopAllRunningMacros()

        state := Layers.States[letter]

        if (state.level == 0)
            state.level := 1
        else if (state.level < Config.Settings["LayerMaxLevel"])
            state.level += 1

        OverlayBridge.Layer(letter, state.level, "up")
        Layers.ScheduleTimeout(letter, Config.Settings["LayerTimeoutMs"])
        UI.DebugTip("Layer " letter ": уровень " state.level)
    }

    static Deactivate(letter) {
        state := Layers.States[letter]

        if (state.timer != 0) {
            SetTimer(state.timer, 0)
            state.timer := 0
        }

        if (state.level > 0) {
            state.level := 0
            OverlayBridge.Layer(letter, 0, "off")
            UI.DebugTip("Layer " letter ": OFF")
        }
    }

    static AnyActive() {
        for letter in Layers.TriggersList {
            if (Layers.States[letter].level > 0)
                return true
        }
        return false
    }

    static ConsumeLevel(letter) {
        state := Layers.States[letter]
        lvl := state.level

        if (lvl <= 0)
            return 0

        if Layers.AnyPhysicalKeyHeld() {
            Layers.ScheduleTimeout(letter, Timing.LAYER_HELD_REEXTEND_MS)
            OverlayBridge.Layer(letter, lvl, "held")
            UI.DebugTip("Layer " letter ": уровень " lvl " использован, но кнопки ещё зажаты")
            return lvl
        }

        state.level := 0

        if (state.timer != 0) {
            SetTimer(state.timer, 0)
            state.timer := 0
        }

        OverlayBridge.Layer(letter, 0, "used")
        UI.DebugTip("Layer " letter ": уровень " lvl " потреблён")
        return lvl
    }

    static ScheduleTimeout(letter, ms) {
        state := Layers.States[letter]

        if (state.timer != 0) {
            SetTimer(state.timer, 0)
            state.timer := 0
        }

        if (ms <= 0)
            return

        timerFn := () => Layers.TimeoutTick(letter)
        state.timer := timerFn
        SetTimer(timerFn, -ms)
    }

    static TimeoutTick(letter) {
        state := Layers.States[letter]

        if (state.level <= 0) {
            state.timer := 0
            return
        }

        if Layers.AnyPhysicalKeyHeld() {
            Layers.ScheduleTimeout(letter, Timing.LAYER_HELD_REEXTEND_MS)
            return
        }

        Layers.Deactivate(letter)
    }

    static AnyPhysicalKeyHeld() {
        for key in Layers.HeldKeys {
            try {
                if GetKeyState(key, "P")
                    return true
            }
        }
        return false
    }
}