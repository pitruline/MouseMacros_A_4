#Warn All, Off
; ============================================================================
;  Actions.ahk
; ============================================================================
class KeySender {
    static RepeatSuppressTimers := Map()
    static ModifierUsedInCombo := Map("Alt", false, "LWin", false, "RWin", false)
    static MouseButtons := Map(
        "lbutton", "left",
        "rbutton", "right",
        "mbutton", "middle",
        "xbutton1", "X1",
        "xbutton2", "X2"
    )

    static IsMouseButtonKey(key) {
        return KeySender.MouseButtons.Has(StrLower(key))
    }

    static MouseClickName(key) {
        return KeySender.MouseButtons[StrLower(key)]
    }

    static SendKeyEvent(key, state) {
        if KeySender.IsMouseButtonKey(key) {
            clickName := KeySender.MouseClickName(key)
            try {
                Click(clickName, 1, state)
            } catch {
                try Click(clickName " " state)
            }
            return
        }
        keyName := KeyCombo.SpecialKeyName(key)
        if (StrLen(keyName) == 1)
            keyName := StrLower(keyName)
        try {
            Send("{Blind}{" keyName " " state "}")
        } catch as e {
            Logger.Error("SendKeyEvent", "Ошибка отправки '" key "': " e.Message)
            Toast.Show("Ошибка отправки '" key "':`n" e.Message, 0, Timing.ERROR_TIP_MS, , , "error")
        }
    }

    static SendKeyUpGuarded(key) {
        if (key == "")
            return
        KeySender.SendKeyEvent(key, "up")
        guardMs := ContextResolver.GetEffectiveKeyUpGuard()
        if (guardMs > 0 && !KeySender.IsMouseButtonKey(key)) {
            Sleep(guardMs)
            checkKey := KeyCombo.SpecialKeyName(key)
            if (StrLower(checkKey) == "win")
                checkKey := "LWin"
            stillDown := false
            try stillDown := GetKeyState(checkKey)
            if stillDown
                KeySender.SendKeyEvent(key, "up")
        }
    }

    static PhysicalModHeld(modName) {
        keys := []
        if (modName == "Ctrl")
            keys := ["Ctrl"]
        else if (modName == "Alt")
            keys := ["Alt"]
        else if (modName == "Shift")
            keys := ["Shift"]
        else if (modName == "LWin" || modName == "RWin" || modName == "Win")
            keys := ["LWin", "RWin"]
        else
            keys := [modName]
        for k in keys {
            try {
                if GetKeyState(k, "P")
                    return true
            }
        }
        return false
    }

    static ReleaseExtraMods(comboMods) {
        extra := []
        checks := [["Ctrl", "Ctrl"], ["Alt", "Alt"], ["Shift", "Shift"], ["LWin", "LWin"], ["RWin", "LWin"]]
        for pair in checks {
            physKey := pair[1]
            comboName := pair[2]
            if !KeySender._HasVal(comboMods, comboName) && GetKeyState(physKey) {
                Send("{Blind}{" physKey " up}")
                extra.Push(physKey)
            }
        }
        return extra
    }

    static RestoreExtraModsIfStillHeld(extra) {
        for m in extra {
            if GetKeyState(m)
                Send("{Blind}{" m " down}")
        }
    }

    static SuppressRepeat(keys) {
        for key in keys {
            if !KeySender.RepeatSuppressTimers.Has(key) {
                timer := KeySender._RepeatSuppressFactory(key)
                KeySender.RepeatSuppressTimers[key] := timer
                SetTimer(timer, Timing.REPEAT_SUPPRESS_POLL_MS)
            }
        }
    }

    static StopSuppressRepeat(keys) {
        for key in keys {
            if KeySender.RepeatSuppressTimers.Has(key) {
                SetTimer(KeySender.RepeatSuppressTimers[key], 0)
                KeySender.RepeatSuppressTimers.Delete(key)
            }
        }
    }

    static _RepeatSuppressFactory(key) {
        SuppressOne() {
            physKey := (key == "Win") ? "LWin" : key
            if GetKeyState(physKey, "P") {
                Send("{Blind}{" key " up}")
            } else if KeySender.RepeatSuppressTimers.Has(key) {
                SetTimer(KeySender.RepeatSuppressTimers[key], 0)
                KeySender.RepeatSuppressTimers.Delete(key)
            }
        }
        return SuppressOne
    }

    static PassthroughDown(entry) {
        combo := KeyCombo.Parse(entry)
        if (combo.key != "") {
            KeySender.SendKeyEvent(combo.key, "down")
        } else {
            for m in combo.mods
                Send("{Blind}{" m " down}")
        }
    }

    static PassthroughUp(entry) {
        combo := KeyCombo.Parse(entry)
        if (combo.key != "") {
            KeySender.SendKeyUpGuarded(combo.key)
        } else {
            Loop combo.mods.Length {
                m := combo.mods[combo.mods.Length - A_Index + 1]
                Send("{Blind}{" m " up}")
            }
            guardMs := ContextResolver.GetEffectiveKeyUpGuard()
            if (guardMs > 0) {
                Sleep(guardMs)
                Loop combo.mods.Length {
                    m := combo.mods[combo.mods.Length - A_Index + 1]
                    Send("{Blind}{" m " up}")
                }
            }
        }
    }

    static TargetDown(target, st := "") {
        if (target == "")
            return
        combo := KeyCombo.Parse(target)
        if (combo.mods.Length > 0) {
            ; Маска нужна, только если модификатор уйдёт БЕЗ клавиши между down и up
            ; (комбинация из одних модификаторов). В аккорде с обычной клавишей
            ; (Alt+Up, Ctrl+C) тап невозможен, а лишняя клавиша-маска внутри аккорда
            ; сбивает Проводник (Del не работал до нажатия Win) и ломает Ctrl+C/V.
            if (combo.key == "") {
                needBreak := []
                for m in combo.mods {
                    if !KeySender.PhysicalModHeld(m)
                        needBreak.Push(m)
                }
                if (needBreak.Length > 0)
                    KeySender.BreakModifierTap(needBreak)
            }
        }
        extra := KeySender.ReleaseExtraMods(combo.mods)
        preserved := []
        sent := []
        for m in combo.mods {
            if KeySender.PhysicalModHeld(m) {
                preserved.Push(m)
                continue
            }
            Send("{Blind}{" m " down}")
            sent.Push(m)
        }
        if (combo.key != "")
            KeySender.SendKeyEvent(combo.key, "down")
        if IsObject(st) {
            st.extraMods := extra
            st.preservedMods := preserved
            st.sentMods := sent
        }
    }

    static TargetUp(target, st := "") {
        if (target == "")
            return
        combo := KeyCombo.Parse(target)
        preserved := []
        sent := []
        if IsObject(st) {
            try {
                p := st.preservedMods
                if IsObject(p)
                    preserved := p
            }
            try {
                s := st.sentMods
                if IsObject(s)
                    sent := s
            }
        }
        if (combo.key != "")
            KeySender.SendKeyUpGuarded(combo.key)
        Loop combo.mods.Length {
            m := combo.mods[combo.mods.Length - A_Index + 1]
            if KeySender._HasVal(preserved, m)
                continue
            if (sent.Length > 0) {
                if !KeySender._HasVal(sent, m)
                    continue
                if KeySender.PhysicalModHeld(m)
                    continue
                KeySender.SendKeyUpGuarded(m)
            } else {
                if KeySender.PhysicalModHeld(m)
                    continue
                KeySender.SendKeyUpGuarded(m)
            }
        }
        if IsObject(st) {
            try {
                if (st.extraMods.Length > 0) {
                    KeySender.StopSuppressRepeat(st.extraMods)
                    KeySender.RestoreExtraModsIfStillHeld(st.extraMods)
                    st.extraMods := []
                }
            }
            try st.preservedMods := []
            try st.sentMods := []
        }
    }

    static ClickTarget(target, st := "") {
        if (StrLower(target) == "enter") {
            SendInput("{Enter}")
        } else {
            KeySender.TargetDown(target, st)
            Sleep(Timing.HoldFor(target))
            KeySender.TargetUp(target, st)
        }
    }

    static ClickTargetAsync(target) {
        if (StrLower(target) == "enter") {
            SendInput("{Enter}")
            return
        }
        callSt := {}
        KeySender.TargetDown(target, callSt)
        SetTimer(() => KeySender.TargetUp(target, callSt), -Timing.HoldFor(target))
    }

    static ReleaseAllModifiers() {
        Send("{Blind}{Ctrl up}{Alt up}{Shift up}{LWin up}{RWin up}")
    }

    static SendText(text, count := 1, delay := 0, st := "") {
        if (text == "" || count <= 0)
            return
        useCtrlV := false
        try {
            useCtrlV := ContextResolver.GetCurrentOptions().TextCtrlV
        }
        if useCtrlV {
            KeySender.PasteTextViaClipboard(text, count, delay, st)
        } else {
            Loop count {
                if KeySender._ShouldStop(st)
                    break
                Send("{Text}" text)
                if (A_Index < count)
                    KeySender._SleepWithStop(delay > 0 ? delay : Timing.TEXT_STEP_DELAY_MS, st)
            }
        }
    }

    static PasteTextViaClipboard(text, count := 1, delay := 0, st := "") {
        oldClip := ClipboardAll()
        try {
            A_Clipboard := text
            if !ClipWait(Timing.CLIPBOARD_WAIT_SECONDS) {
                Loop count {
                    if KeySender._ShouldStop(st)
                        break
                    Send("{Text}" text)
                    if (A_Index < count)
                        KeySender._SleepWithStop(delay > 0 ? delay : Timing.TEXT_STEP_DELAY_MS, st)
                }
                return
            }
            Loop count {
                if KeySender._ShouldStop(st)
                    break
                Send("^v")
                if (A_Index < count)
                    KeySender._SleepWithStop(Timing.CLIPBOARD_STEP_DELAY_MS, st)
            }
            KeySender._SleepWithStop(Timing.CLIPBOARD_SETTLE_MS, st)
        } finally {
            A_Clipboard := oldClip
        }
    }

    static _ShouldStop(st) {
        if !IsObject(st)
            return false
        try {
            return st.forceStop
        }
        return false
    }

    static _SleepWithStop(ms, st := "") {
        if (ms <= 0)
            return
        elapsed := 0
        while (elapsed < ms) {
            if KeySender._ShouldStop(st)
                break
            chunk := Min(Timing.SLEEP_CHUNK_FINE_MS, ms - elapsed)
            Sleep(chunk)
            elapsed += chunk
        }
    }

    ; "Маска меню" ядра: нажатие неназначенной клавиши после Alt/Win, чтобы отпускание
    ; модификатора не открывало меню окна / "Пуск". Настройка в settings.ini:
    ;   [Settings]  SendMenuMask=1       ; 1 = клавиша vk07 (по умолчанию)
    ;               SendMenuMask=0       ; 0 = ядро маску не шлёт
    ;               SendMenuMask=vkE8    ; любой код клавиши вместо vk07 (vkE8 - "неназначенная";
    ;                                    ; на практике в части программ ломал Ctrl+C/V - лучше vk07)
    ; Маска шлётся ТОЛЬКО для Alt/Win и только если модификатор уйдёт без клавиши между
    ; down и up (одиночный Alt/Win) либо когда физический Alt/Win перехватывается скриптом.
    ; В аккорде с обычной клавишей (Alt+Up, Ctrl+C) и для Ctrl/Shift маска НЕ шлётся.
    ; Это маска ЯДРА. У хоткеев, в определение которых входит Win (например Win+Insert),
    ; AutoHotkey ещё сам добавляет свою маску (#MenuMaskKey) - её эта настройка не трогает.
    static SendMask := true
    static MaskKey := "vk07"

    static LoadMaskSetting() {
        v := "1"
        try v := Trim(IniFile.GetValue("Settings", "SendMenuMask", "1"))
        semi := InStr(v, ";")
        if (semi > 0)
            v := Trim(SubStr(v, 1, semi - 1))
        KeySender.SendMask := (v != "0")
        KeySender.MaskKey := "vk07"
        if RegExMatch(v, "i)^vk[0-9A-F]{2}$")
            KeySender.MaskKey := v
    }

    static _SendMask() {
        if KeySender.SendMask
            Send("{Blind}{" KeySender.MaskKey "}")
    }

    static BreakModifierTap(mods := "") {
        ; Ctrl/Shift меню не открывают - маска для них не нужна (и вредна).
        if IsObject(mods) {
            need := false
            for m in mods {
                if (m == "Alt" || m == "LWin" || m == "RWin" || m == "Win")
                    need := true
            }
            if !need
                return
        }
        KeySender._SendMask()
        SetTimer(() => KeySender._SendMask(), -Timing.MOD_TAP_BREAK_MS)
        if IsObject(mods)
            KeySender.MarkModifierUsedInCombo(mods)
    }

    static MarkModifierUsedInCombo(mods) {
        for m in mods {
            if (m == "Alt")
                KeySender.ModifierUsedInCombo["Alt"] := true
            else if (m == "LWin" || m == "Win") {
                KeySender.ModifierUsedInCombo["LWin"] := true
                KeySender.ModifierUsedInCombo["RWin"] := true
            }
        }
    }

    static SetupUpGuards() {
        KeySender.LoadMaskSetting()
        try Hotkey("~*Alt Up", (*) => KeySender.OnModifierUpGuard("Alt"))
        try Hotkey("~*LWin Up", (*) => KeySender.OnModifierUpGuard("LWin"))
        try Hotkey("~*RWin Up", (*) => KeySender.OnModifierUpGuard("RWin"))
        try Hotkey("~*Ctrl Up", (*) => KeySender.ModWatchdogArm("Ctrl"))
        try Hotkey("~*Shift Up", (*) => KeySender.ModWatchdogArm("Shift"))
    }

    ; Сторож залипших модификаторов. Состояние гонки: на физическое отпускание
    ; модификатора AHK (при Send/маскировании меню) может ПОСЛЕ него послать
    ; синтетический "down" этого же модификатора - система считает его зажатым,
    ; хотя физически он отпущен (лечится только повторным нажатием).
    ; Через короткое время после физического отпускания сверяем логическое и
    ; физическое состояние; если логически зажат, а физически нет - отпускаем.
    static ModWatchdogArm(modName) {
        SetTimer(() => KeySender.ModWatchdogCheck(modName), -90)
    }

    static ModWatchdogCheck(modName) {
        names := (modName == "LWin" || modName == "RWin") ? ["LWin", "RWin"] : [modName]
        for k in names {
            logical := false
            phys := true
            try logical := GetKeyState(k)
            try phys := GetKeyState(k, "P")
            if (logical && !phys) {
                Send("{Blind}{" k " up}")
                OverlayBridge.Note("СТОРОЖ: " k " был зажат логически при отпущенной физической клавише - отпущен принудительно")
            }
        }
    }

    static OnModifierUpGuard(modName) {
        KeySender.ModWatchdogArm(modName)
        if !KeySender.ModifierUsedInCombo.Has(modName)
            return
        if !KeySender.ModifierUsedInCombo[modName]
            return
        KeySender.ModifierUsedInCombo[modName] := false
        KeySender._SendMask()
    }

    static _HasVal(arr, val) {
        for v in arr {
            if (v == val)
                return true
        }
        return false
    }
}

class Launcher {
    ; Единый запуск программ и файлов (раньше код был продублирован в
    ; AppLauncher.RunWithMode и FileRunner._RunTarget).
    ;   mode "" - как есть (с правами скрипта); "admin" - с UAC; "user" - без прав
    ;   администратора. Возвращает {ok, reason}.
    ; Запуск "от user" из скрипта-администратора идёт через оболочку рабочего стола
    ; (Shell.Application): Проводник-процесс запускает программу с обычными правами,
    ; аргументы и рабочая папка передаются штатно. Если так не вышло - окно выбора:
    ; продолжить от администратора или остановить.
    static DialogActive := false

    static _Cmd(prefix, program, args) {
        cmd := prefix '"' program '"'
        if (args != "")
            cmd .= ' "' args '"'
        return cmd
    }

    static Run(program, args := "", mode := "", workingDir := "") {
        program := PathUtil.ResolveProgram(program)
        if (program == "")
            return {ok: false, reason: "empty_path"}
        if (workingDir != "")
            workingDir := PathUtil.Resolve(workingDir)
        normalTarget := Launcher._Cmd("", program, args)

        if (mode == "admin" && !A_IsAdmin) {
            try {
                Run(Launcher._Cmd("*RunAs ", program, args), workingDir)
                return {ok: true, reason: ""}
            } catch as e {
                Logger.Error("Launcher", "Не удалось запустить от администратора '" program "': " e.Message)
                Toast.Show("Не удалось запустить от администратора: " e.Message, 0, Timing.ERROR_TIP_MS, , , "error")
                return {ok: false, reason: "admin_launch_failed"}
            }
        }

        if (mode == "user" && A_IsAdmin) {
            r := Launcher._RunAsDesktopUser(program, args, workingDir)
            if r.ok
                return r
            return Launcher._UserLaunchFailed(normalTarget, program, workingDir, r.reason)
        }

        try {
            Run(normalTarget, workingDir)
            return {ok: true, reason: ""}
        } catch as e {
            if (workingDir != "") {
                try {
                    Run(normalTarget)
                    return {ok: true, reason: ""}
                }
            }
            Logger.Error("Launcher", "Не удалось запустить '" program "': " e.Message)
            return {ok: false, reason: e.Message}
        }
    }

    ; Shell.Application рабочего стола: ShellExecute выполняет процесс Проводника
    ; (обычные права), а не наш (повышенный).
    static _DesktopShell() {
        windows := ComObject("Shell.Application").Windows
        desktop := windows.Item(ComValue(19, 8))                ; VT_UI4, SWC_DESKTOP
        tlb := ComObjQuery(desktop
            , "{4C96BE40-915C-11CF-99D3-00AA004AE837}"          ; SID_STopLevelBrowser
            , "{000214E2-0000-0000-C000-000000000046}")         ; IID_IShellBrowser
        ComCall(15, tlb, "Ptr*", &psv := 0)                     ; QueryActiveShellView
        sv := ComValue(13, psv)
        iid := Buffer(16)
        NumPut("Int64", 0x20400, "Int64", 0x46000000000000C0, iid)  ; IID_IDispatch
        ComCall(15, sv, "UInt", 0, "Ptr", iid, "Ptr*", &pdisp := 0) ; GetItemObject(SVGIO_BACKGROUND)
        return ComValue(9, pdisp).Application
    }

    static _RunAsDesktopUser(program, args, workingDir) {
        try {
            shell := Launcher._DesktopShell()
            shell.ShellExecute(program, (args != "") ? '"' args '"' : "", workingDir)
            return {ok: true, reason: ""}
        } catch as e {
            return {ok: false, reason: Trim(e.Message)}
        }
    }

    static _UserLaunchFailed(normalTarget, program, workingDir, reason) {
        Logger.Error("Launcher", "Запуск без прав администратора не удался '" program "': " reason)
        if (Launcher.AskElevatedFallback(program, reason) != "admin")
            return {ok: false, reason: "user_cancelled"}
        try {
            Run(normalTarget, workingDir)
            return {ok: true, reason: "fallback_admin"}
        } catch as e {
            Logger.Error("Launcher", "Не удалось запустить '" program "': " e.Message)
            return {ok: false, reason: e.Message}
        }
    }

    ; Окно выбора. Возвращает "admin" или "cancel". Безопасный вариант - по умолчанию.
    static AskElevatedFallback(program, reason := "") {
        if Launcher.DialogActive
            return "cancel"
        Launcher.DialogActive := true
        res := "cancel"
        try {
            why := Trim(StrReplace(StrReplace(reason, "`r", " "), "`n", " "))
            if (StrLen(why) > 220)
                why := SubStr(why, 1, 219) "…"
            if (why == "")
                why := "неизвестная ошибка"
            r := UiDialog.Show({
                title: "Не удалось запустить без прав администратора",
                kind: "warn",
                width: 560,
                text: "MouseMacros работает от имени администратора, а запустить программу с обычными правами не получилось. "
                    . "Если продолжить от администратора, программа получит полный доступ к системе.",
                fields: [
                    {label: "Программа", value: program, mono: true},
                    {label: "Причина", value: why}
                ],
                buttons: [
                    {id: "cancel", text: "Остановить", primary: true},
                    {id: "admin", text: "Продолжить от админа"}
                ],
                cancel: "cancel"
            })
            if (r.button == "admin")
                res := "admin"
        }
        Launcher.DialogActive := false
        return res
    }
}

class AppLauncher {
    static TryActivate(target, explicitMode := "") {
        if (target == "")
            return false
        parsed := PathSpec.Parse(target)
        target := parsed.path
        if (explicitMode == "" && parsed.mode != "")
            explicitMode := parsed.mode
        toggleMode := false
        if (SubStr(target, 1, 1) == "[" && SubStr(target, -1) == "]") {
            toggleMode := true
            target := Trim(SubStr(target, 2, StrLen(target) - 2))
        }
        if !RegExMatch(target, "i)\.exe$")
            return false
        if PathUtil.IsPathLike(target)
            target := PathUtil.ResolveProgram(target)
        winSpec := "ahk_exe " target
        if toggleMode {
            try {
                if WinExist(winSpec) {
                    if (WinGetMinMax(winSpec) == -1) {
                        WinRestore(winSpec)
                        WinActivate(winSpec)
                    } else {
                        WinMinimize(winSpec)
                    }
                    return true
                }
            } catch {
                return true
            }
            AppLauncher.Launch(target, explicitMode)
            return true
        }
        try {
            if WinActive(winSpec)
                WinMinimize
            else if WinExist(winSpec) {
                if (WinGetMinMax(winSpec) == -1) {
                    WinRestore(winSpec)
                    WinActivate(winSpec)
                }
            } else
                AppLauncher.Launch(target, explicitMode)
        }
        return true
    }

    static Launch(exe, explicitMode := "") {
        lowerExe := StrLower(exe)
        entry := Config.ProgramPaths.Has(lowerExe) ? Config.ProgramPaths[lowerExe] : ""
        path := (entry != "") ? entry.path : ""
        mode := (entry != "") ? entry.mode : ""
        if (explicitMode != "")
            mode := explicitMode
        if (path == "" && PathUtil.IsPathLike(exe)) {
            ; не описан в [ProgramPaths], но указан путь (в том числе относительный)
            full := PathUtil.ResolveProgram(exe)
            if (FileExist(full) != "")
                path := full
        }
        if (path == "")
            return
        AppLauncher.RunWithMode(path, "", mode)
    }

    static RunWithMode(program, args := "", mode := "", workingDir := "") {
        if (program == "")
            return {ok: false, reason: "empty_path"}
        return Launcher.Run(program, args, mode, workingDir)
    }
}

class FileRunner {
    ; trustPolicy:
    ;   "interactive"     — локальный запуск: диалог для недоверенных
    ;   "allow_untrusted" — UDP с правом filerun_untrusted: без диалога
    ;   "trusted_only"    — только доверенные, без диалога
    static TryRun(path, runMode := "", trustPolicy := "interactive") {
        path := Trim(path)
        if (path == "") {
            UI.DebugTip("FileRun: пустой путь")
            return {ok: false, reason: "empty_path"}
        }
        ; относительные пути ('filerun.exe', 'scripts\filerun.exe') считаются от папки скрипта
        path := PathUtil.Resolve(path)
        if !PathUtil.IsAbsolute(path) {
            UI.DebugTip("FileRun: не удалось определить полный путь")
            return {ok: false, reason: "not_absolute"}
        }
        attr := FileExist(path)
        if (!attr || InStr(attr, "D")) {
            UI.DebugTip("FileRun: файл не найден")
            return {ok: false, reason: "file_not_found"}
        }
        ext := ""
        dotPos := InStr(path, ".", , -1)
        slashPos := Max(InStr(path, "\", , -1), InStr(path, "/", , -1))
        if (dotPos > slashPos)
            ext := StrLower(SubStr(path, dotPos + 1))
        if (ext == "") {
            UI.DebugTip("FileRun: нет расширения")
            return {ok: false, reason: "no_extension"}
        }
        if !Config.FileRunSet.Has(ext) {
            UI.DebugTip("FileRun: расширение '" ext "' не разрешено")
            return {ok: false, reason: "extension_not_allowed"}
        }
        trust := FileRunner._CheckTrust(path, trustPolicy)
        if (!trust.ok) {
            if (trust.reason == "untrusted")
                UI.DebugTip("FileRun: файл недоверенный — запуск отклонён")
            else
                UI.DebugTip("FileRun: запуск отменён")
            return trust
        }
        dir := ""
        try {
            fileName := "", outDir := "", outExt := "", outName := "", outDrive := ""
            SplitPath(path, &fileName, &outDir, &outExt, &outName, &outDrive)
            dir := outDir
        }
        if (ext == "ahk") {
            ahkExe := ""
            try ahkExe := A_AhkPath
            if (ahkExe != "" && InStr(StrLower(ahkExe), "autohotkey")) {
                try {
                    FileRunner._RunTarget(ahkExe, path, runMode, dir)
                    return {ok: true, reason: trust.reason}
                } catch {
                }
            }
        }
        try {
            FileRunner._RunTarget(path, "", runMode, dir)
            return {ok: true, reason: trust.reason}
        } catch as e {
            if (e.Message == "user_cancelled")
                return {ok: false, reason: "user_cancelled"}
            Logger.Error("FileRunner", "Не удалось запустить файл '" path "': " e.Message)
            UI.DebugTip("FileRun: не удалось запустить файл")
            return {ok: false, reason: "run_failed"}
        }
    }

    static _CheckTrust(path, trustPolicy) {
        hash := FileHasher.Sha256(path)
        if (hash == "") {
            if (trustPolicy == "allow_untrusted")
                return {ok: true, reason: "unhashed_allowed"}
            if (trustPolicy == "trusted_only")
                return {ok: false, reason: "unhashed_rejected"}
            res := FileRunConfirm.Ask(path)
            return {ok: res.run, reason: res.run ? "confirmed" : "user_cancelled"}
        }
        if TrustStore.IsTrusted(path, hash)
            return {ok: true, reason: "trusted"}
        if (trustPolicy == "allow_untrusted")
            return {ok: true, reason: "untrusted_allowed"}
        if (trustPolicy == "trusted_only")
            return {ok: false, reason: "untrusted"}
        res := FileRunConfirm.Ask(path)
        if (!res.run)
            return {ok: false, reason: "user_cancelled"}
        if (res.trust)
            TrustStore.AddTrust(path, hash)
        return {ok: true, reason: "confirmed"}
    }

    static _RunTarget(program, args := "", mode := "", workingDir := "") {
        res := Launcher.Run(program, args, mode, workingDir)
        if !res.ok
            throw Error(res.reason)
    }
}

class FileHasher {
    static Sha256(path) {
        hFile := DllCall("CreateFile", "Str", path, "UInt", 0x80000000, "UInt", 1, "Ptr", 0, "UInt", 3, "UInt", 0x80, "Ptr", 0, "Ptr")
        if (hFile == -1)
            return ""
        hProv := 0
        if (DllCall("advapi32\CryptAcquireContextW", "Ptr*", &hProv, "Ptr", 0, "Ptr", 0, "UInt", 24, "UInt", 0xF0000000) == 0) {
            DllCall("CloseHandle", "Ptr", hFile)
            return ""
        }
        hHash := 0
        if (DllCall("advapi32\CryptCreateHash", "Ptr", hProv, "UInt", 0x800e, "UInt", 0, "UInt", 0, "Ptr*", &hHash) == 0) {
            DllCall("advapi32\CryptReleaseContext", "Ptr", hProv, "UInt", 0)
            DllCall("CloseHandle", "Ptr", hFile)
            return ""
        }
        bufSize := 65536
        buf := Buffer(bufSize)
        Loop {
            bytesRead := 0
            ok := DllCall("ReadFile", "Ptr", hFile, "Ptr", buf, "UInt", bufSize, "UInt*", &bytesRead, "Ptr", 0)
            if (!ok || bytesRead == 0)
                break
            DllCall("advapi32\CryptHashData", "Ptr", hHash, "Ptr", buf, "UInt", bytesRead, "UInt", 0)
        }
        sizeLen := 4
        DllCall("advapi32\CryptGetHashParam", "Ptr", hHash, "UInt", 2, "Ptr", 0, "UInt*", &sizeLen, "UInt", 0)
        hashBuf := Buffer(sizeLen)
        DllCall("advapi32\CryptGetHashParam", "Ptr", hHash, "UInt", 2, "Ptr", hashBuf, "UInt*", &sizeLen, "UInt", 0)
        hex := ""
        Loop sizeLen
            hex .= Format("{:02x}", NumGet(hashBuf, A_Index - 1, "UChar"))
        DllCall("advapi32\CryptDestroyHash", "Ptr", hHash)
        DllCall("advapi32\CryptReleaseContext", "Ptr", hProv, "UInt", 0)
        DllCall("CloseHandle", "Ptr", hFile)
        return hex
    }
}

class TrustStore {
    static Trusted := Map()
    static FilePath := A_ScriptDir "\trust.bin"
    static Loaded := false

    static EnsureLoaded() {
        if TrustStore.Loaded
            return
        TrustStore.Loaded := true
        TrustStore.Trusted := Map()
        if !FileExist(TrustStore.FilePath)
            return
        try {
            data := TrustStore._ReadFile(TrustStore.FilePath)
            if (data.Size == 0)
                return
            plain := TrustStore._Unprotect(data)
            if (plain.Size == 0)
                return
            text := StrGet(plain, "UTF-8")
            for line in StrSplit(text, "`n", "`r") {
                line := Trim(line)
                if (line == "")
                    continue
                eq := InStr(line, "=")
                if !eq
                    continue
                fPath := SubStr(line, 1, eq - 1)
                fHash := SubStr(line, eq + 1)
                if (fPath != "" && fHash != "")
                    TrustStore.Trusted[fPath] := fHash
            }
        } catch as e {
            Logger.Error("TrustStore", "Ошибка загрузки: " e.Message)
        }
    }

    static Save() {
        try {
            text := ""
            for fPath, fHash in TrustStore.Trusted
                text .= fPath "=" fHash "`n"
            if (text == "") {
                if FileExist(TrustStore.FilePath)
                    FileDelete(TrustStore.FilePath)
                return
            }
            data := Buffer(StrPut(text, "UTF-8"))
            StrPut(text, data, "UTF-8")
            enc := TrustStore._Protect(data)
            if (enc.Size > 0)
                TrustStore._WriteFile(TrustStore.FilePath, enc)
        } catch as e {
            Logger.Error("TrustStore", "Ошибка сохранения: " e.Message)
        }
    }

    ; Ключ записи: файл внутри папки скрипта -> "@\относительный\путь" (строчными),
    ; буква диска/флешки не важна; остальные файлы - полный путь, как раньше.
    static Key(path) {
        path := PathUtil.Clean(path)
        rel := PathUtil.RelativeToScript(path)
        return (rel != "") ? "@\" StrLower(rel) : path
    }

    static IsTrusted(path, hash) {
        TrustStore.EnsureLoaded()
        k := TrustStore.Key(path)
        if (TrustStore.Trusted.Has(k) && TrustStore.Trusted[k] == hash)
            return true
        ; старые записи с полным путём
        return TrustStore.Trusted.Has(path) && TrustStore.Trusted[path] == hash
    }

    static AddTrust(path, hash) {
        TrustStore.EnsureLoaded()
        TrustStore.Trusted[TrustStore.Key(path)] := hash
        TrustStore.Save()
    }

    static ClearAll() {
        TrustStore.Trusted := Map()
        TrustStore.Loaded := true
        try {
            if FileExist(TrustStore.FilePath)
                FileDelete(TrustStore.FilePath)
        }
        Toast.Show("Доверие к файлам сброшено", 0, Timing.DEBUG_TIP_MS)
    }

    static FormatSize(bytes) {
        if (bytes < 1024)
            return bytes " Б"
        if (bytes < 1024 * 1024)
            return Round(bytes / 1024, 1) " КБ"
        if (bytes < 1024 * 1024 * 1024)
            return Round(bytes / (1024 * 1024), 1) " МБ"
        return Round(bytes / (1024 * 1024 * 1024), 2) " ГБ"
    }

    static _Protect(data) {
        blobSize := (A_PtrSize == 8) ? 16 : 8
        offPtr := (A_PtrSize == 8) ? 8 : 4
        inBlob := Buffer(blobSize, 0)
        NumPut("UInt", data.Size, inBlob, 0)
        NumPut("Ptr", data.Ptr, inBlob, offPtr)
        outBlob := Buffer(blobSize, 0)
        res := DllCall(
            "crypt32\CryptProtectData",
            "Ptr", inBlob.Ptr,
            "Ptr", 0,
            "Ptr", 0,
            "Ptr", 0,
            "Ptr", 0,
            "UInt", 0x1,
            "Ptr", outBlob.Ptr
        )
        if (!res)
            return Buffer(0)
        outSize := NumGet(outBlob, 0, "UInt")
        outPtr := NumGet(outBlob, offPtr, "Ptr")
        result := Buffer(outSize)
        DllCall("RtlMoveMemory", "Ptr", result.Ptr, "Ptr", outPtr, "Ptr", outSize)
        DllCall("ole32\CoTaskMemFree", "Ptr", outPtr)
        return result
    }

    static _Unprotect(data) {
        blobSize := (A_PtrSize == 8) ? 16 : 8
        offPtr := (A_PtrSize == 8) ? 8 : 4
        inBlob := Buffer(blobSize, 0)
        NumPut("UInt", data.Size, inBlob, 0)
        NumPut("Ptr", data.Ptr, inBlob, offPtr)
        outBlob := Buffer(blobSize, 0)
        res := DllCall(
            "crypt32\CryptUnprotectData",
            "Ptr", inBlob.Ptr,
            "Ptr", 0,
            "Ptr", 0,
            "Ptr", 0,
            "Ptr", 0,
            "UInt", 0x1,
            "Ptr", outBlob.Ptr
        )
        if (!res)
            return Buffer(0)
        outSize := NumGet(outBlob, 0, "UInt")
        outPtr := NumGet(outBlob, offPtr, "Ptr")
        result := Buffer(outSize)
        DllCall("RtlMoveMemory", "Ptr", result.Ptr, "Ptr", outPtr, "Ptr", outSize)
        DllCall("ole32\CoTaskMemFree", "Ptr", outPtr)
        return result
    }

    static _ReadFile(path) {
        size := FileGetSize(path)
        f := FileOpen(path, "r")
        buf := Buffer(size)
        f.RawRead(buf, size)
        f.Close()
        return buf
    }

    static _WriteFile(path, buf) {
        if FileExist(path)
            FileDelete(path)
        f := FileOpen(path, "w")
        f.RawWrite(buf)
        f.Close()
    }
}

class FileRunConfirm {
    static DialogActive := false

    static Ask(path) {
        if FileRunConfirm.DialogActive
            return {run: false, trust: false}
        FileRunConfirm.DialogActive := true
        result := {run: false, trust: false}
        try {
            size := 0
            try size := FileGetSize(path)
            sizeText := TrustStore.FormatSize(size)
            modTime := ""
            try modTime := FileGetTime(path, "M")
            try modTime := FormatTime(modTime, "yyyy-MM-dd HH:mm:ss")
            r := UiDialog.Show({
                title: "Запустить файл?",
                kind: "warn",
                width: 540,
                text: "MouseMacros хочет запустить файл. Проверьте путь, прежде чем разрешить.",
                fields: [
                    {label: "Путь", value: path, mono: true},
                    {label: "Размер", value: sizeText},
                    {label: "Изменён", value: modTime}
                ],
                checkbox: {text: "Не спрашивать для этого файла, пока содержимое не изменится", checked: false},
                buttons: [
                    {id: "run", text: "Запустить", primary: true},
                    {id: "cancel", text: "Отмена"}
                ],
                cancel: "cancel"
            })
            result.run := (r.button == "run")
            result.trust := (r.button == "run" && r.checked) ? 1 : 0
        }
        FileRunConfirm.DialogActive := false
        return result
    }
}

class MacroEngine {
    ; ====================================================================
    ;  ParseLine — теперь возвращает fileRunCount и fileRunMixed
    ; ====================================================================
    static ParseLine(raw) {
        rawOriginal := raw
        semiPos := InStr(raw, ";")
        raw := (semiPos > 1) ? Trim(SubStr(raw, 1, semiPos - 1)) : Trim(raw)
        if (raw == "")
            return {loopCount: 0, steps: [], rawValue: rawOriginal, fileRunCount: 0, fileRunMixed: false}
        loopCount := 1
        if RegExMatch(raw, "i),\s*\[(-?\d+)\]\s*$", &m) {
            loopCount := Integer(m[1])
            if (loopCount < 0)
                loopCount := -1
            raw := Trim(SubStr(raw, 1, StrLen(raw) - StrLen(m[0])))
        } else if RegExMatch(raw, "i)^\[(-?\d+)\]\s*$", &m) {
            loopCount := Integer(m[1])
            if (loopCount < 0)
                loopCount := -1
            raw := ""
        }
        if (raw == "")
            return {loopCount: loopCount, steps: [], rawValue: rawOriginal, fileRunCount: 0, fileRunMixed: false}
        parts := MacroEngine.SplitString(raw)
        steps := []
        for part in parts {
            step := MacroEngine.ParseStep(part)
            if (step.type != "empty")
                steps.Push(step)
        }
        ; ==== НОВОЕ: подсчёт fileRun-шагов ====
        fileRunCount := 0
        for s in steps {
            if (s.type == "fileRun")
                fileRunCount++
        }
        fileRunMixed := false
        if (fileRunCount > 0) {
            ; FileRun обязан быть единственным шагом и без повторов.
            if (fileRunCount > 1 || steps.Length > 1 || loopCount != 1)
                fileRunMixed := true
        }
        return {loopCount: loopCount, steps: steps, rawValue: rawOriginal, fileRunCount: fileRunCount, fileRunMixed: fileRunMixed}
    }

    static SplitString(str) {
        parts := []
        current := ""
        parenDepth := 0
        bracketDepth := 0
        Loop Parse, str {
            char := A_LoopField
            if (char == "(") {
                parenDepth++
                current .= char
            } else if (char == ")") {
                parenDepth--
                current .= char
            } else if (char == "[") {
                bracketDepth++
                current .= char
            } else if (char == "]") {
                bracketDepth--
                current .= char
            } else if (char == "," && parenDepth == 0 && bracketDepth == 0) {
                if (Trim(current) != "")
                    parts.Push(Trim(current))
                current := ""
            } else {
                current .= char
            }
        }
        if (Trim(current) != "")
            parts.Push(Trim(current))
        return parts
    }

    static ParseStep(stepStr) {
        stepStr := Trim(stepStr)
        if (stepStr == "")
            return {type: "empty"}
        if RegExMatch(stepStr, "i)^\((.+)\)\s*down$", &m)
            return {type: "keyDown", key: Trim(m[1])}
        if RegExMatch(stepStr, "i)^\((.+)\)\s*up$", &m)
            return {type: "keyUp", key: Trim(m[1])}
        if RegExMatch(stepStr, "i)^\[(\d+)x(-?\d+)\]$", &m) {
            return {type: "loopMarker", segmentCount: Integer(m[1]), repeatCount: Integer(m[2])}
        }
        if RegExMatch(stepStr, "^__TXT_(\d+)__(.*)$", &m) {
            textValue := MacroTexts.Get(Integer(m[1]))
            suffix := Trim(m[2])
            count := 1
            delay := 0
            if RegExMatch(suffix, "^\[(\d+)\]$", &m2)
                count := Integer(m2[1])
            else if RegExMatch(suffix, "^(\d+)\s*\[(\d+)\]$", &m2) {
                delay := Integer(m2[1])
                count := Integer(m2[2])
            } else if (suffix != "" && IsInteger(suffix))
                delay := Integer(suffix)
            return {type: "typeText", value: textValue, count: count, delay: delay}
        }
        if RegExMatch(stepStr, "i)^\[(.*)\]$", &m) {
            parsed := PathSpec.Parse(m[1])
            return {type: "windowToggle", path: parsed.path, explicitMode: parsed.mode}
        }
        if MouseClickSpec.LooksLikeMouse(stepStr)
            return {type: "mouseClick", value: stepStr}
        if RegExMatch(stepStr, "i)^\((.+?)\s+(\d+)\)\s*(\d+)?\s*(?:\[(\d+)\])?$", &m) {
            return {
                type: "rapidTapHold",
                key: m[1],
                holdTime: Integer(m[2]),
                delay: m[3] ? Integer(m[3]) : 0,
                count: m[4] ? Integer(m[4]) : 1
            }
        }
        if RegExMatch(stepStr, "i)^(.*?)\s+(\d+)\s*\[(\d+)\]$", &m)
            return {type: "rapidTap", value: Trim(m[1]), delay: Integer(m[2]), count: Integer(m[3])}
        if RegExMatch(stepStr, "i)^(.*?)\s*\[(\d+)\]\s*(\d*)$", &m) {
            return {
                type: "rapidTap",
                value: Trim(m[1]),
                count: Integer(m[2]),
                delay: m[3] ? Integer(m[3]) : Timing.RAPID_TAP_DEFAULT_DELAY_MS
            }
        }
        ; ==== НОВОЕ: FileRun как шаг макроса: 'путь' [0|1] ====
        if RegExMatch(stepStr, "^'([^']*)'\s*([01])?\s*$", &m) {
            suffix := ""
            try suffix := m[2]
            frMode := ""
            if (suffix == "1")
                frMode := "admin"
            else if (suffix == "0")
                frMode := "user"
            return {type: "fileRun", path: Trim(m[1]), runMode: frMode}
        }
        ; ==== КОНЕЦ ====
        if IsInteger(stepStr) {
            numValue := Integer(stepStr)
            return (numValue < 10) ? {type: "click", value: stepStr} : {type: "delay", value: numValue}
        }
        if (InStr(stepStr, "user:") == 1) {
            parsed := PathSpec.Parse(stepStr)
            mode := parsed.mode != "" ? parsed.mode : "user"
            return {type: "activateWindow", exe: parsed.path, explicitMode: mode}
        }
        if RegExMatch(stepStr, "i)\.exe$") {
            parsed := PathSpec.Parse(stepStr)
            return {type: "activateWindow", exe: parsed.path, explicitMode: parsed.mode}
        }
        return {type: "click", value: stepStr}
    }

    static Execute(rawStr, st, btn) {
        macroSpec := MacroEngine.ParseLine(rawStr)
        MacroEngine.RunSpec(macroSpec, st)
    }

    static ExecuteAndRelease(rawStr, st, btn) {
        mid := OverlayBridge.MacroStart(btn, rawStr)
        try st.bridgeMacroId := mid
        res := "ok"
        try {
            MacroEngine.Execute(rawStr, st, btn)
            try {
                if st.forceStop
                    res := "stopped"
            }
        } catch as e {
            res := "error: " e.Message
            throw e
        } finally {
            MacroEngine.ReleaseAllMacroHeld(st)
            OverlayBridge.MacroEnd(mid, btn, res)
        }
    }

    static RunSpec(spec, st) {
        steps := spec.steps
        loopCount := spec.loopCount
        holdMarker := ""
        bodySteps := steps
        if (steps.Length > 0) {
            last := steps[steps.Length]
            if (last.type == "loopMarker" && last.repeatCount <= 0) {
                holdMarker := last
                bodySteps := steps.Clone()
                bodySteps.Pop()
            }
        }
        if (holdMarker != "") {
            st.breakOnRelease := (holdMarker.repeatCount < 0)
            MacroEngine._RunStepsWithMarkers(bodySteps, st)
            if !st.forceStop {
                seg := MacroEngine._GetSegmentBeforeIndex(bodySteps, bodySteps.Length + 1, holdMarker.segmentCount)
                Loop {
                    if st.forceStop
                        break
                    if !st.held
                        break
                    MacroEngine._RunStepsWithMarkers(seg, st)
                    Sleep(Timing.HELD_LOOP_IDLE_MS)
                }
            }
            st.breakOnRelease := false
        } else {
            st.breakOnRelease := (loopCount < 0)
            Loop {
                if st.forceStop
                    break
                if (loopCount == 0) {
                    if !st.held
                        break
                } else if (loopCount == -1) {
                    if !st.held
                        break
                } else if (A_Index > loopCount)
                    break
                MacroEngine._RunStepsWithMarkers(steps, st)
                if st.forceStop
                    break
                if (loopCount == 0 || loopCount == -1)
                    Sleep(Timing.HELD_LOOP_IDLE_MS)
            }
            st.breakOnRelease := false
        }
    }

    static _RunStepsWithMarkers(steps, st) {
        i := 1
        while (i <= steps.Length) {
            if MacroEngine._ShouldBreak(st) {
                try {
                    if st.HasProp("pendingAnimDuration")
                        st.DeleteProp("pendingAnimDuration")
                }
                return
            }
            step := steps[i]
            if (step.type == "loopMarker") {
                seg := MacroEngine._GetSegmentBeforeIndex(steps, i, step.segmentCount)
                if (step.repeatCount > 0) {
                    Loop step.repeatCount - 1 {
                        if MacroEngine._ShouldBreak(st) {
                            try {
                                if st.HasProp("pendingAnimDuration")
                                    st.DeleteProp("pendingAnimDuration")
                            }
                            return
                        }
                        MacroEngine._RunStepsWithMarkers(seg, st)
                    }
                } else {
                    MacroEngine._RunStepsWithMarkers(seg, st)
                }
                i++
                continue
            }
            if (step.type == "delay" && i < steps.Length && IsSet(CursorAnimator)) {
                nextStep := steps[i + 1]
                if (nextStep.type == "mouseClick" && CursorAnimator.HasAnimInSpec(nextStep.value)) {
                    st.pendingAnimDuration := step.value
                    i++
                    continue
                }
            }
            MacroEngine.RunStep(step, st)
            i++
        }
    }

    static _GetSegmentBeforeIndex(steps, markerIndex, count) {
        available := []
        Loop markerIndex - 1
            available.Push(steps[A_Index])
        if (count <= 0)
            return available
        if (available.Length <= count)
            return available
        start := available.Length - count + 1
        seg := []
        Loop count
            seg.Push(available[start + A_Index - 1])
        return seg
    }

    static _ShouldBreak(st) {
        if st.forceStop
            return true
        if (st.HasProp("breakOnRelease") && st.breakOnRelease) {
            held := false
            try held := st.held
            if !held
                return true
        }
        return false
    }

    ; ==== НОВОЕ: добавлен случай "fileRun" ====
    static RunStep(step, st) {
        OverlayBridge.StepOf(st, step)
        switch step.type {
            case "click": MacroEngine._RunClick(step, st)
            case "delay": MacroEngine._WaitWithStop(step.value, st)
            case "rapidTapHold": MacroEngine._RunRapidTapHold(step, st)
            case "typeText": MacroEngine._RunTypeText(step, st)
            case "rapidTap": MacroEngine._RunRapidTap(step, st)
            case "windowToggle": AppLauncher.TryActivate("[" step.path "]", step.explicitMode)
            case "activateWindow": AppLauncher.TryActivate(step.exe, step.explicitMode)
            case "mouseClick":
                if !MouseClickAction.ExecuteSpec(step.value, st) {
                    st.forceStop := true
                    Logger.Error("MacroEngine", "Mouse() не выполнен — макрос прерван: " step.value)
                }
            case "keyDown": MacroEngine._RunKeyDown(step, st)
            case "keyUp": MacroEngine._RunKeyUp(step, st)
            case "fileRun": MacroEngine._RunFileRun(step, st)
        }
    }

    ; ==== НОВОЕ: выполнение FileRun-шага с политикой доверия ====
    static _RunFileRun(step, st) {
        policy := "interactive"
        if IsObject(st) {
            try {
                if st.HasProp("fileRunPolicy")
                    policy := st.fileRunPolicy
            }
        }
        res := FileRunner.TryRun(step.path, step.runMode, policy)
        if !res.ok {
            Logger.Error("MacroFileRun", "Отклонён '" step.path "': " res.reason)
        }
    }

    static _EnsureHeldKeys(st) {
        if !IsObject(st)
            return
        if !st.HasProp("macroHeldKeys")
            st.macroHeldKeys := []
    }

    static _RunKeyDown(step, st) {
        if st.forceStop
            return
        MacroEngine._EnsureHeldKeys(st)
        key := step.key
        for k in st.macroHeldKeys {
            if (k == key)
                return
        }
        MacroEngine._SendKeyState(key, "down")
        st.macroHeldKeys.Push(key)
    }

    static _RunKeyUp(step, st) {
        MacroEngine._EnsureHeldKeys(st)
        key := step.key
        MacroEngine._SendKeyState(key, "up")
        newKeys := []
        for k in st.macroHeldKeys {
            if (k != key)
                newKeys.Push(k)
        }
        st.macroHeldKeys := newKeys
    }

    static ReleaseAllMacroHeld(st) {
        if !IsObject(st)
            return
        if !st.HasProp("macroHeldKeys")
            return
        if (st.macroHeldKeys.Length == 0)
            return
        for k in st.macroHeldKeys {
            try MacroEngine._SendKeyState(k, "up")
        }
        st.macroHeldKeys := []
    }

    static _SendKeyState(key, state) {
        combo := KeyCombo.Parse(key)
        if (combo.key != "") {
            if (state == "down") {
                for m in combo.mods
                    Send("{Blind}{" m " down}")
                KeySender.SendKeyEvent(combo.key, "down")
            } else {
                KeySender.SendKeyEvent(combo.key, "up")
                Loop combo.mods.Length {
                    m := combo.mods[combo.mods.Length - A_Index + 1]
                    Send("{Blind}{" m " up}")
                }
            }
        } else {
            if (state == "down") {
                for m in combo.mods
                    Send("{Blind}{" m " down}")
            } else {
                Loop combo.mods.Length {
                    m := combo.mods[combo.mods.Length - A_Index + 1]
                    Send("{Blind}{" m " up}")
                }
            }
        }
    }

    static _RunClick(step, st) {
        if (StrLower(step.value) == "enter") {
            SendInput("{Enter}")
            return
        }
        KeySender.TargetDown(step.value, st)
        Sleep(Timing.HoldFor(step.value))
        if st.forceStop {
            KeySender.TargetUp(step.value, st)
            return
        }
        KeySender.TargetUp(step.value, st)
    }

    static _WaitWithStop(totalMs, st, chunkMs := 50) {
        elapsed := 0
        while (elapsed < totalMs) {
            if st.forceStop
                break
            chunk := Min(chunkMs, totalMs - elapsed)
            Sleep(chunk)
            elapsed += chunk
        }
    }

    static _RunRapidTapHold(step, st) {
        Loop step.count {
            if st.forceStop
                break
            KeySender.TargetDown(step.key, st)
            MacroEngine._WaitWithStop(step.holdTime, st)
            KeySender.TargetUp(step.key, st)
            if (A_Index < step.count && step.delay > 0)
                MacroEngine._WaitWithStop(step.delay, st)
        }
    }

    static _RunTypeText(step, st) {
        KeySender.ReleaseAllModifiers()
        KeySender.SendText(step.value, step.count, step.delay, st)
    }

    static _RunRapidTap(step, st) {
        Loop step.count {
            if st.forceStop
                break
            KeySender.TargetDown(step.value, st)
            Sleep(Timing.RAPID_TAP_GAP_MS)
            KeySender.TargetUp(step.value, st)
            if (A_Index < step.count)
                MacroEngine._WaitWithStop(step.delay, st, Timing.RAPID_TAP_GAP_MS)
        }
    }
}

class ActionDispatcher {
    static Dispatch(spec, st, keyLabel, suffix, useAsyncClick := true) {
        if InputRouter._ExecuteSpecialCommandIfAny(spec.value) {
            OverlayBridge.Route(keyLabel, "special", spec.value, suffix)
            st.mode := Mode.Click
            st.target := ""
            UI.DebugTip(keyLabel suffix " -> " spec.value)
            return "special"
        }
        ; ==== НОВОЕ: используем объект возврата ====
        if (spec.mode == Mode.FileRun) {
            OverlayBridge.Route(keyLabel, "file", spec.value, suffix)
            st.mode := Mode.Click
            st.target := ""
            runMode := spec.HasProp("runMode") ? spec.runMode : ""
            res := FileRunner.TryRun(spec.value, runMode)
            if res.ok
                UI.DebugTip(keyLabel suffix " [file] -> '" spec.value "'")
            return "fileRun"
        }
        if (spec.mode == Mode.MouseClick) {
            OverlayBridge.Route(keyLabel, "mouse", spec.value, suffix)
            st.mode := Mode.Click
            st.target := ""
            MouseClickAction.ExecuteSpec(spec.value, st)
            UI.DebugTip(keyLabel suffix " [mouse] -> '" spec.value "'")
            return "mouseClick"
        }
        if (spec.mode == Mode.ConditionalMacro) {
            OverlayBridge.Route(keyLabel, "cond", spec.value, suffix)
            st.mode := Mode.Macro
            st.target := ""
            st.macroThreadFn := () => ConditionalMacroAction.Execute(spec.value, st)
            SetTimer(st.macroThreadFn, -1)
            UI.DebugTip(keyLabel suffix " [cond] -> '" spec.value "'")
            return "conditionalMacro"
        }
        if (spec.mode == Mode.Macro) {
            st.mode := Mode.Macro
            st.target := ""
            parsed := MacroEngine.ParseLine(spec.value)
            ; ==== НОВОЕ: FileRun нельзя смешивать с другими шагами ====
            if (parsed.fileRunMixed) {
                OverlayBridge.Route(keyLabel, "invalid", spec.value, suffix)
                st.mode := Mode.Click
                Logger.Error("MacroEngine", "FileRun смешан с другими шагами — макрос не выполнен: " spec.value)
                UI.DebugTip(keyLabel suffix " [macro] ОШИБКА: FileRun нельзя совмещать с другими шагами")
                return "macroInvalid"
            }
            OverlayBridge.Route(keyLabel, "macro", spec.value, suffix)
            st.macroLoopCount := parsed.loopCount
            st.macroThreadFn := () => MacroEngine.ExecuteAndRelease(spec.value, st, keyLabel)
            SetTimer(st.macroThreadFn, -1)
            UI.DebugTip(keyLabel suffix " [macro] -> '" spec.value "'")
            return "macro"
        }
        if AppLauncher.TryActivate(spec.value) {
            OverlayBridge.Route(keyLabel, "app", spec.value, suffix)
            st.mode := Mode.Click
            st.target := ""
            UI.DebugTip(keyLabel suffix " -> переключение на '" spec.value "'")
            return "appLaunch"
        }
        if (spec.mode == Mode.Hold) {
            OverlayBridge.Route(keyLabel, "hold", spec.value, suffix)
            st.target := spec.value
            st.mode := Mode.Hold
            KeySender.TargetDown(spec.value, st)
            if (st.extraMods.Length > 0)
                KeySender.SuppressRepeat(st.extraMods)
            UI.DebugTip(keyLabel suffix " [hold] -> '" spec.value "'")
            return "hold"
        }
        if (spec.mode == Mode.TypeText) {
            OverlayBridge.Route(keyLabel, "text", spec.value, suffix)
            st.mode := Mode.Click
            st.target := ""
            KeySender.ReleaseAllModifiers()
            KeySender.SendText(spec.value, 1, 0, st)
            UI.DebugTip(keyLabel suffix " [text] -> '" spec.value "'")
            return "typeText"
        }
        OverlayBridge.Route(keyLabel, "click", spec.value, suffix)
        st.mode := Mode.Click
        st.target := spec.value
        if useAsyncClick
            KeySender.ClickTargetAsync(spec.value)
        else
            KeySender.ClickTarget(spec.value, st)
        UI.DebugTip(keyLabel suffix " [click] -> '" spec.value "'")
        return "click"
    }
}