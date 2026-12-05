; ============================================================================
;  ConditionalMacros.ahk
; ----------------------------------------------------------------------------
;  Отдельный конструкторный модуль условных макросов.
; ============================================================================
#Warn All, Off

class ConditionalMacros {
    static Initialized := false
    static FileCache := Map()
    static InlineCache := Map()

    static Settings := Map(
        "Folder", "Macros",
        "Engine", "windows",
        "Language", "ru",
        "ExternalPath", "",
        "ExternalArgs", "{image} stdout -l {lang}",
        "TempFolder", ""
    )

    static TempFolder := ""
    static WinOcrPs1 := ""
    static HelperBat := ""

    static Init() {
        if ConditionalMacros.Initialized
            return

        ConditionalMacros.Settings["Folder"] := Trim(IniFile.GetValue("Settings", "ConditionalMacroFolder", "Macros"))
        ConditionalMacros.Settings["Engine"] := StrLower(Trim(IniFile.GetValue("Settings", "OcrEngine", "windows")))
        ConditionalMacros.Settings["Language"] := Trim(IniFile.GetValue("Settings", "OcrLanguage", "ru"))
        ConditionalMacros.Settings["ExternalPath"] := Trim(IniFile.GetValue("Settings", "OcrExternalPath", ""))
        ConditionalMacros.Settings["ExternalArgs"] := Trim(IniFile.GetValue("Settings", "OcrExternalArgs", "{image} stdout -l {lang}"))

        rawTemp := Trim(IniFile.GetValue("Settings", "OcrTempFolder", ""))

        if (rawTemp == "")
            rawTemp := A_ScriptDir "\OcrTemp"
        else
            rawTemp := PathUtil.Resolve(rawTemp)

        ConditionalMacros.TempFolder := RTrim(rawTemp, "\")
        ConditionalMacros.WinOcrPs1 := ConditionalMacros.TempFolder "\WindowsOcr.ps1"
        ConditionalMacros.HelperBat := ConditionalMacros.TempFolder "\OcrHelper.bat"

        ConditionalMacros.EnsureTemp()
        ConditionalMacros._EnsureOcrHelpers()
        ConditionalMacros.LoadAllFiles()

        ConditionalMacros.Initialized := true
    }

    static EnsureTemp() {
        if !DirExist(ConditionalMacros.TempFolder) {
            try DirCreate(ConditionalMacros.TempFolder)
        }
    }

    static _Folder() {
        folder := ConditionalMacros.Settings["Folder"]

        folder := PathUtil.Resolve(folder)

        return RTrim(folder, "\")
    }

    static LoadAllFiles() {
        ConditionalMacros.FileCache := Map()
        folder := ConditionalMacros._Folder()

        if !DirExist(folder) {
            try DirCreate(folder)
            return
        }

        Loop Files, folder "\*.mmf", "R" {
            fullPath := A_LoopFileFullPath
            rel := SubStr(fullPath, StrLen(folder) + 2)
            relNoExt := RegExReplace(rel, "i)\.mmf$", "")
            key := StrLower(relNoExt)

            try {
                content := FileRead(fullPath, "UTF-8")
                ast := ConditionalMacroParser.ParseText(content)
                ConditionalMacros.FileCache[key] := ast
            } catch as e {
                Logger.Error("ConditionalMacros", "Ошибка загрузки '" fullPath "': " e.Message)
                ConditionalMacros.FileCache[key] := []
            }
        }
    }

    static ResolveFile(name) {
        name := Trim(name)

        if (StrLen(name) >= 2 && SubStr(name, 1, 1) == '"' && SubStr(name, -1) == '"')
            name := SubStr(name, 2, StrLen(name) - 2)

        name := StrReplace(name, "/", "\")
        low := StrLower(name)

        if RegExMatch(low, "i)\.mmf$")
            lowNoExt := SubStr(low, 1, StrLen(low) - 4)
        else
            lowNoExt := low

        if ConditionalMacros.FileCache.Has(lowNoExt)
            return ConditionalMacros.FileCache[lowNoExt]

        if ConditionalMacros.FileCache.Has(low)
            return ConditionalMacros.FileCache[low]

        return ""
    }

    static RunFromGesture(raw, released, keyLabel, suffix) {
        st := {forceStop: false, held: false}
        fn := () => ConditionalMacros._GestureThread(raw, st, released)
        SetTimer(fn, -1)
        UI.DebugTip(keyLabel suffix " [cond macro] -> '" raw "'")
    }

    static _GestureThread(raw, st, released) {
        try ConditionalMacroAction.Execute(raw, st)
        finally GestureEngine.RestoreKeyboardModifiers(released)
    }

    static _EnsureOcrHelpers() {
        if !FileExist(ConditionalMacros.WinOcrPs1) {
            ps := "
(
param([string]$ImagePath, [string]$Language = '', [string]$OutPath = '')
try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation``1' })[0]
    function Await($WinRTTask, $ResultType) {
        $asTask = $asTaskGeneric.MakeGenericMethod($ResultType)
        $netTask = $asTask.Invoke($null, @($WinRTTask))
        $netTask.Wait(-1) | Out-Null
        $netTask.Result
    }
    $null = [Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime]
    $null = [Windows.Graphics.Imaging.BitmapDecoder,Windows.Foundation,ContentType=WindowsRuntime]
    $null = [Windows.Storage.StorageFile,Windows.Foundation,ContentType=WindowsRuntime]
    $file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($ImagePath)) ([Windows.Storage.StorageFile])
    $stream = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
    $decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
    $bitmap = Await ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
    $engine = $null
    if ($Language -ne '') {
        try {
            $null = [Windows.Globalization.Language,Windows.Foundation,ContentType=WindowsRuntime]
            $lang = [Windows.Globalization.Language]::new($Language)
            $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($lang)
        } catch { $engine = $null }
    }
    if ($null -eq $engine) { $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages() }
    if ($null -eq $engine) { exit 0 }
    $result = Await ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
    $text = [string]$result.Text
    if ($OutPath -ne '') { $text | Out-File -FilePath $OutPath -Encoding utf8 } else { Write-Output $text }
} catch { exit 0 }
)"
            try FileAppend(ps, ConditionalMacros.WinOcrPs1, "UTF-8")
        }

        if !FileExist(ConditionalMacros.HelperBat) {
            q := Chr(34)
            bat := "@echo off" . "`r`n"
            bat .= "powershell -NoProfile -ExecutionPolicy Bypass -File " . q . "%~1" . q . " -ImagePath " . q . "%~2" . q . " -Language " . q . "%~3" . q . " -OutPath " . q . "%~4" . q
            try FileAppend(bat, ConditionalMacros.HelperBat, "UTF-8")
        }
    }
}

class ConditionalMacroSpec {
    static LooksLikeConditional(raw) {
        return RegExMatch(raw, "i)^(Macro|MacroInline)\s*\(")
    }

    static Parse(raw) {
        raw := Trim(raw)

        if RegExMatch(raw, "i)^MacroInline\s*\((.*)\)\s*$", &m)
            return {isInline: true, body: Trim(m[1])}

        if RegExMatch(raw, "i)^Macro\s*\((.*)\)\s*$", &m) {
            body := Trim(m[1])

            if (StrLen(body) >= 2 && SubStr(body, 1, 1) == '"' && SubStr(body, -1) == '"')
                body := SubStr(body, 2, StrLen(body) - 2)

            return {isInline: false, body: body}
        }

        return ""
    }
}

class ConditionalMacroParser {
    static ParseText(content) {
        lines := StrSplit(content, "`n", "`r")
        root := []
        stack := []
        currentList := root

        for rawLine in lines {
            line := ConditionalMacroParser._StripComment(rawLine)
            line := Trim(line)

            if (line == "")
                continue

            low := StrLower(line)

            if (low == "endif") {
                if (stack.Length == 0)
                    throw Error("endif без if")
                top := stack.Pop()
                currentList := top.parentList
                continue
            }

            if (low == "else") {
                if (stack.Length == 0)
                    throw Error("else без if")
                top := stack[stack.Length]
                if (top.stage == "else")
                    throw Error("else уже был")
                top.stage := "else"
                currentList := top.node.elseSteps
                continue
            }

            if RegExMatch(line, "i)^elif\s+(.*)$", &m) || RegExMatch(line, "i)^elseif\s+(.*)$", &m) {
                if (stack.Length == 0)
                    throw Error("elif без if")
                top := stack[stack.Length]
                if (top.stage == "else")
                    throw Error("elif после else")
                cond := Trim(m[1])
                top.node.branches.Push({cond: cond, steps: []})
                currentList := top.node.branches[top.node.branches.Length].steps
                continue
            }

            if RegExMatch(line, "i)^if\s+(.*)$", &m) {
                cond := Trim(m[1])
                node := {type: "if", branches: [{cond: cond, steps: []}], elseSteps: []}
                currentList.Push(node)
                stack.Push({node: node, parentList: currentList, stage: "if"})
                currentList := node.branches[1].steps
                continue
            }

            if RegExMatch(line, "i)^(value[A-Za-z0-9_]*)\s*=\s*(.+)$", &m) {
                currentList.Push({type: "assign", name: StrLower(m[1]), expr: Trim(m[2])})
                continue
            }

            currentList.Push({type: "step", line: line})
        }

        if (stack.Length > 0)
            throw Error("Не хватает endif")

        return root
    }

    static ParseInline(text) {
        text := Trim(text)

        if (text == "")
            return []

        if !RegExMatch(text, "i)^\s*if\s+", &m)
            throw Error("Inline: ожидается if")

        node := {type: "if", branches: [], elseSteps: []}
        pos := StrLen(m[0]) + 1

        brace := InStr(text, "{", , pos)
        if (brace == 0)
            throw Error("Inline: нет { после if")

        cond := Trim(SubStr(text, pos, brace - pos))
        endBrace := ConditionalMacroParser._FindMatchingBrace(text, brace)
        block := SubStr(text, brace + 1, endBrace - brace - 1)

        node.branches.Push({cond: cond, steps: [{type: "inlineBlock", text: block}]})
        pos := endBrace + 1

        Loop {
            remaining := LTrim(SubStr(text, pos))

            if (remaining == "")
                break

            pos := InStr(text, remaining, , pos)
            lowRem := StrLower(remaining)

            if (SubStr(lowRem, 1, 4) == "elif") {
                pos += 4

                brace := InStr(text, "{", , pos)
                if (brace == 0)
                    throw Error("Inline: нет { после elif")

                cond := Trim(SubStr(text, pos, brace - pos))
                endBrace := ConditionalMacroParser._FindMatchingBrace(text, brace)
                block := SubStr(text, brace + 1, endBrace - brace - 1)

                node.branches.Push({cond: cond, steps: [{type: "inlineBlock", text: block}]})
                pos := endBrace + 1
            } else if (SubStr(lowRem, 1, 4) == "else") {
                pos += 4

                brace := InStr(text, "{", , pos)
                if (brace == 0)
                    throw Error("Inline: нет { после else")

                endBrace := ConditionalMacroParser._FindMatchingBrace(text, brace)
                block := SubStr(text, brace + 1, endBrace - brace - 1)

                node.elseSteps.Push({type: "inlineBlock", text: block})
                pos := endBrace + 1
                break
            } else {
                throw Error("Inline: неизвестный блок после условия")
            }
        }

        return [node]
    }

    static _FindMatchingBrace(text, startPos) {
        depth := 0
        inQ := false
        len := StrLen(text)

        Loop len - startPos + 1 {
            i := startPos + A_Index - 1
            ch := SubStr(text, i, 1)

            if (ch == '"')
                inQ := !inQ

            if !inQ {
                if (ch == "{")
                    depth++
                else if (ch == "}") {
                    depth--
                    if (depth == 0)
                        return i
                }
            }
        }

        throw Error("Inline: нет закрывающей }")
    }

    static _StripComment(line) {
        inQ := false

        Loop Parse, line {
            ch := A_LoopField

            if (ch == '"')
                inQ := !inQ
            else if (ch == ";" && !inQ)
                return SubStr(line, 1, A_Index - 1)
        }

        return line
    }

    static SplitTopArgs(s) {
        parts := []
        current := ""
        paren := 0
        bracket := 0
        inQ := false

        Loop Parse, s {
            ch := A_LoopField

            if (ch == '"')
                inQ := !inQ

            if !inQ {
                if (ch == "(")
                    paren++
                else if (ch == ")")
                    paren--
                else if (ch == "[")
                    bracket++
                else if (ch == "]")
                    bracket--
                else if (ch == "," && paren == 0 && bracket == 0) {
                    if (Trim(current) != "")
                        parts.Push(Trim(current))
                    current := ""
                    continue
                }
            }

            current .= ch
        }

        if (Trim(current) != "")
            parts.Push(Trim(current))

        return parts
    }

    static SplitSteps(text) {
        parts := []
        current := ""
        paren := 0
        bracket := 0
        inQ := false

        Loop Parse, text {
            ch := A_LoopField

            if (ch == '"')
                inQ := !inQ

            if !inQ {
                if (ch == "(")
                    paren++
                else if (ch == ")")
                    paren--
                else if (ch == "[")
                    bracket++
                else if (ch == "]")
                    bracket--
                else if (ch == "," && paren == 0 && bracket == 0) {
                    if (Trim(current) != "")
                        parts.Push(Trim(current))
                    current := ""
                    continue
                }
            }

            current .= ch
        }

        if (Trim(current) != "")
            parts.Push(Trim(current))

        return parts
    }
}

class ConditionalMacroAction {
    static Execute(raw, st := "") {
        spec := ConditionalMacroSpec.Parse(raw)

        if (spec == "") {
            ConditionalMacroAction._ErrorTip("ConditionalMacro: ошибка синтаксиса")
            Logger.Error("ConditionalMacro", "Не удалось разобрать: " raw)
            return
        }

        ast := ""

        if spec.isInline {
            key := StrLower(spec.body)

            if !ConditionalMacros.InlineCache.Has(key) {
                try {
                    ConditionalMacros.InlineCache[key] := ConditionalMacroParser.ParseInline(spec.body)
                } catch as e {
                    Logger.Error("ConditionalMacroInline", e.Message)
                    ConditionalMacros.InlineCache[key] := []
                }
            }

            ast := ConditionalMacros.InlineCache[key]
        } else {
            ast := ConditionalMacros.ResolveFile(spec.body)

            if (ast == "") {
                ConditionalMacroAction._ErrorTip("ConditionalMacro: файл '" spec.body "' не найден")
                Logger.Error("ConditionalMacro", "Файл макроса не найден: " spec.body)
                return
            }
        }

        if !IsObject(ast) || (ast.Length == 0)
            return

        if !IsObject(st)
            st := {forceStop: false, held: false}

        executor := {vars: ConditionalMacroVars(), st: st}

        ; ИСПРАВЛЕНИЕ (многострочные макросы):
        ; зажатые через (клавиша)down клавиши живут в st.macroHeldKeys
        ; на протяжении ВСЕХ шагов условного макроса. Отпускаем их только
        ; здесь, в самом конце (или при ошибке/прерывании) — в finally.
        try {
            ConditionalMacroExecutor.RunNodes(ast, executor)
        } catch as e {
            Logger.Error("ConditionalMacro", "Ошибка выполнения: " e.Message)
            ConditionalMacroAction._ErrorTip("ConditionalMacro: ошибка выполнения")
        } finally {
            MacroEngine.ReleaseAllMacroHeld(st)
        }
    }

    static _ErrorTip(msg) {
        Toast.Show(msg, 16, Timing.ERROR_TIP_MS, , , "error")
    }
}

class ConditionalMacroExecutor {
    static RunNodes(nodes, ex) {
        for node in nodes {
            if ex.st.forceStop
                break

            if (node.type == "if")
                ConditionalMacroExecutor._RunIf(node, ex)
            else if (node.type == "assign")
                ConditionalMacroExecutor._Assign(node.name, node.expr, ex)
            else if (node.type == "step")
                ConditionalMacroExecutor._RunStepLine(node.line, ex)
            else if (node.type == "inlineBlock")
                ConditionalMacroExecutor._RunStepLine(node.text, ex)
        }
    }

    static _RunIf(node, ex) {
        cache := Map()

        for branch in node.branches {
            if ex.st.forceStop
                return

            try OverlayBridge.StepOf(ex.st, {type: "if", value: branch.cond, key: ""})
            if ConditionalMacroExecutor._EvalCondition(branch.cond, ex, cache) {
                ConditionalMacroExecutor.RunNodes(branch.steps, ex)
                return
            }
        }

        if (node.elseSteps.Length > 0)
            ConditionalMacroExecutor.RunNodes(node.elseSteps, ex)
    }

    static _RunStepLine(line, ex) {
        line := Trim(line)

        if (line == "")
            return

        if RegExMatch(line, "i),\s*\[\s*\{?\s*(num|text|value[A-Za-z0-9_]*)\s*\}?\s*\]\s*$", &m) {
            baseLine := Trim(SubStr(line, 1, StrLen(line) - StrLen(m[0])))
            repeatCount := ConditionalMacroExecutor._IntVar(m[1], ex.vars)

            if (repeatCount < 1)
                return

            Loop repeatCount {
                if ex.st.forceStop
                    return
                ConditionalMacroExecutor._RunStepLineOnce(baseLine, ex)
            }
            return
        }

        if RegExMatch(line, "i),\s*\[(-?\d+)\]\s*$", &m) {
            baseLine := Trim(SubStr(line, 1, StrLen(line) - StrLen(m[0])))
            repeatCount := Integer(m[1])

            if (repeatCount < 1)
                return

            Loop repeatCount {
                if ex.st.forceStop
                    return
                ConditionalMacroExecutor._RunStepLineOnce(baseLine, ex)
            }
            return
        }

        ConditionalMacroExecutor._RunStepLineOnce(line, ex)
    }

    static _RunStepLineOnce(line, ex) {
        parts := ConditionalMacroParser.SplitSteps(line)

        for part in parts {
            if ex.st.forceStop
                return

            part := Trim(part)

            if (part == "")
                continue

            if RegExMatch(part, "i)^(value[A-Za-z0-9_]*)\s*=\s*(.+)$", &m) {
                ConditionalMacroExecutor._Assign(StrLower(m[1]), Trim(m[2]), ex)
                continue
            }

            ConditionalMacroExecutor._RunSingleStep(part, ex)
        }
    }

    static _RunSingleStep(part, ex) {
        if ex.st.forceStop
            return

        expanded := ConditionalMacroExecutor._ExpandVars(part, ex.vars)
        processed := MacroTexts.ExtractFromLine(expanded)

        ; ВАЖНО: здесь вызываем обычный Execute (не ExecuteAndRelease),
        ; чтобы зажатые (клавиша)down сохранялись между строками/шагами
        ; условного макроса. Отпускание — в finally ConditionalMacroAction.Execute.
        try {
            MacroEngine.Execute(processed, ex.st, "")
        } catch as e {
            Logger.Error("ConditionalMacroStep", e.Message)
        }
    }

    static _Assign(name, expr, ex) {
        try {
            val := ConditionalMacroMath.Eval(expr, ex.vars)
        } catch {
            val := 0
        }
        ex.vars.Set(name, val)
    }

    static _EvalCondition(cond, ex, cache) {
        cond := Trim(cond)

        if (cond == "")
            return false

        if RegExMatch(cond, "i)^not\s+(.*)$", &m)
            return !ConditionalMacroExecutor._EvalCondition(m[1], ex, cache)

        if RegExMatch(cond, "i)^image\s*\((.*)\)\s*$", &m)
            return ConditionalMacroConditions.EvalImage(m[1], ex)

        if RegExMatch(cond, "i)^num\s*\((.*)\)\s*$", &m)
            return ConditionalMacroConditions.EvalNum(m[1], ex, cache)

        if RegExMatch(cond, "i)^text\s*\((.*)\)\s*$", &m)
            return ConditionalMacroConditions.EvalText(m[1], ex, cache)

        if RegExMatch(cond, "i)^none\s*\((.*)\)\s*$", &m)
            return ConditionalMacroConditions.EvalNone(m[1], ex, cache)

        return false
    }

    static _ExpandVars(text, vars) {
        while RegExMatch(text, "i)\[\s*\{?\s*(num|text|value[A-Za-z0-9_]*)\s*\}?\s*\]", &m) {
            intVal := ConditionalMacroExecutor._IntVar(m[1], vars)
            text := SubStr(text, 1, m.Pos - 1) "[" intVal "]" SubStr(text, m.Pos + StrLen(m[0]))
        }

        while RegExMatch(text, "i)\{\s*(num|text|value[A-Za-z0-9_]*)\s*\}", &m) {
            val := ConditionalMacroExecutor._StringVar(m[1], vars)
            text := SubStr(text, 1, m.Pos - 1) val SubStr(text, m.Pos + StrLen(m[0]))
        }

        return text
    }

    static _IntVar(name, vars) {
        v := vars.Get(name, "")

        if (v == "")
            return 0

        if IsNumber(v)
            num := Number(v)
        else {
            s := StrReplace(String(v), ",", ".")

            if RegExMatch(s, "^-?\d+(\.\d+)?$")
                num := Number(s)
            else
                return 0
        }

        if (num >= 0)
            return Integer(Floor(num))

        return Integer(Ceil(num))
    }

    static _StringVar(name, vars) {
        v := vars.Get(name, "")

        if IsNumber(v)
            return String(v)

        s := String(v)
        s := StrReplace(s, "`r", " ")
        s := StrReplace(s, "`n", " ")
        s := StrReplace(s, '"', "'")
        s := StrReplace(s, "{", "(")
        s := StrReplace(s, "}", ")")

        return s
    }
}

class ConditionalMacroConditions {
    static EvalImage(inner, ex) {
        args := ConditionalMacroParser.SplitTopArgs(inner)

        if (args.Length == 0)
            return false

        block := Trim(args[1])

        if (SubStr(block, 1, 1) != "[")
            return false

        mode := (args.Length >= 2) ? Trim(args[2]) : MouseClickSpec._DefaultCoordMode()
        mouseRaw := "Mouse(" block ",LButton," mode ")"

        spec := MouseClickSpec.TryParse(mouseRaw)

        if (spec == "" || !spec.isImage)
            return false

        return ConditionalMacroImage.Find(spec, mode)
    }

    static EvalNum(inner, ex, cache) {
        args := ConditionalMacroParser.SplitTopArgs(inner)

        if (args.Length == 0)
            return false

        if (SubStr(args[1], 1, 1) == "[") {
            area := args[1]
            mode := (args.Length >= 2) ? Trim(args[2]) : "screen"

            ocr := ConditionalMacroOcr.Get(area, mode, "", ex, cache)

            if ocr.isNumber {
                ex.vars.Set("num", ocr.number)
                return true
            }

            ex.vars.Set("num", "")
            return false
        }

        if (args.Length < 2)
            return false

        opVal := Trim(args[1])
        area := args[2]
        mode := (args.Length >= 3) ? Trim(args[3]) : "screen"

        ocr := ConditionalMacroOcr.Get(area, mode, "", ex, cache)

        if !ocr.isNumber {
            ex.vars.Set("num", "")
            return false
        }

        ex.vars.Set("num", ocr.number)

        if !RegExMatch(opVal, "^(>=|<=|!=|=|>|<)?\s*(-?\d+(?:\.\d+)?)$", &m)
            return false

        op := (m[1] != "") ? m[1] : "="
        expected := Number(m[2])

        switch op {
            case "=":
                return Abs(ocr.number - expected) < 0.000001
            case "!=":
                return Abs(ocr.number - expected) >= 0.000001
            case ">":
                return ocr.number > expected
            case "<":
                return ocr.number < expected
            case ">=":
                return ocr.number >= expected
            case "<=":
                return ocr.number <= expected
        }

        return false
    }

    static EvalText(inner, ex, cache) {
        args := ConditionalMacroParser.SplitTopArgs(inner)

        if (args.Length == 0)
            return false

        lang := ""
        targetText := ""
        area := ""
        mode := "screen"

        first := Trim(args[1])

        if (SubStr(first, 1, 1) == "[") {
            area := first
            mode := (args.Length >= 2) ? Trim(args[2]) : "screen"
        } else {
            parsed := ConditionalMacroConditions._ParseTextTarget(first)

            if (parsed != "") {
                lang := parsed.lang
                targetText := parsed.text
                area := (args.Length >= 2) ? Trim(args[2]) : ""
                mode := (args.Length >= 3) ? Trim(args[3]) : "screen"
            } else {
                lang := first
                area := (args.Length >= 2) ? Trim(args[2]) : ""
                mode := (args.Length >= 3) ? Trim(args[3]) : "screen"
            }
        }

        if (area == "")
            return false

        ocr := ConditionalMacroOcr.Get(area, mode, lang, ex, cache)

        if ocr.isText {
            if (targetText != "") {
                if (InStr(StrLower(ocr.text), StrLower(targetText)) > 0) {
                    ex.vars.Set("text", ocr.text)
                    return true
                } else {
                    ex.vars.Set("text", "")
                    return false
                }
            } else {
                ex.vars.Set("text", ocr.text)
                return true
            }
        }

        ex.vars.Set("text", "")
        return false
    }

    static _ParseTextTarget(arg) {
        arg := Trim(arg)

        if !InStr(arg, Chr(34))
            return ""

        q := Chr(34)
        regexPattern := "i)^([A-Za-z0-9_-]*)\s*" . q . "(.*)" . q . "\s*$"

        if RegExMatch(arg, regexPattern, &m) {
            return {lang: m[1], text: m[2]}
        }

        return ""
    }

    static EvalNone(inner, ex, cache) {
        args := ConditionalMacroParser.SplitTopArgs(inner)

        if (args.Length == 0)
            return false

        area := args[1]
        mode := (args.Length >= 2) ? Trim(args[2]) : "screen"

        ocr := ConditionalMacroOcr.Get(area, mode, "", ex, cache)

        if (ocr.raw == "")
            return true

        if ocr.isNumber
            ex.vars.Set("num", ocr.number)

        if ocr.isText
            ex.vars.Set("text", ocr.text)

        return false
    }
}

class ConditionalMacroImage {
    static Find(spec, mode) {
        path := MouseImageSearch.ResolveImagePath(spec.img.file)

        if (path == "") {
            Logger.Error("ConditionalMacroImage", "Файл картинки не найден: " spec.img.file)
            return false
        }

        area := MouseClickAction._GetAreaRect(mode)

        x1 := MouseImageSearch._ResolveX(spec.img.x1, spec.img.x1p, area, 0)
        y1 := MouseImageSearch._ResolveY(spec.img.y1, spec.img.y1p, area, 0)
        x2 := MouseImageSearch._ResolveX(spec.img.x2, spec.img.x2p, area, 0)
        y2 := MouseImageSearch._ResolveY(spec.img.y2, spec.img.y2p, area, 0)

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

        w := 0
        h := 0

        if MouseImageSearch.GetImageSize(path, &w, &h) {
            rw := x2 - x1
            rh := y2 - y1

            if (w > rw || h > rh) {
                Logger.Error("ConditionalMacroImage", "Область меньше картинки: " spec.img.file)
                return false
            }
        }

        oldPixelCoord := A_CoordModePixel
        CoordMode("Pixel", mode)

        imageParam := path
        variation := spec.img.variation

        if (variation < 0)
            variation := MouseImageSearch._DefaultVariation()

        if (variation > 0)
            imageParam := "*" variation " " path

        foundX := 0
        foundY := 0
        result := 0

        try {
            result := ImageSearch(&foundX, &foundY, x1, y1, x2, y2, imageParam)
        } catch {
            result := 0
        }

        CoordMode("Pixel", oldPixelCoord)

        return (result == 1)
    }
}

class ConditionalMacroOcr {
    static Get(area, mode, lang, ex, cache) {
        key := StrLower(Trim(area)) "|" StrLower(Trim(mode)) "|" StrLower(Trim(lang))

        if cache.Has(key)
            return cache[key]

        ; метки для оверлея: OCR блокирует поток (RunWait), по ним видно, что макрос не завис
        try OverlayBridge.StepOf(ex.st, {type: "ocr", value: "старт " area, key: ""})
        t0 := A_TickCount
        res := ConditionalMacroOcr.Recognize(area, mode, lang)
        cache[key] := res
        try OverlayBridge.StepOf(ex.st, {type: "ocr", value: "готово за " (A_TickCount - t0) " мс: '" SubStr(res.raw, 1, 30) "'", key: ""})

        return res
    }

    static Recognize(area, mode, lang) {
        result := {raw: "", isNumber: false, isText: false, number: 0, text: ""}

        if !ConditionalMacroOcr.ResolveArea(area, mode, &sx, &sy, &sw, &sh)
            return result

        if (sw < 1 || sh < 1)
            return result

        ConditionalMacros.EnsureTemp()

        stamp := A_TickCount "_" Random(1000, 999999)
        imgPath := ConditionalMacros.TempFolder "\cap_" stamp ".png"
        outPath := ConditionalMacros.TempFolder "\ocr_" stamp ".txt"

        if !ConditionalMacroScreen.Capture(sx, sy, sw, sh, imgPath)
            return result

        try {
            engine := ConditionalMacros.Settings["Engine"]

            if (engine == "external")
                ConditionalMacroOcr._RunExternal(imgPath, outPath, lang)
            else
                ConditionalMacroOcr._RunWindows(imgPath, outPath, lang)

            if FileExist(outPath) {
                raw := FileRead(outPath, "UTF-8")
                ConditionalMacroOcr._Classify(raw, result)
            }
        } catch as e {
            Logger.Error("ConditionalMacroOcr", e.Message)
        }

        try FileDelete(imgPath)
        try FileDelete(outPath)

        return result
    }

    static ResolveArea(areaStr, mode, &sx, &sy, &sw, &sh) {
        sx := 0
        sy := 0
        sw := 0
        sh := 0

        if !RegExMatch(areaStr, "i)^\s*\[(.*)\]\s*$", &m)
            return false

        parts := StrSplit(m[1], ",")

        if (parts.Length < 4)
            return false

        coords := []
        percs := []

        Loop 4 {
            token := Trim(parts[A_Index])
            percent := false

            if (SubStr(token, -1) == "%") {
                percent := true
                token := SubStr(token, 1, StrLen(token) - 1)
            }

            if !RegExMatch(token, "^-?\d+(\.\d+)?$")
                return false

            coords.Push(Number(token))
            percs.Push(percent)
        }

        rect := MouseClickAction._GetAreaRect(mode)

        x1 := MouseImageSearch._ResolveX(coords[1], percs[1], rect, 0)
        y1 := MouseImageSearch._ResolveY(coords[2], percs[2], rect, 0)
        x2 := MouseImageSearch._ResolveX(coords[3], percs[3], rect, 0)
        y2 := MouseImageSearch._ResolveY(coords[4], percs[4], rect, 0)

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

        ox := 0
        oy := 0

        if (mode == "window") {
            try WinGetPos(&ox, &oy, &ww, &hh, "A")
        } else if (mode == "client") {
            try WinGetClientPos(&ox, &oy, &cw, &ch, "A")
        }

        sx := Round(x1 + ox)
        sy := Round(y1 + oy)
        sw := Round(x2 - x1)
        sh := Round(y2 - y1)

        return (sw > 0 && sh > 0)
    }

    static _RunWindows(imgPath, outPath, lang) {
        if !FileExist(ConditionalMacros.HelperBat) || !FileExist(ConditionalMacros.WinOcrPs1)
            return

        langTag := ConditionalMacroOcr._LangTag(lang)

        try {
            RunWait(
                '"' ConditionalMacros.HelperBat '" "' ConditionalMacros.WinOcrPs1 '" "' imgPath '" "' langTag '" "' outPath '"',
                A_ScriptDir,
                "Hide"
            )
        } catch as e {
            Logger.Error("ConditionalMacroOcrWindows", e.Message)
        }
    }

    static _RunExternal(imgPath, outPath, lang) {
        path := ConditionalMacros.Settings["ExternalPath"]

        if (path == "")
            return

        path := PathUtil.ResolveProgram(path)

        args := ConditionalMacros.Settings["ExternalArgs"]
        langCode := ConditionalMacroOcr._ExternalLang(lang)

        command := '"' path '"'

        if (args != "")
            command .= " " args

        if InStr(command, "{out}") {
            command := StrReplace(command, '"{out}"', '"' outPath '"')
            command := StrReplace(command, "{out}", '"' outPath '"')
        } else {
            command .= ' > "' outPath '"'
        }

        command := StrReplace(command, '"{image}"', '"' imgPath '"')
        command := StrReplace(command, "{image}", '"' imgPath '"')
        command := StrReplace(command, "{lang}", langCode)

        cmdPath := ConditionalMacros.TempFolder "\ext_" A_TickCount "_" Random(1000, 999999) ".cmd"

        try {
            FileAppend("@echo off`n" command, cmdPath, "UTF-8")
            RunWait('"' cmdPath '"', A_ScriptDir, "Hide")
        } catch as e {
            Logger.Error("ConditionalMacroOcrExternal", e.Message)
        }

        try FileDelete(cmdPath)
    }

    static _LangTag(lang) {
        if (lang == "")
            lang := ConditionalMacros.Settings["Language"]

        low := StrLower(lang)

        map := Map(
            "ru", "ru-RU",
            "en", "en-US",
            "de", "de-DE",
            "fr", "fr-FR"
        )

        if map.Has(low)
            return map[low]

        if InStr(lang, "-")
            return lang

        return low
    }

    static _ExternalLang(lang) {
        if (lang == "")
            lang := ConditionalMacros.Settings["Language"]

        low := StrLower(lang)

        map := Map(
            "ru", "rus",
            "en", "eng",
            "de", "deu",
            "fr", "fra"
        )

        if map.Has(low)
            return map[low]

        return lang
    }

    static _Classify(raw, result) {
        raw := Trim(raw)
        raw := RegExReplace(raw, "\s+", " ")

        result.raw := raw

        if (raw == "")
            return

        numText := StrReplace(raw, ",", ".")

        if RegExMatch(numText, "^-?\d+(?:\.\d+)?$") {
            result.isNumber := true
            result.number := Number(numText)
            return
        }

        result.isText := true
        result.text := raw
    }
}

class ConditionalMacroScreen {
    ; Рисует текущий указатель мыши в memDC; (ox, oy) - экранные координаты левого верхнего угла снимка.
    static _DrawCursor(hdc, ox, oy) {
        try {
            ci := Buffer(A_PtrSize == 8 ? 24 : 20, 0)
            NumPut("UInt", ci.Size, ci, 0)
            if !DllCall("GetCursorInfo", "Ptr", ci, "Int")
                return
            if !(NumGet(ci, 4, "UInt") & 1)
                return
            hCur := NumGet(ci, 8, "Ptr")
            cx := NumGet(ci, 8 + A_PtrSize, "Int")
            cy := NumGet(ci, 12 + A_PtrSize, "Int")
            if !hCur
                return
            hx := 0
            hy := 0
            ii := Buffer(A_PtrSize == 8 ? 32 : 20, 0)
            if DllCall("GetIconInfo", "Ptr", hCur, "Ptr", ii, "Int") {
                hx := NumGet(ii, 4, "UInt")
                hy := NumGet(ii, 8, "UInt")
                maskOff := (A_PtrSize == 8) ? 16 : 12
                hbm1 := NumGet(ii, maskOff, "Ptr")
                hbm2 := NumGet(ii, maskOff + A_PtrSize, "Ptr")
                if hbm1
                    DllCall("DeleteObject", "Ptr", hbm1)
                if hbm2
                    DllCall("DeleteObject", "Ptr", hbm2)
            }
            DllCall("DrawIconEx", "Ptr", hdc, "Int", cx - ox - hx, "Int", cy - oy - hy
                , "Ptr", hCur, "Int", 0, "Int", 0, "UInt", 0, "Ptr", 0, "UInt", 3)
        }
    }

    ; withCursor: дорисовать указатель мыши (BitBlt с экрана его не захватывает).
    static Capture(x, y, w, h, path, withCursor := false) {
        try {
            if (w <= 0 || h <= 0)
                return false

            MouseImageSearch.EnsureGdiPlus()

            if (MouseImageSearch.GdipToken == 0)
                return false

            screenDC := DllCall("GetDC", "Ptr", 0, "Ptr")

            if !screenDC
                return false

            memDC := DllCall("CreateCompatibleDC", "Ptr", screenDC, "Ptr")

            if !memDC {
                DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDC)
                return false
            }

            hbm := DllCall("CreateCompatibleBitmap", "Ptr", screenDC, "Int", w, "Int", h, "Ptr")

            if !hbm {
                DllCall("DeleteDC", "Ptr", memDC, "Ptr")
                DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDC)
                return false
            }

            old := DllCall("SelectObject", "Ptr", memDC, "Ptr", hbm, "Ptr")

            DllCall(
                "BitBlt",
                "Ptr", memDC,
                "Int", 0,
                "Int", 0,
                "Int", w,
                "Int", h,
                "Ptr", screenDC,
                "Int", x,
                "Int", y,
                "UInt", 0x00CC0020
            )

            if withCursor
                ConditionalMacroScreen._DrawCursor(memDC, x, y)

            DllCall("SelectObject", "Ptr", memDC, "Ptr", old, "Ptr")

            pBitmap := 0

            status := DllCall(
                "gdiplus\GdipCreateBitmapFromHBITMAP",
                "Ptr", hbm,
                "Ptr", 0,
                "Ptr*", &pBitmap,
                "Int"
            )

            DllCall("DeleteObject", "Ptr", hbm)
            DllCall("DeleteDC", "Ptr", memDC, "Ptr")
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDC)

            if (status != 0 || pBitmap == 0)
                return false

            clsid := Buffer(16, 0)
            DllCall("ole32\CLSIDFromString", "WStr", "{557CF406-1A04-11D3-9A73-0000F81EF32E}", "Ptr", clsid, "Int")

            DllCall(
                "gdiplus\GdipSaveImageToFile",
                "Ptr", pBitmap,
                "WStr", path,
                "Ptr", clsid,
                "Ptr", 0,
                "Int"
            )

            DllCall("gdiplus\GdipDisposeImage", "Ptr", pBitmap, "Int")

            return FileExist(path) != ""
        } catch as e {
            Logger.Error("ConditionalMacroScreen", e.Message)
            return false
        }
    }
}

class ConditionalMacroVars {
    __New() {
        this.data := Map()
    }

    Set(name, value) {
        this.data[StrLower(name)] := value
    }

    Get(name, default := "") {
        name := StrLower(name)
        return this.data.Has(name) ? this.data[name] : default
    }

    GetNumber(name) {
        v := this.Get(name, 0)

        if IsNumber(v)
            return Number(v)

        s := StrReplace(String(v), ",", ".")

        if RegExMatch(s, "^-?\d+(\.\d+)?$")
            return Number(s)

        return 0
    }
}

class ConditionalMacroMath {
    static Eval(expr, vars) {
        p := ConditionalMacroMathParser(expr, vars)
        return p.Parse()
    }
}

class ConditionalMacroMathParser {
    __New(text, vars) {
        this.text := text
        this.pos := 1
        this.vars := vars
    }

    Parse() {
        val := this.Expr()

        this.Skip()

        if (this.pos <= StrLen(this.text))
            throw Error("Лишнее в математическом выражении")

        return val
    }

    Skip() {
        while (this.pos <= StrLen(this.text)) {
            ch := SubStr(this.text, this.pos, 1)

            if (ch == " " || ch == "`t")
                this.pos++
            else
                break
        }
    }

    PeekOp(ops) {
        this.Skip()
        ch := SubStr(this.text, this.pos, 1)

        if InStr(ops, ch)
            return ch

        return ""
    }

    Expr() {
        val := this.Term()

        Loop {
            op := this.PeekOp("+-")

            if (op == "")
                break

            this.pos++
            rhs := this.Term()

            if (op == "+")
                val += rhs
            else
                val -= rhs
        }

        return val
    }

    Term() {
        val := this.Unary()

        Loop {
            op := this.PeekOp("*/%")

            if (op == "")
                break

            this.pos++
            rhs := this.Unary()

            if (op == "*")
                val *= rhs
            else if (op == "/") {
                if (rhs == 0)
                    throw Error("Деление на ноль")
                val /= rhs
            } else {
                if (rhs == 0)
                    throw Error("Остаток от деления на ноль")
                val := Mod(val, rhs)
            }
        }

        return val
    }

    Unary() {
        this.Skip()
        ch := SubStr(this.text, this.pos, 1)

        if (ch == "+") {
            this.pos++
            return this.Unary()
        }

        if (ch == "-") {
            this.pos++
            return -this.Unary()
        }

        return this.Primary()
    }

    Primary() {
        this.Skip()
        ch := SubStr(this.text, this.pos, 1)

        if (ch == "(") {
            this.pos++
            val := this.Expr()
            this.Skip()

            if (SubStr(this.text, this.pos, 1) != ")")
                throw Error("Нет закрывающей скобки )")

            this.pos++
            return val
        }

        if RegExMatch(SubStr(this.text, this.pos), "^(\d+(\.\d+)?|\.\d+)", &m) {
            this.pos += StrLen(m[0])
            return Number(m[0])
        }

        if RegExMatch(SubStr(this.text, this.pos), "i)^[A-Za-z_][A-Za-z0-9_]*", &m) {
            name := m[0]
            this.pos += StrLen(name)
            return this.vars.GetNumber(name)
        }

        throw Error("Не удалось разобрать математическое выражение")
    }
}