; ============================================================================
;  UdpApiKeyDialog.ahk — локальные диалоги мастер-ключа
; ============================================================================
class UdpApiKeyDialog {
    static Attempts := 0
    static LockUntil := 0
    static DialogActive := false
    static DlgResult := ""

    static StartupPrompt() {
        if UdpApiCrypto.HasCached {
            try {
                if UdpApi.UnlockWithCached()
                    return true
            } catch {
            }
        }

        res := UdpApiKeyDialog._PasswordDialog("Мастер-ключ клиентов", "startup")
        return (res == "ok")
    }

    static ShowTrayUnlock() {
        if UdpApiCrypto.HasCached {
            try {
                if UdpApi.IsUnlocked()
                    return true

                return UdpApi.UnlockWithCached()
            } catch {
                return false
            }
        }

        res := UdpApiKeyDialog._PasswordDialog("Мастер-ключ клиентов", "tray")
        return (res == "ok")
    }

    static UnsupportedPrompt() {
        UdpApiKeyDialog.DlgResult := ""

        g := Gui("+AlwaysOnTop +ToolWindow", "Неподдерживаемый формат клиентов")
        g.SetFont("s9", "Segoe UI")

        g.Add("Text", "x10 y10 w420", "Файл clients.bin имеет старый или неподдерживаемый формат.")
        g.Add("Text", "x10 y30 w420", "Он не будет прочитан. Можно создать новый зашифрованный файл")
        g.Add("Text", "x10 y46 w420", "или продолжить работу без клиентов.")

        btnCreate := g.Add("Button", "x10 y80 w180 h28", "Создать новый")
        btnNo := g.Add("Button", "x200 y80 w180 h28", "Продолжить без клиентов")

        btnCreate.OnEvent("Click", (*) => UdpApiKeyDialog.DlgResult := "create")
        btnNo.OnEvent("Click", (*) => UdpApiKeyDialog.DlgResult := "locked")
        g.OnEvent("Close", (*) => UdpApiKeyDialog.DlgResult := "locked")

        g.Show("w440 h120")

        while (UdpApiKeyDialog.DlgResult == "")
            Sleep(50)

        try g.Destroy()

        return UdpApiKeyDialog.DlgResult
    }

    static ShowGenerateKey() {
        pwd := UdpApiCrypto.GeneratePassword(24)
        UdpApiKeyDialog.DlgResult := ""

        g := Gui("+AlwaysOnTop +ToolWindow", "Генерация мастер-ключа")
        g.SetFont("s9", "Segoe UI")

        g.Add("Text", "x10 y10 w460 cRed", "ВНИМАНИЕ: этот ключ показывается только один раз.")
        g.Add("Text", "x10 y28 w460", "Обязательно сохраните его. При утере ключа восстановить клиентов нельзя.")

        g.Add("Text", "x10 y56 w120", "Новый ключ:")
        ed := g.Add("Edit", "x130 y54 w330 ReadOnly", pwd)

        btnOk := g.Add("Button", "x10 y92 w180 h28", "Я сохранил ключ")
        btnCancel := g.Add("Button", "x200 y92 w120 h28", "Отмена")

        btnOk.OnEvent("Click", (*) => UdpApiKeyDialog.DlgResult := "ok")
        btnCancel.OnEvent("Click", (*) => UdpApiKeyDialog.DlgResult := "")
        g.OnEvent("Close", (*) => UdpApiKeyDialog.DlgResult := "")

        g.Show("w480 h130")

        while (UdpApiKeyDialog.DlgResult == "")
            Sleep(50)

        try g.Destroy()

        if (UdpApiKeyDialog.DlgResult == "ok")
            return pwd

        return ""
    }

    static _PasswordDialog(title, mode) {
        if UdpApiKeyDialog.DialogActive
            return "cancel"

        UdpApiKeyDialog.DialogActive := true
        UdpApiKeyDialog.DlgResult := ""

        g := Gui("+AlwaysOnTop +ToolWindow", title)
        g.SetFont("s9", "Segoe UI")

        g.Add("Text", "x10 y10 w360", "Введите мастер-ключ:")
        ed := g.Add("Edit", "x10 y30 w360 +Password")
        msg := g.Add("Text", "x10 y58 w420 cRed", "")

        btnOk := g.Add("Button", "x10 y88 w90 h28", "ОК")
        x := 110

        if (mode == "tray") {
            btnCancel := g.Add("Button", "x" x " y88 w90 h28", "Отмена")
            btnCancel.OnEvent("Click", (*) => UdpApiKeyDialog.DlgResult := "cancel")
            x += 100
        }

        btnNo := g.Add("Button", "x" x " y88 w180 h28", "Продолжить без ключа")

        btnOk.OnEvent("Click", (*) => UdpApiKeyDialog._TryUnlock(ed, msg))
        btnNo.OnEvent("Click", (*) => UdpApiKeyDialog.DlgResult := "nokey")
        g.OnEvent("Close", (*) => UdpApiKeyDialog.DlgResult := "cancel")

        g.Show("w440 h128")

        while (UdpApiKeyDialog.DlgResult == "")
            Sleep(50)

        try g.Destroy()

        UdpApiKeyDialog.DialogActive := false

        return UdpApiKeyDialog.DlgResult
    }

    static _TryUnlock(ed, msg) {
        waitSec := UdpApiKeyDialog._LockSeconds()

        if (waitSec > 0) {
            msg.Value := "Слишком много попыток. Повторите через " waitSec " сек."
            return
        }

        password := ed.Value
        ed.Value := ""

        unlocked := false

        try {
            unlocked := UdpApi.Unlock(password)
        } catch {
            unlocked := false
        }

        if unlocked {
            UdpApiKeyDialog.Attempts := 0
            UdpApiKeyDialog.LockUntil := 0
            UdpApiKeyDialog.DlgResult := "ok"
            return
        }

        UdpApiKeyDialog._RegisterFail()
        msg.Value := "Неверный ключ или файл повреждён."
    }

    static _RegisterFail() {
        UdpApiKeyDialog.Attempts++

        delay := 0

        if (UdpApiKeyDialog.Attempts >= 5)
            delay := 15000
        else if (UdpApiKeyDialog.Attempts >= 3)
            delay := 5000

        if (delay > 0)
            UdpApiKeyDialog.LockUntil := A_TickCount + delay

        if IsSet(UdpApiLogs)
            UdpApiLogs.LogSecurity("local_key_dialog", "bad_key", "attempt=" UdpApiKeyDialog.Attempts)
    }

    static _LockSeconds() {
        if (A_TickCount >= UdpApiKeyDialog.LockUntil)
            return 0

        return Ceil((UdpApiKeyDialog.LockUntil - A_TickCount) / 1000)
    }
}