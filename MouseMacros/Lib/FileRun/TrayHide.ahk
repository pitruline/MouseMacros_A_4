#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
DetectHiddenWindows True
SetTitleMatchMode 3   ; точное совпадение заголовка (иначе хост не находится)

DEBUG := true
SHOW_ERRORS := true

LOG_FILE := A_ScriptDir "\AHK_TrayHide_log.txt"

HOST_TITLE := "AHK_TrayHost_File_7A4B9C10"
CMD_DIR := A_Temp "\AHK_TrayHost_File_cmds"

WM_TRAY_CALLBACK := 0x401 ; WM_USER + 1

TrayHost := ""
TrayHostHwnd := 0
HostMutex := 0

TrayItems := Map()        ; id -> {hwnd, hIcon, owned}
HwndToId := Map()         ; hwnd -> id
NextTrayId := 1

NID_SIZE := 0
NID_OFF_HWND := 0
NID_OFF_UID := 0
NID_OFF_UFLAGS := 0
NID_OFF_CALLBACK := 0
NID_OFF_HICON := 0
NID_OFF_TIP := 0

modeRaw := A_Args.Length ? A_Args[1] : ""
mode := StrLower(modeRaw)
mode := StrReplace(mode, "/", "")
mode := StrReplace(mode, "-", "")

Log("=== start mode=[" mode "]")

; =========================================================
; HOST MODE
; =========================================================

if (mode = "host") {

    if (!SetupHost(true)) {
        Log("host setup failed")
        ExitApp()
    }

    Log("host ready")
    return
}

; =========================================================
; TEST MODE
; Полный тест трея в одном процессе, без автозапуска хоста.
; Запуск: TrayHide.ahk /test
; =========================================================

if (mode = "test") {

    HOST_TITLE := HOST_TITLE "_TEST"

    if (!SetupHost(false)) {
        Log("test setup failed")
        ErrorBox("Не удалось создать тестовый трей-хост. Закрой старые AHK-хосты и попробуй снова.")
        ExitApp()
    }

    Sleep(100)

    target := WinExist("A")
    Log("test active target=" target)

    if (!target || IsSystemWindow(target)) {
        Log("test: no valid active window")
        ErrorBox("Тест не нашёл подходящее активное окно.")
        ExitApp()
    }

    title := ""
    cls := ""
    exe := ""

    try title := WinGetTitle("ahk_id " target)
    try cls := WinGetClass("ahk_id " target)
    try exe := WinGetProcessPath("ahk_id " target)

    Log("test target title=[" title "] class=[" cls "] exe=[" exe "]")

    HideWindowToTray(target)

    Log("test mode is now waiting. Click tray icon to restore.")
    return
}

; =========================================================
; EXIT MODE
; Запуск: TrayHide.ahk /exit
; =========================================================

if (mode = "exit") {
    WriteCommand("EXIT")
    Log("exit command written")
    ExitApp()
}

; =========================================================
; LAUNCHER MODE
; Запуск без параметров.
; =========================================================

; Задержка для теста: успей переключиться на нужное окно.
; Потом можешь убрать или уменьшить.
Sleep(2000)

target := WinExist("A")
Log("launcher active target=" target)

if (!target || IsSystemWindow(target)) {
    Log("launcher: no valid active window")
    ErrorBox("Не найдено подходящее активное окно. Убедись, что нужная программа активна в момент запуска.")
    ExitApp()
}

title := ""
cls := ""
exe := ""

try title := WinGetTitle("ahk_id " target)
try cls := WinGetClass("ahk_id " target)
try exe := WinGetProcessPath("ahk_id " target)

Log("launcher target title=[" title "] class=[" cls "] exe=[" exe "]")

; Удаляем старые команды, чтобы хост не обработал что-то древнее.
ClearCommandFiles()

if (!WriteCommand(target)) {
    ErrorBox("Не удалось записать команду для хоста. Смотри лог.")
    ExitApp()
}

hostHwnd := WinExist(HOST_TITLE)

if (!hostHwnd) {
    Log("host not found, trying to run host")
    RunHost()
} else {
    Log("host already running, hostHwnd=" hostHwnd)
}

ExitApp()

; =========================================================
; FUNCTIONS
; =========================================================

Log(text) {
    global DEBUG, LOG_FILE

    if (!DEBUG)
        return

    line := A_Now " " text "`n"

    try {
        FileAppend(line, LOG_FILE)
        return
    }

    ; Запасной лог, если папка скрипта недоступна для записи.
    try FileAppend(line, A_Temp "\AHK_TrayHide_log.txt")
}

ErrorBox(text) {
    global SHOW_ERRORS, LOG_FILE

    if (!SHOW_ERRORS)
        return

    MsgBox(text "`n`nЛог рядом со скриптом:`n" LOG_FILE "`n`nЗапасной лог:`n" A_Temp "\AHK_TrayHide_log.txt")
}

SetupHost(enableCommandPolling) {
    global TrayHost, TrayHostHwnd, HOST_TITLE, WM_TRAY_CALLBACK, HostMutex
    global NID_SIZE, NID_OFF_HWND, NID_OFF_UID, NID_OFF_UFLAGS
    global NID_OFF_CALLBACK, NID_OFF_HICON, NID_OFF_TIP

    if (WinExist(HOST_TITLE)) {
        Log("SetupHost: host window already exists")
        return false
    }

    ; Мьютекс защищает от гонки: два быстрых запуска не создадут два хоста.
    HostMutex := DllCall("CreateMutexW", "Ptr", 0, "Int", 1, "Str", "Local\" HOST_TITLE, "Ptr")
    if (!HostMutex || A_LastError = 183) {   ; 183 = ERROR_ALREADY_EXISTS
        Log("SetupHost: mutex already exists, another host is alive")
        return false
    }

    if (A_PtrSize = 8) {
        NID_SIZE := 976
        NID_OFF_HWND := 8
        NID_OFF_UID := 16
        NID_OFF_UFLAGS := 20
        NID_OFF_CALLBACK := 24
        NID_OFF_HICON := 32
        NID_OFF_TIP := 40
    } else {
        NID_SIZE := 956
        NID_OFF_HWND := 4
        NID_OFF_UID := 8
        NID_OFF_UFLAGS := 12
        NID_OFF_CALLBACK := 16
        NID_OFF_HICON := 20
        NID_OFF_TIP := 24
    }

    TrayHost := Gui("+ToolWindow")

    ; Временный title не должен совпадать с HOST_TITLE.
    TrayHost.Title := "INIT_" HOST_TITLE

    OnMessage(WM_TRAY_CALLBACK, TrayCallback)

    TrayHost.Show("NoActivate Hide")
    TrayHostHwnd := TrayHost.Hwnd

    AllowMessage(TrayHostHwnd, WM_TRAY_CALLBACK)

    OnExit(CleanupTrayIcons)

    SetTimer(CheckTrayWindows, 2000)
    SetTimer(KeepAlive, 10000)
    SetTimer(ExitIfEmpty, -30000)

    if (enableCommandPolling) {
        SetTimer(CheckCommandFiles, 300)
        CheckCommandFiles()
    }

    ; Финальный title означает готовность.
    TrayHost.Title := HOST_TITLE

    Log("SetupHost ok, TrayHostHwnd=" TrayHostHwnd)
    return true
}

CheckCommandFiles() {
    global CMD_DIR

    if (!DirExist(CMD_DIR))
        return

    pattern := CMD_DIR "\*.cmd"

    Loop Files, pattern {
        filePath := A_LoopFileFullPath
        cmd := ""

        try {
            cmd := Trim(FileRead(filePath))
            FileDelete(filePath)
        } catch {
            Log("CheckCommandFiles: failed to read/delete " filePath)
            continue
        }

        if (cmd = "")
            continue

        Log("CheckCommandFiles: cmd=[" cmd "]")

        if (StrUpper(cmd) = "EXIT") {
            Log("EXIT command received")
            RestoreAllHiddenWindows()
            ExitApp()
        }

        hwnd := Number(cmd)

        if (!hwnd) {
            Log("CheckCommandFiles: invalid hwnd command")
            continue
        }

        HideWindowToTray(hwnd)
    }
}

ClearCommandFiles() {
    global CMD_DIR

    if (!DirExist(CMD_DIR))
        return

    pattern := CMD_DIR "\*.cmd"

    Loop Files, pattern {
        try FileDelete(A_LoopFileFullPath)
    }

    Log("ClearCommandFiles done")
}

WriteCommand(text) {
    global CMD_DIR

    try DirCreate(CMD_DIR)
    catch {
        Log("WriteCommand: DirCreate failed for " CMD_DIR)
        return false
    }

    fileName := CMD_DIR "\" A_Now "_" A_MSec "_" Random(1000, 9999) ".cmd"
    tmpName := fileName ".tmp"

    try {
        FileAppend(text, tmpName)
        FileMove(tmpName, fileName, 1)
        Log("WriteCommand ok: [" text "] -> " fileName)
        return true
    } catch {
        Log("WriteCommand failed for " fileName)
        return false
    }
}

RunHost() {
    cmd1 := '"' A_ScriptFullPath '" /host'
    Log("RunHost direct cmd=" cmd1)

    try {
        Run(cmd1, , "Hide")
        Log("RunHost direct ok")
        return
    } catch {
        Log("RunHost direct failed")
    }

    if (A_AhkPath != "") {
        cmd2 := '"' A_AhkPath '" "' A_ScriptFullPath '" /host'
        Log("RunHost explicit cmd=" cmd2)

        try {
            Run(cmd2, , "Hide")
            Log("RunHost explicit ok")
            return
        } catch {
            Log("RunHost explicit failed")
        }
    } else {
        Log("RunHost: A_AhkPath is empty")
    }

    ErrorBox("Не удалось запустить фоновый хост. Смотри лог.")
}

AllowMessage(hwnd, msg) {
    if (!hwnd || !msg)
        return

    try {
        DllCall("ChangeWindowMessageFilterEx",
            "Ptr", hwnd,
            "UInt", msg,
            "UInt", 1, ; MSGFLT_ALLOW
            "Ptr", 0)
    } catch {
        Log("AllowMessage failed for msg=" msg)
    }
}

IsSystemWindow(hwnd) {
    if (!hwnd)
        return true

    cls := ""

    try cls := WinGetClass("ahk_id " hwnd)

    if (cls = "Shell_TrayWnd"
        || cls = "Shell_SecondaryTrayWnd"
        || cls = "Progman"
        || cls = "WorkerW"
        || cls = "DV2ControlHost"
        || cls = "ShellDesktopSwitchHWND"
        || cls = "TopLevelWindowForOverflowXamlIsland"
        || cls = "#32768") {
        return true
    }

    return false
}

HideWindowToTray(hwnd) {
    global TrayHostHwnd, TrayItems, HwndToId

    if (!hwnd || hwnd = TrayHostHwnd)
        return

    if (!DllCall("IsWindow", "Ptr", hwnd, "Int")) {
        Log("HideWindowToTray: IsWindow=false for hwnd=" hwnd)
        return
    }

    if (IsSystemWindow(hwnd)) {
        Log("HideWindowToTray: system window, skip")
        return
    }

    if (HwndToId.Has(hwnd)) {
        Log("HideWindowToTray: hwnd already tracked, removing old icon")
        RemoveTrayIcon(HwndToId[hwnd])
    }

    title := ""
    try title := WinGetTitle("ahk_id " hwnd)

    if (title = "")
        title := "Окно " hwnd

    exePath := ""
    try exePath := WinGetProcessPath("ahk_id " hwnd)

    visibleBefore := DllCall("IsWindowVisible", "Ptr", hwnd, "Int")

    ; SW_HIDE = 0
    hideRet := DllCall("ShowWindow", "Ptr", hwnd, "Int", 0, "Int")
    err := A_LastError

    visibleAfter := DllCall("IsWindowVisible", "Ptr", hwnd, "Int")

    Log("HideWindowToTray: ShowWindow hwnd=" hwnd ", ret=" hideRet ", err=" err ", before=" visibleBefore ", after=" visibleAfter)

    if (visibleAfter) {
        Log("HideWindowToTray: window is still visible")
        ErrorBox("Не удалось скрыть окно. Скорее всего, не хватает прав или окно не поддерживает скрытие.")
        return
    }

    if (!AddTrayIcon(hwnd, title, exePath)) {
        Log("HideWindowToTray: AddTrayIcon failed, restoring window")
        DllCall("ShowWindow", "Ptr", hwnd, "Int", 5) ; SW_SHOW
    }
}

AddTrayIcon(hwnd, title, exePath) {
    global TrayItems, HwndToId, NextTrayId
    global TrayHostHwnd, WM_TRAY_CALLBACK
    global NID_SIZE, NID_OFF_HWND, NID_OFF_UID, NID_OFF_UFLAGS
    global NID_OFF_CALLBACK, NID_OFF_HICON, NID_OFF_TIP

    static NIM_ADD := 0
    static NIF_MESSAGE := 1, NIF_ICON := 2, NIF_TIP := 4

    iconInfo := GetProcessIcon(exePath)
    hIcon := iconInfo[1]
    iconOwned := iconInfo[2]

    if (!hIcon) {
        ; IDI_APPLICATION
        hIcon := DllCall("LoadIcon", "Ptr", 0, "Ptr", 32512, "Ptr")
        iconOwned := false
    }

    id := NextTrayId++

    nid := Buffer(NID_SIZE, 0)
    NumPut("UInt", NID_SIZE, nid, 0)
    NumPut("Ptr", TrayHostHwnd, nid, NID_OFF_HWND)
    NumPut("UInt", id, nid, NID_OFF_UID)
    NumPut("UInt", NIF_MESSAGE | NIF_ICON | NIF_TIP, nid, NID_OFF_UFLAGS)
    NumPut("UInt", WM_TRAY_CALLBACK, nid, NID_OFF_CALLBACK)
    NumPut("Ptr", hIcon, nid, NID_OFF_HICON)
    StrPut(SubStr(title, 1, 127), nid.Ptr + NID_OFF_TIP, 128, "UTF-16")

    ok := DllCall("shell32\Shell_NotifyIconW", "UInt", NIM_ADD, "Ptr", nid.Ptr)
    err := A_LastError

    Log("AddTrayIcon: Shell_NotifyIcon add id=" id ", ok=" ok ", err=" err)

    if (!ok) {
        if (iconOwned && hIcon)
            DllCall("DestroyIcon", "Ptr", hIcon)

        ErrorBox("Не удалось добавить иконку в трей.`nShell_NotifyIcon error=" err)
        return false
    }

    TrayItems[id] := { hwnd: hwnd, hIcon: hIcon, owned: iconOwned, pending: false, fails: 0 }
    HwndToId[hwnd] := id

    return true
}

GetProcessIcon(exePath) {
    if (exePath = "")
        return [0, false]

    hIcon := 0

    ; Маленькая иконка из exe-файла.
    DllCall("shell32\ExtractIconExW",
        "WStr", exePath,
        "Int", 0,
        "Ptr", 0,
        "Ptr*", &hIcon,
        "UInt", 1)

    return [hIcon, hIcon != 0]
}

TrayCallback(wParam, lParam, msg, hwnd) {
    global TrayItems

    static WM_LBUTTONUP := 0x202
    static WM_RBUTTONUP := 0x205

    id := wParam

    if (!TrayItems.Has(id))
        return

    if (lParam = WM_LBUTTONUP || lParam = WM_RBUTTONUP) {
        item := TrayItems[id]
        if (item.pending)
            return
        item.pending := true
        ; Не трогаем иконку внутри колбэка: Shell_NotifyIcon, вызванный пока
        ; проводник ждёт ответа на это сообщение, может не сработать (иконка-«призрак»).
        SetTimer(RestoreFromTray.Bind(id), -10)
    }
}

RestoreFromTray(id) {
    global TrayItems

    if (!TrayItems.Has(id))
        return

    item := TrayItems[id]
    win := "ahk_id " item.hwnd

    if (WinExist(win)) {
        try {
            WinShow(win)

            if (WinGetMinMax(win) = -1)
                WinRestore(win)

            WinActivate(win)
        }
    }

    RemoveTrayIcon(id)
    MaybeExitHost()
}

RemoveTrayIcon(id, final := false) {
    global TrayItems, HwndToId, TrayHostHwnd
    global NID_SIZE, NID_OFF_HWND, NID_OFF_UID

    static NIM_DELETE := 1

    if (!TrayItems.Has(id))
        return

    item := TrayItems[id]

    nid := Buffer(NID_SIZE, 0)
    NumPut("UInt", NID_SIZE, nid, 0)
    NumPut("Ptr", TrayHostHwnd, nid, NID_OFF_HWND)
    NumPut("UInt", id, nid, NID_OFF_UID)

    ok := DllCall("shell32\Shell_NotifyIconW", "UInt", NIM_DELETE, "Ptr", nid.Ptr)

    err := A_LastError
    Log("RemoveTrayIcon: Shell_NotifyIcon remove id=" id ", ok=" ok ", err=" err)

    ; Удаление не удалось (проводник занят) — повторяем, а не забываем иконку.
    if (!ok && !final && item.fails < 8) {
        item.fails += 1
        SetTimer(RemoveTrayIcon.Bind(id), -300)
        return
    }

    if (item.owned && item.hIcon)
        DllCall("DestroyIcon", "Ptr", item.hIcon)

    if (HwndToId.Has(item.hwnd) && HwndToId[item.hwnd] = id)
        HwndToId.Delete(item.hwnd)

    TrayItems.Delete(id)
    MaybeExitHost()
}

CheckTrayWindows() {
    global TrayItems

    idsToRemove := []

    for id, item in TrayItems {
        if (!DllCall("IsWindow", "Ptr", item.hwnd, "Int"))
            idsToRemove.Push(id)
    }

    for id in idsToRemove
        RemoveTrayIcon(id)

    if (idsToRemove.Length > 0)
        MaybeExitHost()
}

KeepAlive() {
    ; Пустой таймер, чтобы хост наверняка оставался живым.
}

MaybeExitHost() {
    global TrayItems

    if (TrayItems.Count = 0)
        SetTimer(ExitIfEmpty, -5000)
}

ExitIfEmpty() {
    global TrayItems

    if (TrayItems.Count = 0) {
        Log("No tray items left, host exits")
        ExitApp()
    }
}

RestoreAllHiddenWindows() {
    global TrayItems

    ids := []

    for id, item in TrayItems
        ids.Push(id)

    for id in ids
        RestoreFromTray(id)
}

CleanupTrayIcons(*) {
    global TrayItems

    ids := []

    for id, item in TrayItems
        ids.Push(id)

    for id in ids
        RemoveTrayIcon(id, true)
}