; ============================================================================
;  UIAndDiagnostics.ahk
; ============================================================================

#Include *i %A_LineFile%\..\UiKit.ahk

class UI {
    static DebugTip(msg) {
        OverlayBridge.Note(msg)
        if !Config.Settings["ShowDebugTooltip"]
            return

        Toast.Show(msg, 0, Timing.DEBUG_TIP_MS)
    }

    static SetupTray() {
        A_TrayMenu.Delete()

        A_TrayMenu.Add("Перезапустить", (*) => (InputRouter.StopAllRunningMacros(), Reload()))
        A_TrayMenu.Add("Открыть settings.ini", (*) => UI.OpenSettingsInEditor())
        A_TrayMenu.Add("Проверить макросы", (*) => ConfigValidator.RunAndReport(true))
        A_TrayMenu.Add("Открыть лог ошибок", (*) => Logger.OpenLog())
        A_TrayMenu.Add("Сбросить доверие к файлам", (*) => TrustStore.ClearAll())

        A_TrayMenu.Add()

        A_TrayMenu.Add("Показывать подсказки", (*) => UI.ToggleDebugTooltip())
        A_TrayMenu.Add("Отображение позиции мыши", (*) => MousePosTool.ToggleTip())

        A_TrayMenu.Add()

        A_TrayMenu.Add("Остановить все макросы", (*) => InputRouter.StopAllRunningMacros())

        A_TrayMenu.Add()

        A_TrayMenu.Add("Выход", (*) => ExitApp())

        A_TrayMenu.Default := "Открыть settings.ini"

        A_IconTip := "MouseMacros"

        TraySetIcon("shell32.dll", 44)

        if Config.Settings["ShowDebugTooltip"]
            A_TrayMenu.Check("Показывать подсказки")
    }

    static ToggleDebugTooltip() {
        Config.Settings["ShowDebugTooltip"] := !Config.Settings["ShowDebugTooltip"]

        if Config.Settings["ShowDebugTooltip"] {
            A_TrayMenu.Check("Показывать подсказки")
            Toast.Show("Подсказки включены", 0, Timing.TOGGLE_TIP_MS, , , "ok")
        } else {
            A_TrayMenu.Uncheck("Показывать подсказки")
            Toast.Show("Подсказки выключены", 0, Timing.TOGGLE_TIP_MS)
        }
    }

    static OpenSettingsInEditor() {
        UI.OpenFileInEditor(Config.IniPath)
    }

    ; Открыть файл во внешнем редакторе из EditorPath (с учётом ,0|,1 / user: / admin:
    ; и [ProgramPaths]); без EditorPath - Блокнот.
    static OpenFileInEditor(file) {
        editorRaw := Config.Settings["EditorPath"]

        if (editorRaw == "") {
            try Run('notepad.exe "' file '"')
            return
        }

        parsed := PathSpec.Parse(editorRaw)

        editorExe := parsed.path
        mode := parsed.mode

        lowerExe := StrLower(editorExe)
        if Config.ProgramPaths.Has(lowerExe) {
            if (mode == "")
                mode := Config.ProgramPaths[lowerExe].mode
            if !PathUtil.IsPathLike(editorExe)
                editorExe := Config.ProgramPaths[lowerExe].path
        }

        AppLauncher.RunWithMode(editorExe, file, mode)
    }
}

class Logger {
    static LogPath := A_ScriptDir "\Lib\log\mousemacros.log"
    static Enabled := true
    static _Once := Map()
    static _Ready := false

    static Init() {
        raw := Trim(IniFile.GetValue("Settings", "LogErrors", "1"))
        Logger.Enabled := (raw != "0")
    }

    ; Создаёт папку лога, при невозможности пишет в %TEMP%; режет лог > 1 МБ.
    static _Prepare() {
        if Logger._Ready
            return
        Logger._Ready := true
        try {
            SplitPath(Logger.LogPath, , &dir)
            if !DirExist(dir)
                DirCreate(dir)
            ; проверка записи
            FileAppend("", Logger.LogPath, "UTF-8")
        } catch {
            Logger.LogPath := A_Temp "\mousemacros.log"
        }
        try {
            if (FileExist(Logger.LogPath) && FileGetSize(Logger.LogPath) > 1048576)
                FileMove(Logger.LogPath, Logger.LogPath ".old", 1)
        }
    }

    static _Write(level, source, message) {
        if !Logger.Enabled
            return
        Logger._Prepare()
        try {
            line := FormatTime(, "yyyy-MM-dd HH:mm:ss") " " level " [" source "] " message "`n"
            FileAppend(line, Logger.LogPath, "UTF-8")
        }
    }

    static Error(source, message) {
        Logger._Write("ERR ", source, message)
    }

    static Info(source, message) {
        Logger._Write("INFO", source, message)
    }

    ; Пишет сообщение только один раз за запуск (для повторяющихся ситуаций).
    static Once(source, message) {
        key := source "|" message
        if Logger._Once.Has(key)
            return
        Logger._Once[key] := true
        Logger.Error(source, message)
    }

    ; Сводка о среде при старте: помогает понять, почему что-то не работает в exe.
    static Startup() {
        if (Trim(IniFile.GetValue("Settings", "StartupDiag", "1")) == "0")
            return
        try {
            Logger.Info("Startup", "=== старт, AHK " A_AhkVersion
                . ", compiled=" (A_IsCompiled ? 1 : 0)
                . ", admin=" (A_IsAdmin ? 1 : 0)
                . ", 64bit=" (A_PtrSize == 8 ? 1 : 0)
                . ", OS=" A_OSVersion " ===")
            Logger.Info("Startup", "ScriptDir=" A_ScriptDir ", ScriptFullPath=" A_ScriptFullPath)
            Logger.Info("Startup", "Лог: " Logger.LogPath)
        }
        try {
            iniPath := Config.IniPath
            Logger.Info("Startup", "settings.ini=" iniPath ", exists=" (FileExist(iniPath) ? 1 : 0))
        }
        try {
            Logger.Info("Startup", "профилей=" ProfileStore.Profiles.Count
                . ", подпрофилей(exe)=" ProfileStore.SubProfiles.Count
                . ", правил контекста=" Config.ContextRules.Count)
        }
        try {
            Logger.Info("Startup", "виртуальный экран: x=" SysGet(76) " y=" SysGet(77)
                . " w=" SysGet(78) " h=" SysGet(79) ", мониторов=" MonitorGetCount())
        }
        try {
            Logger.Info("Startup", "GestureTrace: класс=" (IsSet(GestureTrace) ? "есть" : "НЕТ")
                . ", включён=" Config.Settings["GestureTrace"])
        }
        if IsSet(GestureTrace) {
            try GestureTrace.SelfTest()
        }
    }

    static OpenLog() {
        if !FileExist(Logger.LogPath) {
            UiDialog.MsgBox("Лог пока пуст — ошибок ещё не было.", "MouseMacros", 64)
            return
        }

        UI.OpenFileInEditor(Logger.LogPath)
    }
}

class ConfigValidator {
    static CheckAll() {
        problems := []

        for exeKey, profileMap in ProfileStore.Profiles
            ConfigValidator._CheckProfile("[" exeKey "]", profileMap, problems)

        for exeKey, subList in ProfileStore.SubProfiles {
            for entry in subList
                ConfigValidator._CheckProfile("[" exeKey " : " entry.match "]", entry.profile, problems)
        }

        return problems
    }

    static _CheckProfile(label, profileMap, problems) {
        for key, rawValue in profileMap {
            ; --- Циклические действия: валидируем каждое отдельно ---
            cycleParsed := ActionCycler._SplitTopLevel(rawValue)
            if (cycleParsed != "") {
                for action in cycleParsed.actions {
                    if (Trim(action) == "")
                        continue
                    ConfigValidator._CheckSingleValue(label, key, action, problems)
                }
                continue
            }
            ; --- Обычные действия ---
            ConfigValidator._CheckSingleValue(label, key, rawValue, problems)
        }
    }
    
    static _CheckSingleValue(label, key, rawValue, problems) {
        spec := TargetResolver.ParseSpec(rawValue)
        if (spec.mode == Mode.MouseClick) {
            mSpec := MouseClickSpec.TryParse(rawValue)
            if (mSpec == "") {
                problems.Push(label " " key " = " rawValue "`n    -> не разбирается как Mouse(...)")
            } else if (mSpec.action == "up" && mSpec.restore) {
                problems.Push(label " " key " = " rawValue "`n    -> используется up,restore без предшествующего down")
            }
            return
        }
        if (spec.mode != Mode.Macro)
            return
        issue := ConfigValidator._CheckMacroSyntax(spec.value)
        if (issue != "")
            problems.Push(label " " key " = " rawValue "`n    -> " issue)
    }

    static _CheckMacroSyntax(raw) {
        depth := 0

        Loop Parse, raw {
            if (A_LoopField == "(" || A_LoopField == "[")
                depth++
            else if (A_LoopField == ")" || A_LoopField == "]")
                depth--

            if (depth < 0)
                return "лишняя закрывающая скобка"
        }

        if (depth != 0)
            return "не хватает закрывающей скобки"

        parsed := ""

        try {
            parsed := MacroEngine.ParseLine(raw)

            if (parsed.steps.Length == 0 && parsed.loopCount != 0)
                return "после разбора не осталось ни одного шага — проверьте синтаксис"
        } catch as e {
            return "ошибка разбора: " e.Message
        }

        if (parsed != "") {
            for step in parsed.steps {
                if (step.type == "mouseClick" && MouseClickSpec.TryParse(step.value) == "")
                    return "шаг Mouse(...) не разбирается: " step.value
            }

            issue := ConfigValidator._CheckMouseRestoreSequence(parsed.steps)

            if (issue != "")
                return issue

            issue := ConfigValidator._CheckMacroNewFeatures(parsed.steps)

            if (issue != "")
                return issue
        }

        return ""
    }

    static _CheckMouseRestoreSequence(steps) {
        hadDown := false

        for step in steps {
            if (step.type != "mouseClick")
                continue

            spec := MouseClickSpec.TryParse(step.value)

            if (spec == "")
                continue

            if (spec.action == "down") {
                hadDown := true
            } else if (spec.action == "up" && spec.restore) {
                if !hadDown
                    return "в макросе используется up,restore без предшествующего down"

                hadDown := false
            }
        }

        return ""
    }

    static _CheckMacroNewFeatures(steps) {
        downKeys := Map()

        for step in steps {
            if (step.type == "keyDown") {
                key := StrLower(step.key)

                if !downKeys.Has(key)
                    downKeys[key] := 0

                downKeys[key]++
            } else if (step.type == "keyUp") {
                key := StrLower(step.key)

                if (downKeys.Has(key) && downKeys[key] > 0)
                    downKeys[key]--
                else
                    return "в макросе используется (" step.key ")up без предшествующего (" step.key ")down"
            }
        }

        for key, cnt in downKeys {
            if (cnt > 0)
                return "в макросе используется (" key ")down без парного (" key ")up"
        }

        for i, step in steps {
            if (step.type == "loopMarker") {
                if (step.repeatCount <= 0 && i != steps.Length)
                    return "маркер [" step.segmentCount "x" step.repeatCount "] с повтором 0/-1 должен быть последним шагом"

                availableBefore := i - 1

                if (step.segmentCount > 0 && availableBefore < step.segmentCount)
                    return "маркер [" step.segmentCount "x" step.repeatCount "] запрашивает больше шагов, чем доступно перед ним (будут повторены все доступные)"
            }
        }

        return ""
    }

    static RunAndReport(announceSuccess := false) {
        problems := ConfigValidator.CheckAll()

        if (problems.Length == 0) {
            if announceSuccess
                UiDialog.MsgBox("Проверка макросов: проблем не найдено.", "MouseMacros – Проверка конфига", 64)

            return
        }

        msg := "Проверка синтаксиса макросов нашла " problems.Length " потенциальную(ых) проблему(ы):`n`n"

        for p in problems
            msg .= p "`n`n"

        UiDialog.MsgBox(msg, "MouseMacros – Проверка конфига", 48)
    }
}