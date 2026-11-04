#Requires AutoHotkey v2.0
#SingleInstance Force
; Проверка «запуск от user» из скрипта-администратора (тот же приём, что в Launcher._DesktopShell).
; Запустите двойным кликом: скрипт сам запросит UAC, откроет Блокнот с временным файлом через
; оболочку рабочего стола и проверит, что Блокнот работает БЕЗ повышения прав.
if !A_IsAdmin {
    try Run('*RunAs "' A_AhkPath '" "' A_ScriptFullPath '"')
    ExitApp
}
SetTitleMatchMode 2
tmp := A_Temp "\mm_runasuser_test.txt"
try FileDelete(tmp)
FileAppend("тест запуска от user", tmp)

try {
    windows := ComObject("Shell.Application").Windows
    desktop := windows.Item(ComValue(19, 8))
    tlb := ComObjQuery(desktop, "{4C96BE40-915C-11CF-99D3-00AA004AE837}", "{000214E2-0000-0000-C000-000000000046}")
    ComCall(15, tlb, "Ptr*", &psv := 0)
    sv := ComValue(13, psv)
    iid := Buffer(16)
    NumPut("Int64", 0x20400, "Int64", 0x46000000000000C0, iid)
    ComCall(15, sv, "UInt", 0, "Ptr", iid, "Ptr*", &pdisp := 0)
    shell := ComValue(9, pdisp).Application
    shell.ShellExecute("notepad.exe", '"' tmp '"', "")
} catch as e {
    MsgBox("ОШИБКА запуска через оболочку:`n" e.Message "`n`nВ этом случае Launcher покажет окно выбора «Продолжить от админа / Остановить».", "Test_RunAsUser", "Iconx")
    ExitApp
}

if !WinWait("mm_runasuser_test", , 8) {
    MsgBox("Команда прошла без ошибки, но окно Блокнота не появилось за 8 секунд.`nПроверьте вручную, открылся ли Блокнот с файлом " tmp, "Test_RunAsUser", "Icon!")
    ExitApp
}
pid := WinGetPID()
elevated := IsElevated(pid)
text := (elevated = 0) ? "РАБОТАЕТ: Блокнот открылся с файлом и запущен БЕЗ прав администратора."
    : (elevated = 1) ? "НЕ РАБОТАЕТ как надо: Блокнот открылся, но С ПРАВАМИ АДМИНИСТРАТОРА."
    : "Блокнот открылся с файлом; определить его права не удалось (проверьте колонку «Повышенный» в Диспетчере задач)."
MsgBox(text, "Test_RunAsUser", (elevated = 0) ? "Iconi" : "Icon!")
try WinClose("ahk_pid " pid)
Sleep 300
try FileDelete(tmp)
ExitApp

IsElevated(pid) {
    hProc := DllCall("OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")
    if !hProc
        return -1
    hTok := 0
    result := -1
    if DllCall("advapi32\OpenProcessToken", "Ptr", hProc, "UInt", 0x0008, "Ptr*", &hTok) {
        elev := Buffer(4, 0)
        if DllCall("advapi32\GetTokenInformation", "Ptr", hTok, "Int", 20, "Ptr", elev, "UInt", 4, "UInt*", &len := 0)
            result := NumGet(elev, 0, "UInt") ? 1 : 0
        DllCall("CloseHandle", "Ptr", hTok)
    }
    DllCall("CloseHandle", "Ptr", hProc)
    return result
}
