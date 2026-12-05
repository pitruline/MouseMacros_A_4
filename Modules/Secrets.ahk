; ============================================================================
;  Secrets.ahk — зашифрованные привязки (пароли и прочие секреты)
; ----------------------------------------------------------------------------
;  НЕОБЯЗАТЕЛЬНЫЙ модуль. Подключается из ConfigCore.ahk через #Include *i:
;  нет файла — нет секретов, всё остальное работает как раньше.
;
;  Файл secrets.bin рядом со скриптом. Внутри — текст в формате settings.ini:
;      [chrome.exe : github.com]
;      Ctrl+Alt+P = "мой пароль"
;
;  При запуске (IniFile.Load) текст расшифровывается в память, и строки
;  секретов вставляются в НАЧАЛО одноимённых секций settings.ini (сразу под
;  заголовком), поэтому при совпадении комбинации побеждает settings.ini
;  (у парсера выигрывает последний дубль). Порядок секций не меняется;
;  секции, которых нет в settings.ini, добавляются в конец. Секретная строка,
;  которую settings.ini всё равно перекроет, отбрасывается сразу: иначе окно
;  «Дубликаты» показало бы пароль на экране.
;
;  Шифрование: PBKDF2-SHA256 (мастер-пароль) -> AES-256-CBC -> DPAPI текущего
;  пользователя Windows, целостность — HMAC-SHA256. Расшифрованный текст на
;  диск не пишется никогда.
;
;  Пароль спрашивается при запуске. Чтобы не вводить его при каждом
;  «Перезапустить», ключ передаётся новому экземпляру через переменную среды,
;  защищённую DPAPI (выключается: [Settings] SecretsRememberOnReload = 0).
; ============================================================================
class Secrets {
    static FilePath := A_ScriptDir "\secrets.bin"
    static EnvName := "MM_SECRETS_SESSION"
    static Entropy := "MouseMacros.Secrets.v1"
    static DefaultIterations := 200000
    static Reserved := Map("settings", 1, "input", 1, "programpaths", 1, "contextrules", 1)

    static Key := Buffer(0)          ; 64 байта: [0..31] AES, [32..63] HMAC
    static Salt := Buffer(0)
    static Iterations := 0
    static Unlocked := false
    static Text := ""                ; расшифрованный текст (только в памяти)
    static SecretLines := Map()      ; строки, попавшие в IniFile из секретов
    static Notes := []               ; предупреждения последней склейки (без значений)
    static TrayInstalled := false

    static EditorGui := 0
    static EditorEdit := 0
    static EditorStatus := 0
    static Dirty := false

    ; ========================================================================
    ;  Склейка — вызывается из IniFile.Load
    ; ========================================================================
    static Merge(content) {
        try {
            Secrets._InstallTray()
            if !FileExist(Secrets.FilePath)
                return content
            if !Secrets.Unlocked {
                if !Secrets._TryEnvSession()
                    Secrets._UnlockInteractive("Введите мастер-пароль секретов.`nОтмена — запуск без секретов.")
            }
            if !Secrets.Unlocked
                return content
            return Secrets._Glue(Secrets.Text, content)
        } catch as e {
            Secrets._Log("Merge: " e.Message " (строка " e.Line ")")
            return content
        }
    }

    ; Строка из IniFile пришла из секретов? (чтобы не отдавать её наружу, например по UDP)
    static IsSecretLine(line) {
        return Secrets.SecretLines.Has(line)
    }

    static _Glue(secretText, content) {
        Secrets.SecretLines := Map()
        Secrets.Notes := []

        ; --- что уже есть в settings.ini: имена секций и ключи
        existingName := Map()        ; норм. имя -> имя, как написано в settings.ini
        existingKeys := Map()        ; норм. имя -> Map(норм. ключ)
        cur := ""
        prevSlash := false
        for line in StrSplit(content, "`n", "`r") {
            t := Trim(line)
            if RegExMatch(t, "^\[(.+)\]$", &m) {
                cur := Secrets._NormSection(m[1])
                if !existingName.Has(cur)
                    existingName[cur] := Trim(m[1])
                if !existingKeys.Has(cur)
                    existingKeys[cur] := Map()
                prevSlash := false
                continue
            }
            if (cur == "" || t == "" || SubStr(t, 1, 1) == ";")
                continue
            if (!prevSlash && InStr(t, "="))
                existingKeys[cur][Secrets._NormKey(SubStr(t, 1, InStr(t, "=") - 1))] := true
            prevSlash := (SubStr(t, -1) == "\")
        }

        ; --- секреты: секция -> записи {key, lines}; повтор ключа заменяет прежний
        order := []
        sections := Map()
        cur := ""
        entry := 0
        prevSlash := false
        skipped := false
        for line in StrSplit(secretText, "`n", "`r") {
            t := Trim(line)
            if RegExMatch(t, "^\[(.+)\]$", &m) {
                cur := Secrets._NormSection(m[1])
                skipped := Secrets.Reserved.Has(cur)
                if skipped {
                    Secrets.Notes.Push("секция [" Trim(m[1]) "] пропущена: секреты — только для профилей")
                } else if !sections.Has(cur) {
                    sections[cur] := {name: Secrets._CanonSection(m[1]), entries: [], index: Map()}
                    order.Push(cur)
                }
                entry := 0
                prevSlash := false
                continue
            }
            if (t == "" || SubStr(t, 1, 1) == ";") {
                continue
            }
            if (cur == "") {
                if !skipped {
                    Secrets.Notes.Push("строки до первой [секции] пропущены")
                    skipped := true
                }
                continue
            }
            if skipped
                continue
            sec := sections[cur]
            if (prevSlash && IsObject(entry)) {
                entry.lines.Push(line)
            } else if InStr(t, "=") {
                k := Secrets._NormKey(SubStr(t, 1, InStr(t, "=") - 1))
                entry := {key: k, lines: [line]}
                if sec.index.Has(k)
                    sec.entries[sec.index[k]] := entry
                else {
                    sec.entries.Push(entry)
                    sec.index[k] := sec.entries.Length
                }
            } else {
                entry := 0
            }
            prevSlash := (SubStr(t, -1) == "\")
        }

        ; --- тела секций (без перекрытых settings.ini строк)
        bodies := Map()
        overridden := 0
        for normName in order {
            sec := sections[normName]
            keys := existingKeys.Has(normName) ? existingKeys[normName] : Map()
            body := ""
            for e in sec.entries {
                if keys.Has(e.key) {
                    overridden++
                    continue
                }
                for ln in e.lines {
                    body .= ln "`n"
                    Secrets.SecretLines[ln] := true
                }
            }
            if (body != "")
                bodies[normName] := body
        }
        if (overridden > 0)
            Secrets.Notes.Push("перекрыто settings.ini: " overridden " шт.")
        for n in Secrets.Notes
            Secrets._Log(n)
        if (bodies.Count == 0)
            return content

        ; --- сборка. Порядок секций settings.ini не меняется (от него зависит,
        ; какой подпрофиль подойдёт первым): строки секретов встают сразу под
        ; первым заголовком своей секции, то есть в её начало. Секций, которых
        ; в settings.ini нет, — в конец файла.
        out := ""
        done := Map()
        for line in StrSplit(content, "`n", "`r") {
            out .= line "`n"
            if RegExMatch(Trim(line), "^\[(.+)\]$", &m) {
                nm := Secrets._NormSection(m[1])
                if (bodies.Has(nm) && !done.Has(nm)) {
                    out .= bodies[nm]
                    done[nm] := true
                }
            }
        }
        for normName in order {
            if (bodies.Has(normName) && !done.Has(normName))
                out .= "[" sections[normName].name "]`n" bodies[normName]
        }
        return out
    }

    ; Ключ секции так же, как его понимает ProfileStore: "exe : контекст".
    static _NormSection(name) {
        name := Trim(name)
        if RegExMatch(name, "^(.+?)\s*:\s*(.+)$", &m)
            return StrLower(Trim(m[1])) ":" StrLower(Trim(m[2]))
        return StrLower(name)
    }

    static _CanonSection(name) {
        name := Trim(name)
        if RegExMatch(name, "^(.+?)\s*:\s*(.+)$", &m)
            return Trim(m[1]) " : " Trim(m[2])
        return name
    }

    static _NormKey(k) {
        k := Trim(k)
        try return StrLower(KeyCombo.Normalize(k))
        return StrLower(k)
    }

    ; ========================================================================
    ;  Разблокировка
    ; ========================================================================
    static _UnlockInteractive(msg) {
        Loop 3 {
            pwd := Secrets._AskPassword("MouseMacros — секреты", msg, false, "Без секретов")
            if (pwd == "")
                return false
            if Secrets._Unlock(pwd)
                return true
            msg := "Неверный пароль (или файл повреждён). Попытка " (A_Index + 1) " из 3."
        }
        return false
    }

    static _Unlock(pwd) {
        hdr := Secrets._ReadHeader()
        if !IsObject(hdr)
            return false
        key := Secrets._Derive(pwd, hdr.salt, hdr.iter)
        if !IsObject(key)
            return false
        r := Secrets._DecryptWith(key, hdr)
        if !r.ok {
            Secrets._Zero(key)
            return false
        }
        Secrets._SetKey(key, hdr.salt, hdr.iter)
        Secrets.Text := r.text
        Secrets.Unlocked := true
        Secrets._SaveEnvSession()
        return true
    }

    static _SetKey(key, salt, iter) {
        Secrets._Zero(Secrets.Key)
        Secrets.Key := key
        Secrets.Salt := salt
        Secrets.Iterations := iter
    }

    static _NewKey(pwd) {
        salt := Secrets._Random(32)
        iter := Secrets.DefaultIterations
        key := Secrets._Derive(pwd, salt, iter)
        if !IsObject(key)
            return false
        Secrets._SetKey(key, salt, iter)
        Secrets.Unlocked := true
        return true
    }

    ; ---- ключ для следующего экземпляра после Reload ----------------------
    static _RememberOn() {
        v := "1"
        try v := Trim(IniFile.GetValue("Settings", "SecretsRememberOnReload", "1"))
        return v != "0"
    }

    static _SaveEnvSession() {
        if !Secrets._RememberOn() {
            try EnvSet(Secrets.EnvName)
            return
        }
        try {
            raw := Buffer(64 + 32 + 4, 0)
            DllCall("RtlMoveMemory", "Ptr", raw.Ptr, "Ptr", Secrets.Key.Ptr, "Ptr", 64)
            DllCall("RtlMoveMemory", "Ptr", raw.Ptr + 64, "Ptr", Secrets.Salt.Ptr, "Ptr", 32)
            NumPut("UInt", Secrets.Iterations, raw, 96)
            blob := Secrets._Dpapi(raw, true)
            Secrets._Zero(raw)
            if (blob.Size > 0)
                EnvSet(Secrets.EnvName, Secrets._B64Encode(blob))
        }
    }

    static _TryEnvSession() {
        b64 := ""
        try b64 := EnvGet(Secrets.EnvName)
        if (b64 == "")
            return false
        if !Secrets._RememberOn() {
            try EnvSet(Secrets.EnvName)
            return false
        }
        try {
            raw := Secrets._Dpapi(Secrets._B64Decode(b64), false)
            if (raw.Size != 100)
                throw Error("bad session")
            key := Buffer(64)
            DllCall("RtlMoveMemory", "Ptr", key.Ptr, "Ptr", raw.Ptr, "Ptr", 64)
            salt := Buffer(32)
            DllCall("RtlMoveMemory", "Ptr", salt.Ptr, "Ptr", raw.Ptr + 64, "Ptr", 32)
            iter := NumGet(raw, 96, "UInt")
            Secrets._Zero(raw)
            hdr := Secrets._ReadHeader()
            if !IsObject(hdr) || hdr.iter != iter || !Secrets._BufEq(hdr.salt, salt)
                throw Error("session/file mismatch")
            r := Secrets._DecryptWith(key, hdr)
            if !r.ok
                throw Error("session key rejected")
            Secrets._SetKey(key, salt, iter)
            Secrets.Text := r.text
            Secrets.Unlocked := true
            return true
        } catch {
            try EnvSet(Secrets.EnvName)
            return false
        }
    }

    static Forget() {
        Secrets._Zero(Secrets.Key)
        Secrets.Key := Buffer(0)
        Secrets.Unlocked := false
        Secrets.Text := ""
        try EnvSet(Secrets.EnvName)
    }

    ; ========================================================================
    ;  Файл: "MMSC" | ver | iter | salt32 | iv16 | 0 (64 байта) | HMAC32 | DPAPI(AES(text))
    ; ========================================================================
    static _ReadHeader() {
        try {
            size := FileGetSize(Secrets.FilePath)
            if (size < 112)
                return 0
            f := FileOpen(Secrets.FilePath, "r", "CP0")
            raw := Buffer(size)
            f.RawRead(raw, size)
            f.Close()
            if (StrGet(raw.Ptr, 4, "CP0") != "MMSC" || NumGet(raw, 4, "UInt") != 1)
                return 0
            iter := NumGet(raw, 8, "UInt")
            if (iter < 1000)
                return 0
            return {raw: raw, iter: iter, salt: Secrets._Part(raw, 12, 32), iv: Secrets._Part(raw, 44, 16)
                , hmac: Secrets._Part(raw, 64, 32), blob: Secrets._Part(raw, 96, size - 96), pre: Secrets._Part(raw, 0, 64)}
        } catch as e {
            Secrets._Log("чтение secrets.bin: " e.Message)
            return 0
        }
    }

    static _DecryptWith(key, hdr) {
        res := {ok: false, text: ""}
        mac := Secrets._Hmac(key.Ptr + 32, Secrets._Cat(hdr.pre, hdr.blob))
        if !IsObject(mac) || !Secrets._BufEq(mac, hdr.hmac)
            return res          ; неверный пароль или файл изменён
        cipher := Secrets._Dpapi(hdr.blob, false)
        if (cipher.Size == 0) {
            Secrets._Log("DPAPI не расшифровал файл (другой пользователь Windows?)")
            return res
        }
        plain := Secrets._Aes(key.Ptr, hdr.iv, cipher, false)
        if !IsObject(plain)
            return res
        res.text := StrGet(plain, "UTF-8")
        Secrets._Zero(plain)
        res.ok := true
        return res
    }

    static _WriteFile(text) {
        if !Secrets.Unlocked || Secrets.Key.Size != 64
            throw Error("нет ключа")
        data := Secrets._Utf8Z(text)
        iv := Secrets._Random(16)
        cipher := Secrets._Aes(Secrets.Key.Ptr, iv, data, true)
        Secrets._Zero(data)
        if !IsObject(cipher)
            throw Error("AES не сработал")
        blob := Secrets._Dpapi(cipher, true)
        if (blob.Size == 0)
            throw Error("DPAPI не сработал")
        pre := Buffer(64, 0)
        for i, ch in [0x4D, 0x4D, 0x53, 0x43]      ; "MMSC"
            NumPut("UChar", ch, pre, i - 1)
        NumPut("UInt", 1, pre, 4)
        NumPut("UInt", Secrets.Iterations, pre, 8)
        DllCall("RtlMoveMemory", "Ptr", pre.Ptr + 12, "Ptr", Secrets.Salt.Ptr, "Ptr", 32)
        DllCall("RtlMoveMemory", "Ptr", pre.Ptr + 44, "Ptr", iv.Ptr, "Ptr", 16)
        mac := Secrets._Hmac(Secrets.Key.Ptr + 32, Secrets._Cat(pre, blob))
        if !IsObject(mac)
            throw Error("HMAC не сработал")
        final := Secrets._Cat(Secrets._Cat(pre, mac), blob)
        tmp := Secrets.FilePath ".tmp"
        try FileDelete(tmp)
        f := FileOpen(tmp, "w", "CP0")      ; CP0: без BOM, файл двоичный
        f.RawWrite(final)
        f.Close()
        if FileExist(Secrets.FilePath)
            try FileCopy(Secrets.FilePath, Secrets.FilePath ".bak", 1)
        FileMove(tmp, Secrets.FilePath, 1)
        Secrets.Text := text
    }

    ; ========================================================================
    ;  Трей
    ; ========================================================================
    static _InstallTray() {
        if Secrets.TrayInstalled
            return
        Secrets.TrayInstalled := true
        ; UI.SetupTray() начинается с A_TrayMenu.Delete() и вызывается после
        ; загрузки настроек — дописываем пункт сразу после него.
        if IsSet(UI) {
            try {
                orig := UI.GetMethod("SetupTray")
                UI.DefineProp("SetupTray", {Call: (self, params*) => (orig(self, params*), Secrets._AddTrayItem())})
            }
        }
        Secrets._AddTrayItem()
    }

    static _AddTrayItem() {
        name := "Секреты…"
        try A_TrayMenu.Delete(name)
        try {
            A_TrayMenu.Insert("Выход", name, (*) => Secrets.OpenEditor())
            return
        }
        try A_TrayMenu.Add(name, (*) => Secrets.OpenEditor())
    }

    ; ========================================================================
    ;  Редактор
    ; ========================================================================
    static OpenEditor(*) {
        if Secrets.EditorGui {
            try {
                Secrets.EditorGui.Show()
                WinActivate("ahk_id " Secrets.EditorGui.Hwnd)
            }
            return
        }
        if !FileExist(Secrets.FilePath) {
            pwd := Secrets._AskPassword("Секреты — новый файл"
                , "Файла секретов ещё нет. Придумайте мастер-пароль.`nБез него файл не открыть, восстановить его нельзя.", true, "Отмена")
            if (pwd == "")
                return
            if !Secrets._NewKey(pwd) {
                Secrets._Msg("Не удалось создать ключ (см. лог).", "error")
                return
            }
            Secrets.Text := Secrets._Template()
            try Secrets._WriteFile(Secrets.Text)
            catch as e {
                Secrets._Msg("Не удалось записать secrets.bin: " e.Message, "error")
                return
            }
            Secrets._SaveEnvSession()
        } else if Secrets.Unlocked {
            ; Секреты уже расшифрованы при запуске, но открыть редактор без
            ; пароля нельзя: иначе любой у компьютера увидит их через трей.
            if !Secrets._ConfirmInteractive()
                return
        } else {
            if !Secrets._UnlockInteractive("Введите мастер-пароль секретов.")
                return
        }
        Secrets._BuildEditor()
    }

    ; Проверка пароля, когда ключ уже в памяти: тот же PBKDF2 с той же солью,
    ; результат сравнивается с текущим ключом.
    static _ConfirmInteractive() {
        msg := "Введите мастер-пароль, чтобы открыть редактор секретов."
        Loop 3 {
            pwd := Secrets._AskPassword("Секреты MouseMacros", msg, false, "Отмена")
            if (pwd == "")
                return false
            key := Secrets._Derive(pwd, Secrets.Salt, Secrets.Iterations)
            ok := IsObject(key) && Secrets._BufEq(key, Secrets.Key)
            Secrets._Zero(key)
            if ok
                return true
            msg := "Неверный пароль. Попытка " (A_Index + 1) " из 3."
        }
        return false
    }

    static _BuildEditor() {
        bg := Secrets._Color("Bg", "1A1A2E")
        bg2 := Secrets._Color("Bg2", "252541")
        fg := Secrets._Color("Text", "FFFFFF")
        dim := Secrets._Color("Dim", "9AA0B5")

        g := Gui("+Resize +MinSize560x360", "Секреты MouseMacros")
        g.BackColor := bg
        g.MarginX := 12
        g.MarginY := 10
        g.SetFont("s9 c" dim, "Segoe UI")
        g.Add("Text", "xm ym w760", "Формат как в settings.ini. Строки ставятся в начало одноимённых профилей — при совпадении побеждает settings.ini.")
        g.SetFont("s11 c" fg, "Consolas")
        ed := g.Add("Edit", "xm y+6 w760 h460 Multi WantTab +HScroll -Wrap Background" bg2, Secrets.Text)
        g.SetFont("s9 c" dim, "Segoe UI")
        status := g.Add("Text", "xm y+6 w760", "")
        g.SetFont("s9 cDefault", "Segoe UI")
        bSave := g.Add("Button", "xm y+6 w120", "Сохранить")
        bApply := g.Add("Button", "x+8 w200", "Сохранить и перезапустить")
        bPwd := g.Add("Button", "x+8 w140", "Сменить пароль")
        bClose := g.Add("Button", "x+8 w100", "Закрыть")

        Secrets.EditorGui := g
        Secrets.EditorEdit := ed
        Secrets.EditorStatus := status
        Secrets.Dirty := false

        ed.OnEvent("Change", (*) => (Secrets.Dirty := true, Secrets.EditorStatus.Text := "Есть несохранённые изменения"))
        bSave.OnEvent("Click", (*) => Secrets._Save(false))
        bApply.OnEvent("Click", (*) => Secrets._Save(true))
        bPwd.OnEvent("Click", (*) => Secrets._ChangePassword())
        bClose.OnEvent("Click", (*) => Secrets._CloseEditor())
        g.OnEvent("Close", (*) => Secrets._CloseEditor())
        g.OnEvent("Escape", (*) => Secrets._CloseEditor())
        g.OnEvent("Size", (gui, minMax, w, h) => Secrets._Layout(w, h, [ed, status, bSave, bApply, bPwd, bClose]))
        g.Show("w784 h580")
        try SendMessage(0xB1, 0, 0, ed)      ; EM_SETSEL: без выделения всего текста
    }

    static _Layout(w, h, c) {
        if (w <= 0)
            return
        ed := c[1], status := c[2]
        ed.Move(, , w - 24, h - 130)
        status.Move(, h - 78, w - 24)
        x := 12
        for b in [c[3], c[4], c[5], c[6]] {
            b.GetPos(, , &bw)
            b.Move(x, h - 50)
            x += bw + 8
        }
    }

    static _Save(restart) {
        text := Secrets.EditorEdit.Value
        try Secrets._WriteFile(text)
        catch as e {
            Secrets.EditorStatus.Text := "Ошибка записи: " e.Message
            return
        }
        Secrets.Dirty := false
        ; Пробная склейка — только чтобы показать предупреждения формата.
        ; Список секретных строк текущего запуска при этом не трогаем.
        keepLines := Secrets.SecretLines
        try Secrets._Glue(text, "")
        notes := ""
        for n in Secrets.Notes
            notes .= (notes == "" ? "" : "; ") n
        Secrets.SecretLines := keepLines
        Secrets.EditorStatus.Text := "Сохранено " FormatTime(, "HH:mm:ss") ". Применится после перезапуска."
            . (notes != "" ? "  Внимание: " notes : "")
        if restart {
            Secrets._SaveEnvSession()
            try InputRouter.StopAllRunningMacros()
            Reload()
        }
    }

    static _ChangePassword() {
        pwd := Secrets._AskPassword("Секреты — новый пароль", "Новый мастер-пароль:", true, "Отмена")
        if (pwd == "")
            return
        oldKey := Secrets.Key, oldSalt := Secrets.Salt, oldIter := Secrets.Iterations
        keyCopy := Buffer(64)
        DllCall("RtlMoveMemory", "Ptr", keyCopy.Ptr, "Ptr", oldKey.Ptr, "Ptr", 64)
        if !Secrets._NewKey(pwd) {
            Secrets.EditorStatus.Text := "Не удалось создать ключ"
            return
        }
        try {
            Secrets._WriteFile(Secrets.Text)      ; последний сохранённый текст
        } catch as e {
            Secrets._SetKey(keyCopy, oldSalt, oldIter)
            Secrets.EditorStatus.Text := "Ошибка записи, пароль не изменён: " e.Message
            return
        }
        Secrets._Zero(keyCopy)
        Secrets._SaveEnvSession()
        Secrets.EditorStatus.Text := "Пароль изменён " FormatTime(, "HH:mm:ss")
            . (Secrets.Dirty ? ". Несохранённые правки в окне ещё не записаны." : ".")
    }

    static _CloseEditor() {
        if !Secrets.EditorGui
            return
        if Secrets.Dirty {
            ans := MsgBox("Сохранить изменения в секретах?", "Секреты MouseMacros", "YesNoCancel Icon? Owner" Secrets.EditorGui.Hwnd)
            if (ans == "Cancel")
                return true
            if (ans == "Yes") {
                Secrets._Save(false)
                if Secrets.Dirty
                    return true
            }
        }
        try Secrets.EditorEdit.Value := ""
        try Secrets.EditorGui.Destroy()
        Secrets.EditorGui := 0
        Secrets.EditorEdit := 0
        Secrets.EditorStatus := 0
        Secrets.Dirty := false
        return true
    }

    static _Template() {
        return "; Секреты MouseMacros. Формат как в settings.ini.`r`n"
            . "; Строки ставятся в начало одноимённых профилей, поэтому при совпадении`r`n"
            . "; комбинации побеждает settings.ini. Секции [Settings], [Input],`r`n"
            . "; [ProgramPaths], [ContextRules] здесь не действуют.`r`n"
            . ";`r`n"
            . "; [chrome.exe : github.com]`r`n"
            . "; Ctrl+Alt+P = `"мой пароль`"`r`n"
    }

    ; ========================================================================
    ;  Окно ввода пароля (модальное)
    ; ========================================================================
    static _AskPassword(title, msg, confirm, cancelText) {
        res := {pwd: ""}
        bg := Secrets._Color("Bg", "1A1A2E")
        bg2 := Secrets._Color("Bg2", "252541")
        fg := Secrets._Color("Text", "FFFFFF")
        g := Gui("+AlwaysOnTop -MinimizeBox", title)
        g.BackColor := bg
        g.MarginX := 16
        g.MarginY := 14
        g.SetFont("s10 c" fg, "Segoe UI")
        g.Add("Text", "w340", msg)
        e1 := g.Add("Edit", "w340 Password Background" bg2)
        e2 := 0
        if confirm {
            g.Add("Text", "w340", "Повторите пароль:")
            e2 := g.Add("Edit", "w340 Password Background" bg2)
        }
        err := g.Add("Text", "w340 cFF6B6B", "")
        g.SetFont("s9 cDefault", "Segoe UI")
        bOk := g.Add("Button", "w120 Default", "OK")
        bNo := g.Add("Button", "x+8 w140", cancelText)
        hwnd := g.Hwnd
        okFn := (*) => Secrets._AskOk(g, e1, e2, err, res)
        bOk.OnEvent("Click", okFn)
        bNo.OnEvent("Click", (*) => g.Destroy())
        g.OnEvent("Close", (*) => g.Destroy())
        g.OnEvent("Escape", (*) => g.Destroy())
        g.Show()
        try e1.Focus()
        WinWaitClose("ahk_id " hwnd)
        return res.pwd
    }

    static _AskOk(g, e1, e2, err, res) {
        p := e1.Value
        if (p == "") {
            err.Text := "Пароль пустой"
            return
        }
        if IsObject(e2) {
            if (StrLen(p) < 6) {
                err.Text := "Не короче 6 символов"
                return
            }
            if (e2.Value != p) {
                err.Text := "Пароли не совпадают"
                return
            }
        }
        res.pwd := p
        e1.Value := ""
        if IsObject(e2)
            e2.Value := ""
        g.Destroy()
    }

    ; ========================================================================
    ;  Криптография (Windows CNG + DPAPI)
    ; ========================================================================
    static _Derive(pwd, salt, iter) {
        pb := Secrets._Utf8(pwd)
        try {
            for flags in [8, 0] {          ; 8 = BCRYPT_ALG_HANDLE_HMAC_FLAG
                hAlg := 0
                if DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &hAlg, "WStr", "SHA256", "Ptr", 0, "UInt", flags, "UInt") || !hAlg
                    continue
                key := Buffer(64, 0)
                st := DllCall("bcrypt\BCryptDeriveKeyPBKDF2", "Ptr", hAlg, "Ptr", pb.Ptr, "UInt", pb.Size
                    , "Ptr", salt.Ptr, "UInt", salt.Size, "UInt64", iter, "Ptr", key.Ptr, "UInt", 64, "UInt", 0, "UInt")
                DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
                if (st == 0)
                    return key
            }
            Secrets._Log("PBKDF2 не сработал")
            return 0
        } finally {
            Secrets._Zero(pb)
        }
    }

    static _Aes(keyPtr, iv, data, encrypt) {
        hAlg := 0, hKey := 0
        try {
            if DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &hAlg, "WStr", "AES", "Ptr", 0, "UInt", 0, "UInt")
                return 0
            mode := "ChainingModeCBC"
            if DllCall("bcrypt\BCryptSetProperty", "Ptr", hAlg, "WStr", "ChainingMode", "WStr", mode, "UInt", (StrLen(mode) + 1) * 2, "UInt", 0, "UInt")
                return 0
            if DllCall("bcrypt\BCryptGenerateSymmetricKey", "Ptr", hAlg, "Ptr*", &hKey, "Ptr", 0, "UInt", 0, "Ptr", keyPtr, "UInt", 32, "UInt", 0, "UInt")
                return 0
            ivc := Buffer(16)
            DllCall("RtlMoveMemory", "Ptr", ivc.Ptr, "Ptr", iv.Ptr, "Ptr", 16)
            cap := data.Size + 32
            out := Buffer(cap, 0)
            n := 0
            fn := encrypt ? "bcrypt\BCryptEncrypt" : "bcrypt\BCryptDecrypt"
            st := DllCall(fn, "Ptr", hKey, "Ptr", data.Ptr, "UInt", data.Size, "Ptr", 0, "Ptr", ivc.Ptr, "UInt", 16
                , "Ptr", out.Ptr, "UInt", cap, "UInt*", &n, "UInt", 1, "UInt")     ; 1 = PKCS7
            if (st != 0 || n <= 0)
                return 0
            res := Buffer(n)
            DllCall("RtlMoveMemory", "Ptr", res.Ptr, "Ptr", out.Ptr, "Ptr", n)
            Secrets._Zero(out)
            return res
        } finally {
            if hKey
                DllCall("bcrypt\BCryptDestroyKey", "Ptr", hKey)
            if hAlg
                DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
        }
    }

    static _Hmac(keyPtr, data) {
        hAlg := 0, hHash := 0
        try {
            if DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", &hAlg, "WStr", "SHA256", "Ptr", 0, "UInt", 8, "UInt")
                return 0
            if DllCall("bcrypt\BCryptCreateHash", "Ptr", hAlg, "Ptr*", &hHash, "Ptr", 0, "UInt", 0, "Ptr", keyPtr, "UInt", 32, "UInt", 0, "UInt")
                return 0
            if (data.Size > 0 && DllCall("bcrypt\BCryptHashData", "Ptr", hHash, "Ptr", data.Ptr, "UInt", data.Size, "UInt", 0, "UInt"))
                return 0
            out := Buffer(32, 0)
            if DllCall("bcrypt\BCryptFinishHash", "Ptr", hHash, "Ptr", out.Ptr, "UInt", 32, "UInt", 0, "UInt")
                return 0
            return out
        } finally {
            if hHash
                DllCall("bcrypt\BCryptDestroyHash", "Ptr", hHash)
            if hAlg
                DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
        }
    }

    ; DPAPI текущего пользователя (+ своя «соль» Entropy).
    static _Dpapi(data, protect) {
        try {
            ent := Secrets._Utf8(Secrets.Entropy)
            bs := A_PtrSize * 2
            inB := Buffer(bs, 0), entB := Buffer(bs, 0), outB := Buffer(bs, 0)
            NumPut("UInt", data.Size, inB, 0), NumPut("Ptr", data.Ptr, inB, A_PtrSize)
            NumPut("UInt", ent.Size, entB, 0), NumPut("Ptr", ent.Ptr, entB, A_PtrSize)
            fn := protect ? "crypt32\CryptProtectData" : "crypt32\CryptUnprotectData"
            ok := DllCall(fn, "Ptr", inB, "Ptr", 0, "Ptr", entB, "Ptr", 0, "Ptr", 0, "UInt", 1, "Ptr", outB, "Int")
            if !ok
                return Buffer(0)
            n := NumGet(outB, 0, "UInt"), p := NumGet(outB, A_PtrSize, "Ptr")
            res := Buffer(n)
            DllCall("RtlMoveMemory", "Ptr", res.Ptr, "Ptr", p, "Ptr", n)
            if !protect
                DllCall("RtlZeroMemory", "Ptr", p, "Ptr", n)
            DllCall("LocalFree", "Ptr", p)
            return res
        } catch {
            return Buffer(0)
        }
    }

    static _Random(n) {
        b := Buffer(n, 0)
        DllCall("bcrypt\BCryptGenRandom", "Ptr", 0, "Ptr", b.Ptr, "UInt", n, "UInt", 2, "UInt")   ; SYSTEM_PREFERRED_RNG
        return b
    }

    ; ---- буферы -----------------------------------------------------------
    static _Utf8(s) {                ; без завершающего нуля
        n := StrPut(s, "UTF-8") - 1
        b := Buffer(Max(n, 0) + 1, 0)
        StrPut(s, b, "UTF-8")
        out := Buffer(Max(n, 0))
        if (n > 0)
            DllCall("RtlMoveMemory", "Ptr", out.Ptr, "Ptr", b.Ptr, "Ptr", n)
        Secrets._Zero(b)
        return out
    }

    static _Utf8Z(s) {               ; с завершающим нулём
        b := Buffer(StrPut(s, "UTF-8"), 0)
        StrPut(s, b, "UTF-8")
        return b
    }

    static _Part(src, off, n) {
        b := Buffer(n)
        DllCall("RtlMoveMemory", "Ptr", b.Ptr, "Ptr", src.Ptr + off, "Ptr", n)
        return b
    }

    static _Cat(a, b) {
        o := Buffer(a.Size + b.Size)
        DllCall("RtlMoveMemory", "Ptr", o.Ptr, "Ptr", a.Ptr, "Ptr", a.Size)
        DllCall("RtlMoveMemory", "Ptr", o.Ptr + a.Size, "Ptr", b.Ptr, "Ptr", b.Size)
        return o
    }

    static _BufEq(a, b) {
        if (a.Size != b.Size)
            return false
        diff := 0
        Loop a.Size
            diff |= NumGet(a, A_Index - 1, "UChar") ^ NumGet(b, A_Index - 1, "UChar")
        return diff == 0
    }

    static _Zero(b) {
        try {
            if IsObject(b) && b.Size > 0
                DllCall("RtlZeroMemory", "Ptr", b.Ptr, "Ptr", b.Size)
        }
    }

    static _B64Encode(buf) {
        n := 0
        flags := 0x40000001          ; BASE64 | NOCRLF
        DllCall("crypt32\CryptBinaryToStringW", "Ptr", buf.Ptr, "UInt", buf.Size, "UInt", flags, "Ptr", 0, "UInt*", &n)
        out := Buffer(n * 2, 0)
        DllCall("crypt32\CryptBinaryToStringW", "Ptr", buf.Ptr, "UInt", buf.Size, "UInt", flags, "Ptr", out.Ptr, "UInt*", &n)
        return StrGet(out, "UTF-16")
    }

    static _B64Decode(s) {
        n := 0
        if !DllCall("crypt32\CryptStringToBinaryW", "WStr", s, "UInt", 0, "UInt", 1, "Ptr", 0, "UInt*", &n, "Ptr", 0, "Ptr", 0)
            return Buffer(0)
        b := Buffer(n)
        DllCall("crypt32\CryptStringToBinaryW", "WStr", s, "UInt", 0, "UInt", 1, "Ptr", b.Ptr, "UInt*", &n, "Ptr", 0, "Ptr", 0)
        return b
    }

    ; ---- прочее -----------------------------------------------------------
    static _Color(name, fallback) {
        try return Format("{:06X}", UiTheme.%name%)
        return fallback
    }

    static _Msg(text, kind := "info") {
        if IsSet(UiDialog)
            try return UiDialog.Show({title: "Секреты MouseMacros", text: text, kind: kind
                , buttons: [{id: "ok", text: "OK", primary: true}], cancel: "ok"})
        MsgBox(text, "Секреты MouseMacros")
    }

    ; В лог — только служебные сообщения, никогда не значения секретов.
    static _Log(msg) {
        if IsSet(Logger)
            try Logger.Error("Secrets", msg)
    }
}
