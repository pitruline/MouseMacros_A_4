; ============================================================================
;  ActionCycler.ahk
; ----------------------------------------------------------------------------
;  Циклические действия: каждое нажатие одной комбинации выполняет
;  следующее действие по кругу.
;
;  Синтаксис в settings.ini:
;    F24 = Win+NumpadAdd || Win+Escape
;    F24 = Win+NumpadAdd |0| Win+Escape |5000| Ctrl+F
;
;  Разделитель |аргумент|:
;    ||       -> нет сброса при смене окна, нет таймаута
;    |0|      -> сброс при смене активного окна
;    |5000|   -> сброс по таймауту 5000 мс
;    |-5000|  -> сброс при смене окна И по таймауту 5000 мс
;
;  Аргумент привязан к ПРЕДЫДУЩЕМУ действию:
;    действие1 |арг1| действие2 |арг2| действие3
;    арг1 определяет сброс ПОСЛЕ действие1, перед переходом к действие2.
; ============================================================================
#Warn All, Off

class ActionCycler {
    static States := Map()

    ; ==================================================================
    ;  Главный вход. Вызывается из TargetResolver.Resolve().
    ;  Если значение содержит цикл — продвигает состояние и возвращает
    ;  текущее действие. Если не цикл — возвращает значение как есть.
    ; ==================================================================
    static Resolve(rawValue, comboKey, exeKey) {
        if (!InStr(rawValue, "|"))
            return rawValue

        parsed := ActionCycler._SplitTopLevel(rawValue)
        if (parsed == "")
            return rawValue

        totalActions := parsed.actions.Length
        if (totalActions <= 1)
            return rawValue

        stateKey := comboKey

        if !ActionCycler.States.Has(stateKey) {
            ActionCycler.States[stateKey] := {
                nextIndex: 1,
                lastTick: 0,
                lastHwnd: 0
            }
        }
        state := ActionCycler.States[stateKey]

        ; --- Проверка сброса по аргументу ПРЕДЫДУЩЕГО действия ---
        currentHwnd := WinExist("A")
        if (state.nextIndex > 1) {
            argIdx := state.nextIndex - 1
            if (argIdx >= 1 && argIdx <= parsed.args.Length) {
                arg := parsed.args[argIdx]
                if ActionCycler._ShouldReset(state, arg, currentHwnd)
                    state.nextIndex := 1
            }
        }

        ; --- Защита от рассинхрона ---
        if (state.nextIndex > totalActions || state.nextIndex < 1)
            state.nextIndex := 1

        ; --- Берём текущее действие ---
        action := parsed.actions[state.nextIndex]

        ; --- Индикация на отдельном индексе 21 ---
        ActionCycler._ShowCycleTip(comboKey, state.nextIndex, totalActions, action)

        ; --- Продвигаем на следующее ---
        state.nextIndex++
        if (state.nextIndex > totalActions)
            state.nextIndex := 1

        ; --- Фиксируем время и окно этого нажатия ---
        state.lastTick := A_TickCount
        state.lastHwnd := currentHwnd

        return action
    }

    ; ==================================================================
    ;  Полный сброс всех состояний.
    ; ==================================================================
    static ResetAll() {
        ActionCycler.States := Map()
    }

    ; ==================================================================
    ;  Разбивает строку на действия и аргументы по разделителям |...|
    ;  на верхнем уровне (вне кавычек и скобок).
    ;  Возвращает {actions: [...], args: [...]} или "" если не цикл.
    ; ==================================================================
    static _SplitTopLevel(raw) {
        if (!InStr(raw, "|"))
            return ""

        actions := []
        args := []
        currentStart := 1
        pos := 1
        len := StrLen(raw)
        depth := 0
        inSQ := false
        inDQ := false
        foundSep := false

        while (pos <= len) {
            ch := SubStr(raw, pos, 1)

            ; --- внутри двойных кавычек ---
            if (inDQ) {
                if (ch == '"')
                    inDQ := false
                pos++
                continue
            }
            ; --- внутри одинарных кавычек ---
            if (inSQ) {
                if (ch == "'")
                    inSQ := false
                pos++
                continue
            }

            if (ch == '"') {
                inDQ := true
                pos++
                continue
            }
            if (ch == "'") {
                inSQ := true
                pos++
                continue
            }
            if (ch == "(" || ch == "[") {
                depth++
                pos++
                continue
            }
            if (ch == ")" || ch == "]") {
                if (depth > 0)
                    depth--
                pos++
                continue
            }

            ; --- пайп на верхнем уровне ---
            if (ch == "|" && depth == 0) {
                ; Ищем закрывающий пайп
                closePos := 0
                scanPos := pos + 1
                while (scanPos <= len) {
                    sch := SubStr(raw, scanPos, 1)
                    if (sch == "|") {
                        closePos := scanPos
                        break
                    }
                    ; Кавычка/скобка внутри аргумента — не разделитель
                    if (sch == '"' || sch == "'" || sch == "(" || sch == "[" || sch == ")" || sch == "]")
                        break
                    scanPos++
                }
                if (closePos == 0) {
                    ; Не нашли закрывающий пайп — обычный символ
                    pos++
                    continue
                }

                ; Действие до разделителя
                actionText := Trim(SubStr(raw, currentStart, pos - currentStart))
                actions.Push(actionText)

                ; Аргумент между пайпами
                argText := Trim(SubStr(raw, pos + 1, closePos - pos - 1))
                args.Push(ActionCycler._ParseArg(argText))

                foundSep := true
                pos := closePos + 1
                currentStart := pos
                continue
            }

            pos++
        }

        if (!foundSep)
            return ""

        ; Последнее действие
        lastAction := Trim(SubStr(raw, currentStart))
        actions.Push(lastAction)

        return {actions: actions, args: args}
    }

    ; ==================================================================
    ;  Парсинг аргумента разделителя.
    ;  "" -> нет сброса.  0 -> сброс по окну.
    ;  >0 -> таймаут мс.  <0 -> окно И таймаут.
    ; ==================================================================
    static _ParseArg(argStr) {
        argStr := Trim(argStr)
        if (argStr == "")
            return {resetOnWindow: false, timeoutMs: 0}
        if !IsInteger(argStr) {
            if IsSet(Logger)
                Logger.Error("ActionCycler", "Некорректный аргумент цикла: '" argStr "'")
            return {resetOnWindow: false, timeoutMs: 0}
        }
        val := Integer(argStr)
        if (val == 0)
            return {resetOnWindow: true, timeoutMs: 0}
        if (val > 0)
            return {resetOnWindow: false, timeoutMs: val}
        return {resetOnWindow: true, timeoutMs: Abs(val)}
    }

    ; ==================================================================
    ;  Нужно ли сбросить цикл на первое действие?
    ; ==================================================================
    static _ShouldReset(state, arg, currentHwnd) {
        if (!arg.resetOnWindow && arg.timeoutMs == 0)
            return false
        if (arg.resetOnWindow && state.lastHwnd != currentHwnd)
            return true
        if (arg.timeoutMs > 0 && A_TickCount - state.lastTick > arg.timeoutMs)
            return true
        return false
    }

    ; ==================================================================
    ;  Подсказка: номер действия в цикле.
    ;  Индекс 21 — не конфликтует с основной подсказкой и ошибками.
    ; ==================================================================
    static _ShowCycleTip(comboKey, index, total, action) {
        if !Config.Settings["ShowDebugTooltip"]
            return
        msg := comboKey " [" index "/" total "] -> " action
        Toast.Show(msg, 21, Timing.DEBUG_TIP_MS)
    }
}