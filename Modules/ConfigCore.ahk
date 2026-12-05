#Warn All, Off
; ============================================================================
;  ConfigCore.ahk
; ============================================================================
; Необязательный модуль секретов: нет файла — секретов просто нет.
#Include *i %A_LineFile%\..\Secrets.ahk
class IniFile {
    static Sections := Map()
    static SectionNamesOrder := []

    static Load(path) {
        if !FileExist(path) {
            UiDialog.MsgBox("Не найден settings.ini рядом со скриптом:`n" path, "MouseMacros", "Iconx")
            ExitApp
        }
        content := FileRead(path, "UTF-8")
        if IsSet(Secrets)
            content := Secrets.Merge(content)     ; зашифрованные привязки в начало своих секций
        IniFile.Sections := Map()
        IniFile.SectionNamesOrder := []
        currentKey := ""
        for line in StrSplit(content, "`n", "`r") {
            if RegExMatch(Trim(line), "^\[(.+)\]$", &m) {
                name := Trim(m[1])
                currentKey := StrLower(name)
                if !IniFile.Sections.Has(currentKey) {
                    IniFile.Sections[currentKey] := []
                    IniFile.SectionNamesOrder.Push(name)
                }
                continue
            }
            if (currentKey != "")
                IniFile.Sections[currentKey].Push(line)
        }
    }

    static GetLines(sectionName) {
        key := StrLower(sectionName)
        return IniFile.Sections.Has(key) ? IniFile.Sections[key] : []
    }

    static GetSectionNames() => IniFile.SectionNamesOrder.Clone()

    static GetValue(sectionName, keyName, defaultValue := "") {
        for line in IniFile.GetLines(sectionName) {
            trimmed := Trim(line)
            if (trimmed == "" || SubStr(trimmed, 1, 1) == ";")
                continue
            eqPos := InStr(trimmed, "=")
            if !eqPos
                continue
            k := Trim(SubStr(trimmed, 1, eqPos - 1))
            if (StrLower(k) == StrLower(keyName))
                return Trim(SubStr(trimmed, eqPos + 1))
        }
        return defaultValue
    }
}

class Config {
    static IniPath := A_ScriptDir "\settings.ini"
    static Settings := Map(
        "DebounceMs", 100,
        "LayerTimeoutMs", 1500,
        "LayerTriggers", "",
        "LayerMaxLevel", 2,
        "ShowDebugTooltip", 0,
        "EditorPath", "",
        "WarnDuplicates", 1,
        "FileRun", "",
        "CopyMenuTimeoutMs", 3000,
        "CopyMenuDoubleTapMs", 700,
        "GestureEnabled", 1,
        "GestureFolder", "Gestures",
        "GestureDistanceThreshold", 10,
        "GestureDifferenceThreshold", 0.12,
        "GesturePatternDistanceThreshold", 10,
        "GestureDeviationTolerance", 0.15,
        "GestureMatchingAlgorithm", "combined",
        "GestureTrace", 1,
        "GestureTraceColor", "#00AAA0",
        "GestureTraceOpacity", 204,
        "GestureTraceWidth", 10,
        "GestureTraceGrowth", 1,
        "GestureTraceStepMs", 0,
        "GestureTraceMinDistance", 0,
        ; ---- Cursor Animation ----
        "AnimFolder", "Animations",
        "AnimDefaultMs", "500",
        "AnimFps", 60,
        "AnimMouse", ""
    )
    static InputKeys := []
    static InputDebounces := Map()
    static ProgramPaths := Map()
    static EditorPathInfo := {path: "", mode: ""}
    static ContextRules := Map()
    static FileRunSet := Map()

    static Get(key) => Config.Settings[key]

    static GetDebounce(btn) {
        if Config.InputDebounces.Has(btn)
            return Config.InputDebounces[btn]
        return Config.Settings["DebounceMs"]
    }

    static Load() {
        if !FileExist(Config.IniPath) {
            UiDialog.MsgBox("Не найден settings.ini рядом со скриптом:`n" Config.IniPath, "MouseMacros", "Iconx")
            ExitApp
        }
        IniFile.Load(Config.IniPath)
        Config._WarnLegacySettings()
        Config._LoadScalarSettings()
        Config._LoadEditorPath()
        Config._LoadFileRun()
        Config._LoadInputKeys()
        Config._LoadProgramPaths()
        Config._LoadContextRules()
        Config._LoadGestureSettings()
        Config._LoadAnimSettings()
    }

    static _WarnLegacySettings() {
        legacy := []
        if (Trim(IniFile.GetValue("Settings", "NoDefaultProfiles", "")) != "")
            legacy.Push("NoDefaultProfiles")
        if (Trim(IniFile.GetValue("Settings", "NoGestureDefaultProfiles", "")) != "")
            legacy.Push("NoGestureDefaultProfiles")
        if (Trim(IniFile.GetValue("Settings", "TextCtrl_v", "")) != "")
            legacy.Push("TextCtrl_v")
        if (legacy.Length == 0)
            return
        msg := "Обнаружены устаревшие настройки в [Settings]:`n`n"
        for name in legacy
            msg .= "  " name "`n"
        msg .= "`nЭти настройки больше не используются глобально.`n"
            . "Перенесите их в начало нужных профилей, например:`n`n"
            . "[blender.exe]`n"
            . "NoDefaultProfiles = 0`n"
            . "NoGestureDefaultProfiles = -1`n"
            . "TextCtrl_v = 1`n`n"
            . "Если параметр не указан в профиле, используется значение по умолчанию 0."
        UiDialog.MsgBox(msg, "MouseMacros – устаревшие настройки", 48)
    }

    static _LoadScalarSettings() {
        settingsKeys := [
            "DebounceMs",
            "LayerTimeoutMs",
            "LayerTriggers",
            "LayerMaxLevel",
            "ShowDebugTooltip",
            "EditorPath",
            "WarnDuplicates",
            "CopyMenuTimeoutMs",
            "CopyMenuDoubleTapMs"
        ]
        for key in settingsKeys {
            val := IniFile.GetValue("Settings", key, "")
            if (val != "")
                Config.Settings[key] := IsInteger(val) ? Integer(val) : val
        }
        if (Config.Settings["LayerTriggers"] == "") {
            oldFn := IniFile.GetValue("Settings", "FnTrigger", "")
            if (oldFn != "")
                Config.Settings["LayerTriggers"] := oldFn
        }
    }

    static _LoadEditorPath() {
        editorRaw := Config.Settings["EditorPath"]
        if (editorRaw == "")
            return
        parsed := PathSpec.Parse(editorRaw)
        Config.EditorPathInfo := {path: parsed.path, mode: parsed.mode}
    }

    static _LoadFileRun() {
        raw := Config._StripUnquotedComment(IniFile.GetValue("Settings", "FileRun", ""))
        raw := Trim(raw)
        Config.Settings["FileRun"] := raw
        Config.FileRunSet := Map()
        if (raw == "")
            return
        for part in StrSplit(raw, ",") {
            ext := StrLower(Trim(part))
            if (ext == "")
                continue
            if (SubStr(ext, 1, 1) == ".")
                ext := SubStr(ext, 2)
            if (ext != "")
                Config.FileRunSet[ext] := true
        }
    }

    static _LoadInputKeys() {
        for line in IniFile.GetLines("Input") {
            line := Trim(line)
            if (line == "" || SubStr(line, 1, 1) == ";")
                continue
            eqPos := InStr(line, "=")
            if eqPos {
                k := Trim(SubStr(line, 1, eqPos - 1))
                v := Trim(SubStr(line, eqPos + 1))
                if (k != "") {
                    Config.InputKeys.Push(k)
                    if (v != "" && IsInteger(v))
                        Config.InputDebounces[k] := Integer(v)
                }
            } else if (line != "") {
                Config.InputKeys.Push(line)
            }
        }
    }

    static _LoadProgramPaths() {
        for line in IniFile.GetLines("ProgramPaths") {
            line := Trim(line)
            if (line == "" || SubStr(line, 1, 1) == ";")
                continue
            eqPos := InStr(line, "=")
            if !eqPos
                continue
            exe := Trim(SubStr(line, 1, eqPos - 1))
            pathRaw := Trim(SubStr(line, eqPos + 1))
            pathRaw := Config._StripUnquotedComment(pathRaw)
            parsed := PathSpec.Parse(pathRaw)
            if (exe != "" && parsed.path != "")
                Config.ProgramPaths[StrLower(exe)] := {path: parsed.path, mode: parsed.mode}
        }
    }

    static _LoadContextRules() {
        for line in IniFile.GetLines("ContextRules") {
            trimmed := Trim(line)
            if (trimmed == "" || SubStr(trimmed, 1, 1) == ";")
                continue
            eqPos := InStr(trimmed, "=")
            if !eqPos
                continue
            exeKey := StrLower(Trim(SubStr(trimmed, 1, eqPos - 1)))
            val := Trim(SubStr(trimmed, eqPos + 1))
            semiPos := InStr(val, ";")
            if (semiPos > 1)
                val := Trim(SubStr(val, 1, semiPos - 1))
            if (exeKey == "" || val == "")
                continue
            if (StrLower(val) == "url")
                Config.ContextRules[exeKey] := {type: "url"}
            else if RegExMatch(val, "i)^udp:(\d+)$", &m)
                Config.ContextRules[exeKey] := {type: "udp", port: Integer(m[1])}
            else if (StrLower(val) == "class")
                Config.ContextRules[exeKey] := {type: "class"}
        }
    }

    static _LoadGestureSettings() {
        Config.Settings["GestureEnabled"] := Config._ReadBool("GestureEnabled", 1)
        folder := Trim(IniFile.GetValue("Settings", "GestureFolder", ""))
        if (folder != "")
            Config.Settings["GestureFolder"] := folder
        Config.Settings["GestureDistanceThreshold"] := Config._ReadNumber("GestureDistanceThreshold", 10)
        Config.Settings["GestureDifferenceThreshold"] := Config._ReadNumber("GestureDifferenceThreshold", 0.12)
        Config.Settings["GesturePatternDistanceThreshold"] := Config._ReadNumber("GesturePatternDistanceThreshold", 10)
        Config.Settings["GestureDeviationTolerance"] := Config._ReadNumber("GestureDeviationTolerance", 0.15)
        algorithm := Trim(IniFile.GetValue("Settings", "GestureMatchingAlgorithm", ""))
        if (algorithm == "strict" || algorithm == "shape-independent" || algorithm == "combined")
            Config.Settings["GestureMatchingAlgorithm"] := algorithm
        Config.Settings["GestureTrace"] := Config._ReadBool("GestureTrace", 1)
        color := Trim(IniFile.GetValue("Settings", "GestureTraceColor", ""))
        if (color != "")
            Config.Settings["GestureTraceColor"] := color
        Config.Settings["GestureTraceOpacity"] := Config._ReadInt("GestureTraceOpacity", 204, 0, 255)
        width := Config._ReadNumber("GestureTraceWidth", 10)
        if (width < 1)
            width := 10
        Config.Settings["GestureTraceWidth"] := width
        Config.Settings["GestureTraceGrowth"] := Config._ReadBool("GestureTraceGrowth", 1)
        Config.Settings["GestureTraceStepMs"] := Config._ReadInt("GestureTraceStepMs", 0, 0)
        minDistance := Config._ReadNumber("GestureTraceMinDistance", 0)
        if (minDistance < 0)
            minDistance := 0
        Config.Settings["GestureTraceMinDistance"] := minDistance
    }

    static _LoadAnimSettings() {
        folder := Trim(IniFile.GetValue("Settings", "AnimFolder", ""))
        if (folder != "")
            Config.Settings["AnimFolder"] := folder
        defaultMs := Trim(IniFile.GetValue("Settings", "AnimDefaultMs", ""))
        if (defaultMs != "")
            Config.Settings["AnimDefaultMs"] := defaultMs
        fps := Config._ReadInt("AnimFps", 60, 1, 240)
        Config.Settings["AnimFps"] := fps
        ; Анимация по умолчанию для Mouse() без Anim=: "LineN" или "LineN.anim";
        ; пусто / 0 / none - не подставлять.
        animMouse := Trim(IniFile.GetValue("Settings", "AnimMouse", ""))
        animMouse := RegExReplace(animMouse, "i)\.anim$", "")
        if (animMouse = "0" || StrLower(animMouse) = "none")
            animMouse := ""
        Config.Settings["AnimMouse"] := animMouse
    }

    static _ReadBool(key, fallback) {
        raw := Trim(IniFile.GetValue("Settings", key, ""))
        if (raw == "")
            return fallback
        return (raw != "0") ? 1 : 0
    }

    static _ReadInt(key, fallback, minValue := "", maxValue := "") {
        raw := Trim(IniFile.GetValue("Settings", key, ""))
        if (raw == "" || !IsInteger(raw))
            return fallback
        val := Integer(raw)
        if (minValue != "" && val < minValue)
            val := minValue
        if (maxValue != "" && val > maxValue)
            val := maxValue
        return val
    }

    static _ReadNumber(key, fallback) {
        raw := Trim(IniFile.GetValue("Settings", key, ""))
        if (raw == "")
            return fallback
        if !RegExMatch(raw, "^-?\d+(\.\d+)?$")
            return fallback
        return Number(raw)
    }

    static _StripUnquotedComment(raw) {
        inQ := false
        semiPos := 0
        Loop Parse, raw {
            if (A_LoopField == Chr(34))
                inQ := !inQ
            else if (A_LoopField == ";" && !inQ) {
                semiPos := A_Index
                break
            }
        }
        if (semiPos > 1)
            return Trim(SubStr(raw, 1, semiPos - 1))
        return raw
    }
}

class PathSpec {
    static Parse(raw) {
        mode := ""
        text := raw
        if (InStr(text, "user:") == 1) {
            mode := "user"
            text := SubStr(text, 6)
        } else if (InStr(text, "admin:") == 1) {
            mode := "admin"
            text := SubStr(text, 7)
        }
        if RegExMatch(text, "i),\s*([01])\s*$", &m) {
            mode := (m[1] == "1") ? "admin" : "user"
            text := Trim(SubStr(text, 1, StrLen(text) - StrLen(m[0])))
        }
        return {path: Trim(text), mode: mode}
    }
}

; ============================================================================
;  PathUtil - единые правила для путей в settings.ini, макросах и UDP.
;  Относительный путь считается от ПАПКИ СКРИПТА (A_ScriptDir), а не от рабочей
;  папки процесса: скрипт можно запускать с флешки, буква диска не важна.
;    scripts\tool.exe     -> <папка скрипта>\scripts\tool.exe
;    ..\tools\a.exe       -> на уровень выше папки скрипта
;    \tools\a.exe         -> от корня диска, где лежит скрипт
;    C:\x\a.exe, \\srv\share\a.exe - без изменений
;    %USERPROFILE%\a.exe  - переменные окружения раскрываются
;  Для запуска программ: голое имя (notepad.exe) берётся из папки скрипта, если
;  такой файл там лежит, иначе остаётся как есть (поиск по PATH / App Paths).
; ============================================================================
class PathUtil {
    ; убрать пробелы и обрамляющие кавычки, "/" -> "\"
    static Clean(p) {
        p := Trim(p)
        if (StrLen(p) >= 2 && SubStr(p, 1, 1) == '"' && SubStr(p, -1) == '"')
            p := Trim(SubStr(p, 2, StrLen(p) - 2))
        return StrReplace(p, "/", "\")
    }

    static ExpandEnv(p) {
        if !InStr(p, "%")
            return p
        buf := Buffer(65536, 0)
        n := DllCall("ExpandEnvironmentStringsW", "WStr", p, "Ptr", buf, "UInt", 32768, "UInt")
        if (n > 0 && n <= 32768)
            return StrGet(buf, "UTF-16")
        return p
    }

    ; "C:\..." или "\\server\..."
    static IsAbsolute(p) {
        p := PathUtil.Clean(p)
        return (RegExMatch(p, "^[A-Za-z]:\\") || SubStr(p, 1, 2) == "\\") ? true : false
    }

    ; есть ли в строке разделитель или диск (то есть это путь, а не голое имя файла)
    static IsPathLike(p) {
        p := PathUtil.Clean(p)
        return (InStr(p, "\") || RegExMatch(p, "^[A-Za-z]:")) ? true : false
    }

    ; "." и ".." -> реальный путь (shlwapi работает до MAX_PATH, длиннее - как есть)
    static Canon(p) {
        if (StrLen(p) >= 260)
            return p
        buf := Buffer(520, 0)
        if DllCall("shlwapi\PathCanonicalizeW", "Ptr", buf, "WStr", p, "Int")
            return StrGet(buf, "UTF-16")
        return p
    }

    ; Полный путь. Пустая строка -> сама базовая папка.
    static Resolve(p, base := "") {
        p := PathUtil.ExpandEnv(PathUtil.Clean(p))
        if (base == "")
            base := A_ScriptDir
        base := RTrim(PathUtil.Clean(base), "\")
        if (p == "")
            return base
        if (RegExMatch(p, "^[A-Za-z]:") || SubStr(p, 1, 2) == "\\")
            return PathUtil.Canon(p)
        if (SubStr(p, 1, 1) == "\") {
            root := ""
            if RegExMatch(base, "^([A-Za-z]:)", &mr)
                root := mr[1]
            else if RegExMatch(base, "^(\\\\[^\\]+\\[^\\]+)", &mr)
                root := mr[1]
            return PathUtil.Canon(root . p)
        }
        return PathUtil.Canon(base . "\" . p)
    }

    ; Путь к программе/файлу для запуска (см. описание класса про голые имена).
    static ResolveProgram(p) {
        p := PathUtil.ExpandEnv(PathUtil.Clean(p))
        if (p == "")
            return ""
        if PathUtil.IsPathLike(p)
            return PathUtil.Resolve(p)
        cand := A_ScriptDir "\" p
        attr := FileExist(cand)
        if (attr != "" && !InStr(attr, "D"))
            return cand
        return p
    }

    ; Лежит ли path внутри папки dir (по умолчанию - папки скрипта)
    static IsInside(path, dir := "") {
        if (dir == "")
            dir := A_ScriptDir
        d := StrLower(RTrim(PathUtil.Clean(dir), "\")) . "\"
        return (SubStr(StrLower(PathUtil.Clean(path)), 1, StrLen(d)) == d) ? true : false
    }

    ; Путь относительно папки скрипта или "" если файл лежит снаружи
    static RelativeToScript(path) {
        if !PathUtil.IsInside(path)
            return ""
        d := RTrim(PathUtil.Clean(A_ScriptDir), "\")
        return SubStr(PathUtil.Clean(path), StrLen(d) + 2)
    }
}

class MacroTexts {
    static Texts := Map()
    static Counter := 0

    static Get(index) => MacroTexts.Texts[index]

    static ExtractFromLine(line) {
        p1 := InStr(line, Chr(34))
        if (p1 == 0)
            return line
        p2 := InStr(line, Chr(34), , -1)
        if (p1 == p2)
            return line
        textContent := SubStr(line, p1 + 1, p2 - p1 - 1)
        MacroTexts.Counter++
        marker := "__TXT_" MacroTexts.Counter "__"
        MacroTexts.Texts[MacroTexts.Counter] := textContent
        return SubStr(line, 1, p1 - 1) . marker . SubStr(line, p2 + 1)
    }
}