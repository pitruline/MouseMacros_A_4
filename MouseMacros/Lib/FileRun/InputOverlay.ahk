; ============================================================================
;  InputOverlay.ahk  (AutoHotkey v2)
; ----------------------------------------------------------------------------
;  Оверлей всех нажатий клавиатуры и мыши в стиле Screencast Keys (Blender).
;  Каждое событие помечается: PHYS (физическое) или SYNTH (синтетическое,
;  т.е. инжектированное: SendInput/Send/макросы и т.п.).
;
;  Два блока:
;    1) "Текущие нажатия" - крупные клавиши-пилюли:  Ctrl + Shift + A
;    2) "Лог" - последние N событий (или комбинаций), новые сверху.
;
;  Запуск/остановка:
;    Повторный запуск скрипта ЗАКРЫВАЕТ уже работающий экземпляр и сам сразу
;    завершается. После этого запущенных копий не остаётся.
;
;  Горячие клавиши (меняются в InputOverlay.ini):
;    Ctrl+F12        показать / скрыть оверлей
;    Ctrl+Shift+F12  фильтр: ALL -> PHYS -> SYNTH
;    Ctrl+F11        режим лога: EVENTS (DOWN/UP/SCROLL) <-> COMBOS (комбинации)
;    Ctrl+Alt+F12    режим перемещения: блоки можно таскать мышью, позиция
;                    сохраняется в ini
;
;  Скрипт полностью автономный: ни от каких модулей и от MouseMacros не зависит.
;  Настройки: InputOverlay.ini рядом со скриптом (создаётся при первом запуске).
; ============================================================================
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
Persistent

; --- Повторный запуск = закрыть работающий экземпляр и выйти -----------------
ToggleOrExit()

global gQueue := []

ToggleOrExit() {
    prev := A_DetectHiddenWindows
    DetectHiddenWindows True
    found := false
    for hwnd in WinGetList("ahk_class AutoHotkey") {
        if (hwnd = A_ScriptHwnd)
            continue
        if !InStr(WinGetTitle("ahk_id " hwnd), A_ScriptFullPath)
            continue
        found := true
        pid := WinGetPID("ahk_id " hwnd)
        try PostMessage(0x0010, 0, 0, , "ahk_id " hwnd)   ; WM_CLOSE
        if ProcessWaitClose(pid, 2)                        ; не закрылся - добиваем
            try ProcessClose(pid)
    }
    DetectHiddenWindows prev
    if found
        ExitApp
}

; ============================================================================
;  ХУКИ: максимально лёгкие, только кладут сырое событие в очередь.
;  Событие: [тип(1=клав,2=мышь), wParam, vk|mouseData, scanCode, flags, tick]
; ============================================================================
KbHookProc(nCode, wParam, lParam) {
    global gQueue
    if (nCode = 0)
        gQueue.Push([1, wParam, NumGet(lParam, 0, "UInt"), NumGet(lParam, 4, "UInt"), NumGet(lParam, 8, "UInt"), A_TickCount])
    return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "UPtr", wParam, "Ptr", lParam, "Ptr")
}

MsHookProc(nCode, wParam, lParam) {
    global gQueue
    ; WM_MOUSEMOVE (0x200) игнорируем сразу - их тысячи в секунду.
    ; MSLLHOOKSTRUCT: pt(0) mouseData(8) flags(12) time(16)
    if (nCode = 0 && wParam != 0x200)
        gQueue.Push([2, wParam, NumGet(lParam, 8, "UInt"), 0, NumGet(lParam, 12, "UInt"), A_TickCount])
    return DllCall("CallNextHookEx", "Ptr", 0, "Int", nCode, "UPtr", wParam, "Ptr", lParam, "Ptr")
}

; ============================================================================
;  Рисование GDI+ (общие примитивы, кисть/перо переиспользуются)
; ============================================================================
class Gfx {
    static Brush := 0
    static Pen := 0
    static Fmt := 0
    static RF := Buffer(16, 0)
    static BB := Buffer(16, 0)
    static WCache := Map()

    static Init() {
        b := 0, p := 0, f := 0
        DllCall("gdiplus\GdipCreateSolidFill", "UInt", 0xFFFFFFFF, "Ptr*", &b, "Int")
        DllCall("gdiplus\GdipCreatePen1", "UInt", 0xFFFFFFFF, "Float", 1.0, "Int", 2, "Ptr*", &p, "Int")
        DllCall("gdiplus\GdipStringFormatGetGenericTypographic", "Ptr*", &f, "Int")
        Gfx.Brush := b
        Gfx.Pen := p
        Gfx.Fmt := f
    }

    static Free() {
        if (Gfx.Brush)
            DllCall("gdiplus\GdipDeleteBrush", "Ptr", Gfx.Brush, "Int")
        if (Gfx.Pen)
            DllCall("gdiplus\GdipDeletePen", "Ptr", Gfx.Pen, "Int")
        Gfx.Brush := 0
        Gfx.Pen := 0
    }

    static RRPath(x, y, w, h, r) {
        r := Max(1, Min(r, w / 2, h / 2))
        d := r * 2
        path := 0
        DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path, "Int")
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x, "Float", y, "Float", d, "Float", d, "Float", 180, "Float", 90, "Int")
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - d, "Float", y, "Float", d, "Float", d, "Float", 270, "Float", 90, "Int")
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - d, "Float", y + h - d, "Float", d, "Float", d, "Float", 0, "Float", 90, "Int")
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x, "Float", y + h - d, "Float", d, "Float", d, "Float", 90, "Float", 90, "Int")
        DllCall("gdiplus\GdipClosePathFigure", "Ptr", path, "Int")
        return path
    }

    static FillRR(g, x, y, w, h, r, argb) {
        path := Gfx.RRPath(x, y, w, h, r)
        DllCall("gdiplus\GdipSetSolidFillColor", "Ptr", Gfx.Brush, "UInt", argb, "Int")
        DllCall("gdiplus\GdipFillPath", "Ptr", g, "Ptr", Gfx.Brush, "Ptr", path, "Int")
        DllCall("gdiplus\GdipDeletePath", "Ptr", path, "Int")
    }

    static StrokeRR(g, x, y, w, h, r, argb, penW, dash) {
        path := Gfx.RRPath(x, y, w, h, r)
        DllCall("gdiplus\GdipSetPenColor", "Ptr", Gfx.Pen, "UInt", argb, "Int")
        DllCall("gdiplus\GdipSetPenWidth", "Ptr", Gfx.Pen, "Float", penW, "Int")
        DllCall("gdiplus\GdipSetPenDashStyle", "Ptr", Gfx.Pen, "Int", dash ? 1 : 0, "Int")
        DllCall("gdiplus\GdipDrawPath", "Ptr", g, "Ptr", Gfx.Pen, "Ptr", path, "Int")
        DllCall("gdiplus\GdipDeletePath", "Ptr", path, "Int")
    }

    static Text(g, str, x, y, font, argb) {
        if (str = "")
            return
        DllCall("gdiplus\GdipSetSolidFillColor", "Ptr", Gfx.Brush, "UInt", argb, "Int")
        NumPut("Float", x, Gfx.RF, 0)
        NumPut("Float", y, Gfx.RF, 4)
        NumPut("Float", 10000, Gfx.RF, 8)
        NumPut("Float", 10000, Gfx.RF, 12)
        DllCall("gdiplus\GdipDrawString", "Ptr", g, "WStr", str, "Int", -1, "Ptr", font, "Ptr", Gfx.RF, "Ptr", Gfx.Fmt, "Ptr", Gfx.Brush, "Int")
    }

    ; Ширина текста (с кэшем)
    static Width(g, str, font) {
        key := font . "|" . str
        if Gfx.WCache.Has(key)
            return Gfx.WCache[key]
        w := Gfx.Measure(g, str, font, &h)
        Gfx.WCache[key] := w
        return w
    }

    static Height(g, font) {
        Gfx.Measure(g, "Ag", font, &h)
        return h
    }

    static Measure(g, str, font, &h) {
        NumPut("Float", 0, Gfx.RF, 0)
        NumPut("Float", 0, Gfx.RF, 4)
        NumPut("Float", 10000, Gfx.RF, 8)
        NumPut("Float", 10000, Gfx.RF, 12)
        DllCall("gdiplus\GdipMeasureString", "Ptr", g, "WStr", str, "Int", -1, "Ptr", font, "Ptr", Gfx.RF, "Ptr", Gfx.Fmt, "Ptr", Gfx.BB, "Ptr", 0, "Ptr", 0, "Int")
        h := NumGet(Gfx.BB, 12, "Float")
        return NumGet(Gfx.BB, 8, "Float")
    }
}

; ============================================================================
;  Одно прозрачное окно-панель (layered window + DIB + GDI+)
; ============================================================================
class OverlayPanel {
    __New(name, w, h) {
        this.Name := name
        this.W := Integer(w)
        this.H := Integer(h)
        this.CfgX := ""
        this.CfgY := ""
        this.X := 0
        this.Y := 0
        g := Gui("+AlwaysOnTop -Caption +ToolWindow +Disabled +E0x080800A0")
        g.BackColor := 0x000000
        this.Gui := g
        this.Hwnd := g.Hwnd
        if !this.Hwnd
            throw Error("InputOverlay: не создан HWND окна")
        scr := DllCall("GetDC", "Ptr", 0, "Ptr")
        this.DC := DllCall("CreateCompatibleDC", "Ptr", scr, "Ptr")
        bmi := Buffer(40, 0)
        NumPut("UInt", 40, bmi, 0)
        NumPut("Int", this.W, bmi, 4)
        NumPut("Int", -this.H, bmi, 8)
        NumPut("UShort", 1, bmi, 12)
        NumPut("UShort", 32, bmi, 14)
        bits := 0
        this.HBmp := DllCall("CreateDIBSection", "Ptr", this.DC, "Ptr", bmi, "UInt", 0, "Ptr*", &bits, "Ptr", 0, "UInt", 0, "Ptr")
        DllCall("ReleaseDC", "Ptr", 0, "Ptr", scr, "Int")
        if !this.HBmp
            throw Error("InputOverlay: CreateDIBSection failed")
        this.Bits := bits
        this.OldBmp := DllCall("SelectObject", "Ptr", this.DC, "Ptr", this.HBmp, "Ptr")
        gr := 0
        st := DllCall("gdiplus\GdipCreateFromHDC", "Ptr", this.DC, "Ptr*", &gr, "Int")
        if (st != 0 || !gr)
            throw Error("InputOverlay: GdipCreateFromHDC failed, status " . st)
        this.G := gr
        DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gr, "Int", 4, "Int")
        DllCall("gdiplus\GdipSetTextRenderingHint", "Ptr", gr, "Int", 4, "Int")
        this.SizeBuf := Buffer(8, 0)
        NumPut("Int", this.W, this.SizeBuf, 0)
        NumPut("Int", this.H, this.SizeBuf, 4)
        this.PtSrc := Buffer(8, 0)
        this.Blend := Buffer(4, 0)                  ; AC_SRC_OVER, 0, alpha=255, AC_SRC_ALPHA
        NumPut("UChar", 255, this.Blend, 2)
        NumPut("UChar", 1, this.Blend, 3)
        this.Clear()
        this.Present()
    }

    Clear() {
        DllCall("msvcrt\memset", "Ptr", this.Bits, "Int", 0, "UPtr", this.W * this.H * 4, "Ptr")
    }

    ; Позицию не передаём (pptDst = NULL), иначе перетаскивание будет бороться с рендером.
    Present() {
        DllCall("UpdateLayeredWindow", "Ptr", this.Hwnd, "Ptr", 0, "Ptr", 0, "Ptr", this.SizeBuf, "Ptr", this.DC, "Ptr", this.PtSrc, "UInt", 0, "Ptr", this.Blend, "UInt", 2, "Int")
    }

    ; SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW
    Move(x, y) {
        this.X := x
        this.Y := y
        DllCall("SetWindowPos", "Ptr", this.Hwnd, "Ptr", -1, "Int", x, "Int", y, "Int", 0, "Int", 0, "UInt", 0x0051, "Int")
    }

    ; HWND_TOPMOST без перемещения/активации
    Top() {
        DllCall("SetWindowPos", "Ptr", this.Hwnd, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0013, "Int")
    }

    Show() {
        DllCall("ShowWindow", "Ptr", this.Hwnd, "Int", 8)
        this.Top()
    }

    Hide() {
        DllCall("ShowWindow", "Ptr", this.Hwnd, "Int", 0)
    }

    ; Режим перемещения: окно принимает мышь
    SetEdit(on) {
        if on
            this.Gui.Opt("-Disabled -E0x20")
        else
            this.Gui.Opt("+Disabled +E0x20")
    }

    Destroy() {
        try DllCall("gdiplus\GdipDeleteGraphics", "Ptr", this.G, "Int")
        try DllCall("SelectObject", "Ptr", this.DC, "Ptr", this.OldBmp, "Ptr")
        try DllCall("DeleteObject", "Ptr", this.HBmp, "Ptr")
        try DllCall("DeleteDC", "Ptr", this.DC, "Ptr")
        try this.Gui.Destroy()
    }
}

; ============================================================================
;  Основной класс
; ============================================================================
class InputOverlay {
    static IniPath := A_ScriptDir "\InputOverlay.ini"
    static Cfg := Map()
    static Dflt := Map()

    ; [секция, ключ, значение по умолчанию, комментарий]
    static Defs := [
        ["Position", "Monitor", "0", "Монитор: 0 = основной, иначе номер 1..N."],
        ["Position", "KeysX", "40", "Блок текущих нажатий, X. Отрицательное значение = отступ от ПРАВОГО края экрана до правого края блока."],
        ["Position", "KeysY", "-300", "Блок текущих нажатий, Y. Отрицательное значение = отступ от НИЖНЕГО края экрана до нижнего края блока."],
        ["Position", "LogX", "40", "Блок лога, X (правила те же)."],
        ["Position", "LogY", "-40", "Блок лога, Y (правила те же)."],
        ["Position", "StateX", "-40", "Блок состояния ядра MouseMacros, X (правила те же; по умолчанию правый нижний угол)."],
        ["Position", "StateY", "-40", "Блок состояния ядра MouseMacros, Y (правила те же)."],
        ["Display", "ShowKeys", "1", "Показывать блок текущих нажатий (1/0). 0 = режим «только лог»."],
        ["Display", "ShowLog", "1", "Показывать блок лога (1/0)."],
        ["Display", "ShowState", "1", "Показывать блок состояния ядра MouseMacros (1/0). Нужен включённый мост [Bridge]."],
        ["Display", "ShowDelta", "1", "В логе показывать интервал +Δt с предыдущей записи (1/0)."],
        ["Display", "ShowSteps", "0", "Писать в лог каждый шаг макроса (STEP) отдельной строкой. Выкл: шаги видны только в панели состояния (строка «Шаг:»)."],
        ["Display", "ShowFate", "1", "В логе у каждого события показывать «судьбу»: ДОШЛО (до Windows), ЗАМЕНА (физическое проглочено, в систему ушла синтетическая копия), ПЕРЕХВ (проглочено, в систему не попало), ? (не удалось определить). Пояснение (кто перехватил) идёт в конце строки."],
        ["Display", "ShowCause", "1", "В логе у синтетических событий показывать причину «<- F13» (из событий ядра) и пометки dup-UP / vkFF (1/0)."],
        ["Display", "CoreTextChars", "70", "Ширина текста событий ядра в логе, в символах (влияет на ширину блока лога)."],
        ["Display", "KeysWidth", "640", "Ширина блока текущих нажатий, px."],
        ["Display", "KeysRows", "2", "Сколько строк пилюль помещается в блоке текущих нажатий."],
        ["Display", "LogCount", "12", "Сколько последних событий / комбинаций показывать в логе."],
        ["Display", "LogWidth", "0", "Ширина блока лога, px. 0 = автоматически по LogNameChars."],
        ["Display", "LogNameChars", "18", "Ширина колонки имени в логе, в символах."],
        ["Display", "Scale", "0", "Масштаб интерфейса. 0 = автоматически по DPI системы."],
        ["Display", "Opacity", "255", "Общая непрозрачность 0..255 (применяется ко всем окнам, у которых нет своего значения)."],
        ["Display", "KeysOpacity", "-1", "Непрозрачность блока пилюль 0..255. -1 = брать общую Opacity."],
        ["Display", "LogOpacity", "-1", "Непрозрачность блока лога 0..255. -1 = брать общую Opacity."],
        ["Display", "StateOpacity", "-1", "Непрозрачность блока состояния ядра 0..255. -1 = брать общую Opacity."],
        ["Display", "KeysFontName", "Segoe UI", "Шрифт пилюль."],
        ["Display", "KeysFontSize", "22", "Размер шрифта пилюль, px."],
        ["Display", "LogFontName", "Consolas", "Шрифт лога (нужен моноширинный)."],
        ["Display", "LogFontSize", "13", "Размер шрифта лога, px."],
        ["Display", "ModSide", "0", "1 = различать LCtrl/RCtrl, LShift/RShift и т.д. в пилюлях."],
        ["Display", "PillTag", "1", "Метка PHYS/SYNTH внутри пилюли: 0 = нет, 1 = только SYNTH/MIX, 2 = всегда."],
        ["Behavior", "Filter", "ALL", "Фильтр событий: ALL / PHYS / SYNTH."],
        ["Behavior", "LogMode", "EVENTS", "EVENTS = каждое DOWN/UP/SCROLL отдельной строкой. COMBOS = только нажатия, с модификаторами: Ctrl+Shift+A."],
        ["Behavior", "ReleaseHoldMs", "350", "Сколько мс отпущенная клавиша остаётся на экране в полную силу."],
        ["Behavior", "FadeOutMs", "450", "Длительность затухания после этого, мс."],
        ["Behavior", "StuckWarnMs", "2500", "Синтетическая клавиша/кнопка зажата дольше этого времени (мс) = подозрение на залипание: пилюля показывает таймер, красная если ядро не объявило причину. 0 = выкл."],
        ["Behavior", "StuckCheck", "1", "Снимать с экрана клавиши, чьё отпускание было пропущено (проверка через GetAsyncKeyState)."],
        ["Behavior", "RenderMs", "33", "Период перерисовки, мс."],
        ["Behavior", "SettleMs", "60", "Задержка показа событий, мс. Нужна, чтобы к моменту показа успели прийти хук-копия события и решение ядра: по ним определяется «судьба» события (дошло до Windows / заменено / перехвачено). 0 = без задержки (метки станут менее точными)."],
        ["Behavior", "PhysSource", "raw", "Источник ФИЗИЧЕСКИХ событий: raw = Raw Input (не зависит от порядка хуков, не теряет отпускания; рекомендуется), hook = хуки (старый режим: ядро может «съесть» событие раньше оверлея). Синтетика всегда ловится хуком."],
        ["Behavior", "RehookMs", "0", "Как часто переустанавливать хуки поверх остальных, мс (0 = выкл). Нужно только при PhysSource=hook."],
        ["Behavior", "KeyPollMs", "100", "Период опроса РЕАЛЬНОГО состояния клавиш в системе (GetAsyncKeyState: Ctrl/Shift/Alt/Win, кнопки мыши), мс. Результат - две строки в панели состояния. 0 = выкл."],
        ["Behavior", "MismatchWarnMs", "800", "Система держит клавишу, а физически она отпущена и ядро причину не объявляло, дольше этого времени (мс) = предупреждение о залипании. 0 = выкл."],
        ["Behavior", "RingSeconds", "30", "Сколько последних секунд событий хранить в памяти для дампа (хоткей DumpHotkey) и воспроизведения."],
        ["Behavior", "AutoDump", "0", "1 = автоматически сохранять дамп .iolog при аномалиях (залипание, SAFE, STOP, сторож модификаторов). ВНИМАНИЕ: в дамп попадают нажатые клавиши, в том числе вводимые пароли."],
        ["Behavior", "DumpDir", "", "Папка для дампов. Пусто = папка Dumps рядом со скриптом. Хранится не больше 20 последних файлов."],
        ["Behavior", "TrayIcon", "1", "Показывать значок в трее (1/0)."],
        ["Colors", "PhysColor", "00FF88", "Цвет физических событий (RRGGBB)."],
        ["Colors", "SynthColor", "FF8800", "Цвет синтетических событий."],
        ["Colors", "MixColor", "FFE000", "Цвет комбинации, где смешаны PHYS и SYNTH (и рамки режима перемещения)."],
        ["Colors", "TextColor", "FFFFFF", "Цвет текста."],
        ["Colors", "DimColor", "9AA0B5", "Цвет второстепенного текста."],
        ["Colors", "BackColor", "1A1A2E", "Фон блоков."],
        ["Colors", "BorderColor", "444466", "Рамка блока лога."],
        ["Colors", "CoreColor", "5BC8FF", "Цвет событий ядра MouseMacros в логе."],
        ["Colors", "OkColor", "5ADB8A", "Цвет пометки ДОШЛО (событие дошло до системы)."],
        ["Colors", "WarnColor", "FF5555", "Цвет предупреждений (залипание, остановка макросов, сброс GestureSafety)."],
        ["Hotkeys", "ToggleHotkey", "Ctrl+F12", "Показать / скрыть оверлей. Формат: Ctrl+Shift+Alt+Win+Клавиша, например Ctrl+Alt+F12. Пусто = отключить."],
        ["Hotkeys", "FilterHotkey", "Ctrl+Shift+F12", "Переключить фильтр ALL/PHYS/SYNTH."],
        ["Hotkeys", "LogModeHotkey", "Ctrl+F11", "Переключить режим лога EVENTS/COMBOS."],
        ["Hotkeys", "EditHotkey", "Ctrl+Alt+F12", "Режим перемещения блоков мышью."],
        ["Hotkeys", "DumpHotkey", "Ctrl+Shift+F9", "Сохранить последние RingSeconds секунд событий в файл .iolog (его можно воспроизвести или приложить к описанию бага)."],
        ["Hotkeys", "ReplayHotkey", "Ctrl+Shift+F8", "Воспроизвести последний дамп в оверлее (без ввода в систему). Повторное нажатие останавливает."],
        ["Hotkeys", "SnapshotHotkey", "Ctrl+Shift+F11", "Снимок: состояние ядра + последние события -> буфер обмена (и в файл, если задан SnapshotDir). Удобно прикладывать к описанию бага."],
        ["File", "LogFile", "", "Путь к файлу лога. Пусто = не писать. ВНИМАНИЕ: в файл попадают ВСЕ нажатия, включая пароли."],
        ["File", "LogFileMaxLines", "500", "В файле хранятся только последние N записей (старые вытесняются, файл не растёт)."],
        ["Bridge", "BridgeEnabled", "1", "Принимать события ядра MouseMacros по UDP (1/0). В ядре должен быть подключён OverlayBridge.ahk."],
        ["Bridge", "BridgePort", "34599", "UDP-порт на 127.0.0.1. Должен совпадать с OverlayBridgePort в settings.ini ядра."],
        ["Bridge", "ShowCore", "1", "Показывать события ядра (ROUTE/MACRO/GEST/LAYER...) в логе (1/0)."],
        ["Bridge", "CoreNotes", "0", "Показывать в логе и текстовые подсказки ядра (UI.DebugTip). Обычно дублируют ROUTE, поэтому по умолчанию выкл."],
        ["Bridge", "CoreStaleMs", "4000", "Через сколько мс без сообщений ядро считается недоступным."],
        ["Bridge", "SnapshotDir", "", "Папка для файлов-снимков. Пусто = только буфер обмена. ВНИМАНИЕ: в снимке есть все недавние нажатия, включая пароли."],
        ["Bridge", "AutoSnapshot", "0", "1 = при залипании / SAFE / STOP автоматически сохранять снимок в SnapshotDir."],
        ["Probe", "ProbeWindow", "0", "ОПЦИЯ, по умолчанию ВЫКЛ. 1 = проба состояния модификаторов (Shift/Ctrl/Alt/Win) в потоке АКТИВНОГО окна (AttachThreadInput + GetKeyboardState). Если окно считает модификатор зажатым, а система и физика - отпущены, это тот самый случай «Проводник не реагирует на Del, пока не нажмёшь Win». Проба на мгновения подключает входную очередь оверлея к окну; запускается только после СИНТЕТИЧЕСКОГО ввода и никогда при зажатых модификаторах."],
        ["Probe", "ProbeWatchMs", "3000", "Сколько мс после последнего синтетического события проба активна (дальше - только пока расхождение не исчезнет). Вне этого окна проба окон не трогает."],
        ["Probe", "ProbeEveryMs", "250", "Период пробы, мс."],
        ["Probe", "ProbeConfirm", "2", "Сколько проб подряд должны показать расхождение, прежде чем предупредить (защита от ложных срабатываний из-за задержки очереди окна)."]
    ]

    ; --- состояние ---
    static Panels := []
    static KeysPanel := 0
    static LogPanel := 0
    static StatePanel := 0
    static Items := []
    static Held := Map()
    static LogEntries := []
    static KeysDirty := true
    static LogDirty := true
    static StateDirty := true
    static LastStateRender := 0
    static Visible := true
    static EditMode := false
    static TickCb := 0
    static CbKb := 0
    static CbMs := 0
    static HookKb := 0
    static HookMs := 0
    static GdipToken := 0
    static ScrDC := 0
    static MG := 0
    static Fams := []
    static fKeys := 0
    static fTag := 0
    static fLog := 0
    static LastTop := 0
    static LastStuck := 0
    static LastStuckWarn := 0
    static Toast := ""
    static ToastUntil := 0
    static MonL := 0
    static MonT := 0
    static MonR := 0
    static MonB := 0
    static FileOn := false
    static FilePath := ""
    static FileLines := []
    static FileDirty := false
    static FileMax := 500
    static LastFlush := 0
    static LastRehook := 0
    static RehookMs := 0
    static OpK := 1
    static OpBy := Map()
    static RawOk := false
    static RawGui := 0
    static BurstUntil := 0
    ; --- мост к ядру MouseMacros ---
    static BridgeOn := false
    static BridgeErr := ""
    static BSock := 0
    static BBuf := 0
    static BMarker := 0
    static ShowCore := true
    static CoreNotes := false
    static ShowDelta := true
    static ShowCause := true
    static ShowFate := true
    static ShowSteps := false
    static KeyPollMs := 100
    static MismatchWarnMs := 800
    static RingSec := 30
    static AutoDump := false
    static DumpDir := ""
    static Ring := []
    static LastKeyPoll := 0
    static StartTick := A_TickCount
    static Mism := Map()
    static ProbeOn := false
    static ProbeWatchMs := 3000
    static ProbeEveryMs := 250
    static ProbeConfirm := 2
    static LastProbe := 0
    static LastSynth := 0
    static ProbeMis := Map()
    static ProbeWarned := Map()
    static ProbeNoted := Map()
    static ProbeText := ""
    static MismWarned := Map()
    static SysRow1 := ""
    static SysRow2 := ""
    static SysRow2Col := "dim"
    static Replaying := false
    static ReplayEnd := 0
    static LastDump := ""
    static LastDumpAuto := 0
    static SettleMs := 60
    static OkColor := 0x5ADB8A
    static Pending := []
    static Recent := []
    static Claim := Map()
    static FateRun := 0
    static LastFateRehook := 0
    static CoreStaleMs := 4000
    static StuckWarnMs := 2500
    static Core := {alive: false, lastMsg: 0, pid: "", hello: 0, exe: "", cls: "", prof: "", ctx: "", layers: "", gest: "", mouse: "", held: "", run: "", udp: "", safe: "", note: "", noteTick: 0, last: "", lastTick: 0, warn: "", warnTick: 0}
    static Causes := []
    static Running := Map()
    static PhysDown := Map()
    static Hist := []
    static HistMax := 300
    static SnapDir := ""
    static AutoSnap := false
    static LastSnapAuto := 0
    static KeyCache := Map()
    static Demo := [
        {id: "d1", label: "Ctrl", tag: "PHYS", mod: "Ctrl", vk: 0, tDown: 0, tUp: 0, count: 1},
        {id: "d2", label: "Shift", tag: "SYNTH", mod: "Shift", vk: 0, tDown: 0, tUp: 0, count: 1},
        {id: "d3", label: "A", tag: "PHYS", mod: "", vk: 0, tDown: 0, tUp: 0, count: 1}
    ]

    static ModMap := Map(
        0x10, ["LShift", "Shift", 0xA0], 0xA0, ["LShift", "Shift", 0xA0], 0xA1, ["RShift", "Shift", 0xA1],
        0x11, ["LCtrl", "Ctrl", 0xA2], 0xA2, ["LCtrl", "Ctrl", 0xA2], 0xA3, ["RCtrl", "Ctrl", 0xA3],
        0x12, ["LAlt", "Alt", 0xA4], 0xA4, ["LAlt", "Alt", 0xA4], 0xA5, ["RAlt", "Alt", 0xA5],
        0x5B, ["LWin", "Win", 0x5B], 0x5C, ["RWin", "Win", 0x5C]
    )

    static MouseMap := Map(
        0x201, ["LMB", "DOWN"], 0x202, ["LMB", "UP"],
        0x204, ["RMB", "DOWN"], 0x205, ["RMB", "UP"],
        0x207, ["MMB", "DOWN"], 0x208, ["MMB", "UP"]
    )

    static NameFix := Map("Escape", "Esc", "Delete", "Del", "Insert", "Ins", "AppsKey", "Menu")

    ; ========================================================================
    ;  СТАРТ / ВЫХОД
    ; ========================================================================
    static Start() {
        try {
            this.LoadConfig()
            this.ApplyConfig()
            this.StartBridge()
            this.EnsureGdiPlus()
            Gfx.Init()
            this.MakeMeasure()
            this.MakeFonts()
            this.ResolveMonitor()
            this.MakeLayout()
            this.SetupTray()
            this.SetupHotkeys()
            OnMessage(0x0201, ObjBindMethod(this, "OnLButtonDown"))
            OnMessage(0x0232, ObjBindMethod(this, "OnExitSizeMove"))
            OnExit((*) => InputOverlay.Cleanup())
            this.InstallHooks()
            this.StartRaw()
            this.ShowAll()
            this.TickCb := ObjBindMethod(this, "Tick")
            SetTimer(this.TickCb, this.RenderMs)
        } catch as e {
            MsgBox("InputOverlay: ошибка запуска`n`n" e.Message "`nСтрока: " e.Line, "InputOverlay", "Iconx")
            ExitApp
        }
    }

    static Cleanup() {
        try SetTimer(this.TickCb, 0)
        try this.ProcessQueue(true)
        if (this.FileOn && this.FileDirty)
            this.FlushFile()
        this.StopBridge()
        if (this.HookKb)
            DllCall("UnhookWindowsHookEx", "Ptr", this.HookKb)
        if (this.HookMs)
            DllCall("UnhookWindowsHookEx", "Ptr", this.HookMs)
        this.HookKb := 0
        this.HookMs := 0
        for p in this.Panels
            p.Destroy()
        this.Panels := []
        for f in [this.fKeys, this.fTag, this.fLog] {
            if f
                DllCall("gdiplus\GdipDeleteFont", "Ptr", f, "Int")
        }
        for fam in this.Fams
            DllCall("gdiplus\GdipDeleteFontFamily", "Ptr", fam, "Int")
        Gfx.Free()
        if (this.MG)
            DllCall("gdiplus\GdipDeleteGraphics", "Ptr", this.MG, "Int")
        if (this.ScrDC)
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", this.ScrDC, "Int")
        ; GdiplusShutdown намеренно не вызываем: процесс завершается, а вызов
        ; при живых объектах GDI+ приводит к access violation.
        return 0
    }

    ; ========================================================================
    ;  НАСТРОЙКИ
    ; ========================================================================
    static LoadConfig() {
        existed := FileExist(this.IniPath)
        if !existed
            this.WriteDefaultIni()
        for d in this.Defs {
            this.Dflt[d[2]] := d[3]
            raw := IniRead(this.IniPath, d[1], d[2], "<<missing>>")
            if (raw = "<<missing>>") {
                ; ключ появился в новой версии скрипта - дописываем его в существующий ini
                raw := d[3]
                if existed
                    try IniWrite(d[3], this.IniPath, d[1], d[2])
            }
            this.Cfg[d[2]] := Trim(raw)
        }
    }

    static WriteDefaultIni() {
        txt := "; InputOverlay.ini - настройки оверлея нажатий`n; Изменения применяются после перезапуска скрипта (закрыть = запустить скрипт повторно).`n"
        sec := ""
        for d in this.Defs {
            if (d[1] != sec) {
                sec := d[1]
                txt .= "`n[" sec "]`n"
            }
            txt .= "; " d[4] "`n" d[2] "=" d[3] "`n"
        }
        try {
            f := FileOpen(this.IniPath, "w", "UTF-16")
            f.Write(txt)
            f.Close()
        }
    }

    static N(key) {
        v := this.Cfg[key]
        if IsNumber(v)
            return Number(v)
        return Number(this.Dflt[key])
    }

    static C(key) {
        v := RegExReplace(this.Cfg[key], "i)^(#|0x)")
        if !RegExMatch(v, "^[0-9A-Fa-f]{6}$")
            v := this.Dflt[key]
        return Integer("0x" v)
    }

    static ApplyConfig() {
        this.Scale := this.N("Scale")
        if (this.Scale <= 0)
            this.Scale := A_ScreenDPI / 96
        gop := Max(0, Min(255, this.N("Opacity")))
        this.OpBy := Map()
        for nm in ["Keys", "Log", "State"] {
            v := this.N(nm "Opacity")
            this.OpBy[nm] := ((v < 0) ? gop : Min(255, v)) / 255
        }
        this.OpK := gop / 255
        this.HoldMs := Max(0, this.N("ReleaseHoldMs"))
        this.FadeMs := Max(1, this.N("FadeOutMs"))
        this.LogCount := Max(1, Integer(this.N("LogCount")))
        this.NameChars := Max(8, Integer(this.N("LogNameChars")))
        this.ModSide := (this.N("ModSide") != 0)
        this.PillTag := Integer(this.N("PillTag"))
        this.StuckCheck := (this.N("StuckCheck") != 0)
        this.RenderMs := Max(10, Integer(this.N("RenderMs")))
        this.RehookMs := Max(0, Integer(this.N("RehookMs")))
        this.StuckWarnMs := Max(0, Integer(this.N("StuckWarnMs")))
        this.ShowDelta := (this.N("ShowDelta") != 0)
        this.ShowCause := (this.N("ShowCause") != 0)
        this.CoreTextChars := Max(20, Integer(this.N("CoreTextChars")))
        this.ShowCore := (this.N("ShowCore") != 0)
        this.CoreNotes := (this.N("CoreNotes") != 0)
        this.CoreStaleMs := Max(500, Integer(this.N("CoreStaleMs")))
        this.AutoSnap := (this.N("AutoSnapshot") != 0)
        sd := Trim(this.Cfg["SnapshotDir"])
        if (sd != "" && !RegExMatch(sd, "^([A-Za-z]:|\\\\)"))
            sd := A_ScriptDir "\" sd
        this.SnapDir := sd
        this.CoreColor := this.C("CoreColor")
        this.WarnColor := this.C("WarnColor")
        this.OkColor := this.C("OkColor")
        this.ShowFate := (this.N("ShowFate") != 0)
        this.ShowSteps := (this.N("ShowSteps") != 0)
        this.KeyPollMs := Max(0, Integer(this.N("KeyPollMs")))
        this.MismatchWarnMs := Max(0, Integer(this.N("MismatchWarnMs")))
        this.ProbeOn := (this.N("ProbeWindow") != 0)
        this.ProbeWatchMs := Max(500, Integer(this.N("ProbeWatchMs")))
        this.ProbeEveryMs := Max(100, Integer(this.N("ProbeEveryMs")))
        this.ProbeConfirm := Max(1, Integer(this.N("ProbeConfirm")))
        this.RingSec := Max(5, Integer(this.N("RingSeconds")))
        this.AutoDump := (this.N("AutoDump") != 0)
        this.DumpDir := Trim(this.Cfg["DumpDir"])
        if (this.DumpDir != "" && !RegExMatch(this.DumpDir, "^([A-Za-z]:|\\\\)"))
            this.DumpDir := A_ScriptDir "\" this.DumpDir
        this.SettleMs := Max(0, Integer(this.N("SettleMs")))
        f := StrUpper(this.Cfg["Filter"])
        this.Filter := (f = "PHYS" || f = "SYNTH") ? f : "ALL"
        m := StrUpper(this.Cfg["LogMode"])
        this.LogMode := (m = "COMBOS") ? "COMBOS" : "EVENTS"
        this.PhysColor := this.C("PhysColor")
        this.SynthColor := this.C("SynthColor")
        this.MixColor := this.C("MixColor")
        this.TextColor := this.C("TextColor")
        this.DimColor := this.C("DimColor")
        this.BackColor := this.C("BackColor")
        this.BorderColor := this.C("BorderColor")
        lf := Trim(this.Cfg["LogFile"])
        if (lf != "") {
            if !RegExMatch(lf, "^([A-Za-z]:|\\\\)")
                lf := A_ScriptDir "\" lf
            this.FileMax := Max(10, Integer(this.N("LogFileMaxLines")))
            try {
                if FileExist(lf) {
                    for ln in StrSplit(StrReplace(FileRead(lf, "UTF-8"), "`r"), "`n") {
                        if (ln != "")
                            this.FileLines.Push(ln)
                    }
                    if (this.FileLines.Length > this.FileMax)
                        this.FileLines.RemoveAt(1, this.FileLines.Length - this.FileMax)
                }
            }
            this.FilePath := lf
            this.FileOn := true
        }
    }

    ; ========================================================================
    ;  GDI+ / ШРИФТЫ / РАСКЛАДКА
    ; ========================================================================
    static EnsureGdiPlus() {
        si := Buffer(32, 0)
        NumPut("UInt", 1, si, 0)
        token := 0
        st := DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", si, "Ptr", 0, "Int")
        if (st != 0 || !token)
            throw Error("GdiplusStartup failed, status " . st)
        this.GdipToken := token
    }

    ; Graphics только для измерения текста
    static MakeMeasure() {
        this.ScrDC := DllCall("GetDC", "Ptr", 0, "Ptr")
        mg := 0
        DllCall("gdiplus\GdipCreateFromHDC", "Ptr", this.ScrDC, "Ptr*", &mg, "Int")
        this.MG := mg
        DllCall("gdiplus\GdipSetTextRenderingHint", "Ptr", mg, "Int", 4, "Int")
    }

    static MakeFont(name, size, style) {
        fam := 0
        st := DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", name, "Ptr", 0, "Ptr*", &fam, "Int")
        if (st != 0 || !fam)
            DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", "Arial", "Ptr", 0, "Ptr*", &fam, "Int")
        font := 0
        DllCall("gdiplus\GdipCreateFont", "Ptr", fam, "Float", size, "Int", style, "Int", 2, "Ptr*", &font, "Int")
        this.Fams.Push(fam)
        return font
    }

    static MakeFonts() {
        sc := this.Scale
        ks := Max(8, this.N("KeysFontSize")) * sc
        ls := Max(8, this.N("LogFontSize")) * sc
        kn := this.Cfg["KeysFontName"]
        this.fKeys := this.MakeFont(kn, ks, 1)
        this.fTag := this.MakeFont(kn, Max(9 * sc, ks * 0.42), 1)
        this.fLog := this.MakeFont(this.Cfg["LogFontName"], ls, 0)
    }

    static ResolveMonitor() {
        n := Integer(this.N("Monitor"))
        if (n < 1 || n > MonitorGetCount())
            n := MonitorGetPrimary()
        MonitorGet(n, &l, &t, &r, &b)
        this.MonL := l
        this.MonT := t
        this.MonR := r
        this.MonB := b
    }

    static MakeLayout() {
        sc := this.Scale
        mg := this.MG
        ; пилюли
        this.PillPadY := 7 * sc
        this.TagH := Gfx.Height(mg, this.fTag)
        this.PillH := Ceil(Gfx.Height(mg, this.fKeys) + 2 * this.PillPadY)
        rows := Max(1, Integer(this.N("KeysRows")))
        keysW := Max(120, this.N("KeysWidth"))
        keysH := rows * this.PillH + (rows - 1) * 8 * sc + 12 * sc
        ; лог
        this.LogLineH := Ceil(Gfx.Height(mg, this.fLog) + 2 * sc)
        this.CharW := Gfx.Width(mg, "0000000000", this.fLog) / 10
        logPad := 10 * sc
        extra := (this.ShowDelta ? 8 : 0) + (this.ShowCause ? 14 : 0) + (this.ShowFate ? 8 : 0)
        chars := 40 + this.NameChars + extra
        if (this.BridgeOn && this.ShowCore)
            chars := Max(chars, 23 + this.CoreTextChars)
        this.LogChars := chars
        logW := this.N("LogWidth")
        if (logW <= 0)
            logW := Ceil(this.CharW * chars + 2 * logPad)
        logH := Ceil(2 * logPad + (this.LogCount + 1) * this.LogLineH)

        this.Panels := []
        if (this.N("ShowKeys") != 0) {
            p := OverlayPanel("Keys", keysW, keysH)
            p.CfgX := "KeysX"
            p.CfgY := "KeysY"
            this.KeysPanel := p
            this.Panels.Push(p)
        }
        if (this.N("ShowLog") != 0) {
            p := OverlayPanel("Log", logW, logH)
            p.CfgX := "LogX"
            p.CfgY := "LogY"
            this.LogPanel := p
            this.Panels.Push(p)
        }
        if (this.BridgeOn && this.N("ShowState") != 0) {
            this.StateRows := 11
            stH := Ceil(2 * logPad + this.StateRows * this.LogLineH + 2 * sc)
            p := OverlayPanel("State", logW, stH)
            p.CfgX := "StateX"
            p.CfgY := "StateY"
            this.StatePanel := p
            this.Panels.Push(p)
        }
        this.PlacePanels()
    }

    static PlacePanels() {
        vl := SysGet(76)
        vt := SysGet(77)
        vr := vl + SysGet(78)
        vb := vt + SysGet(79)
        for p in this.Panels {
            x := Integer(this.N(p.CfgX))
            y := Integer(this.N(p.CfgY))
            px := (x >= 0) ? this.MonL + x : this.MonR + x - p.W
            py := (y >= 0) ? this.MonT + y : this.MonB + y - p.H
            px := Max(vl, Min(px, vr - p.W))
            py := Max(vt, Min(py, vb - p.H))
            p.Move(px, py)
            p.Hide()
        }
    }

    ; ========================================================================
    ;  ТРЕЙ / ГОРЯЧИЕ КЛАВИШИ
    ; ========================================================================
    static SetupTray() {
        A_IconHidden := (this.N("TrayIcon") = 0)
        A_IconTip := "InputOverlay"
        m := A_TrayMenu
        m.Delete()
        m.Add("Показать / скрыть", (*) => InputOverlay.ToggleVisible())
        m.Add("Режим перемещения", (*) => InputOverlay.ToggleEdit())
        m.Add("Фильтр: ALL > PHYS > SYNTH", (*) => InputOverlay.CycleFilter())
        m.Add("Режим лога: EVENTS / COMBOS", (*) => InputOverlay.ToggleLogMode())
        m.Add("Очистить лог", (*) => InputOverlay.ClearLog())
        m.Add("Снимок состояния (в буфер)", (*) => InputOverlay.TakeSnapshot(false))
        m.Add("Сохранить дамп событий (.iolog)", (*) => InputOverlay.DumpRing(false, ""))
        m.Add("Воспроизвести последний дамп / стоп", (*) => InputOverlay.StartReplay(""))
        m.Add("Воспроизвести файл...", (*) => InputOverlay.PickReplay())
        m.Add()
        m.Add("Выход", (*) => ExitApp())
    }

    static SetupHotkeys() {
        this.BindHotkey("ToggleHotkey", (*) => InputOverlay.ToggleVisible())
        this.BindHotkey("FilterHotkey", (*) => InputOverlay.CycleFilter())
        this.BindHotkey("LogModeHotkey", (*) => InputOverlay.ToggleLogMode())
        this.BindHotkey("EditHotkey", (*) => InputOverlay.ToggleEdit())
        this.BindHotkey("SnapshotHotkey", (*) => InputOverlay.TakeSnapshot(false))
        this.BindHotkey("DumpHotkey", (*) => InputOverlay.DumpRing(false, ""))
        this.BindHotkey("ReplayHotkey", (*) => InputOverlay.StartReplay(""))
    }

    static BindHotkey(key, fn) {
        raw := Trim(this.Cfg[key])
        if (raw = "")
            return
        hk := this.ParseHotkey(raw)
        try {
            Hotkey(hk, fn)
        } catch {
            MsgBox("Не удалось назначить хоткей " key " = «" raw "».`nПроверьте InputOverlay.ini.`nПример: Ctrl+Shift+F12", "InputOverlay", "Icon!")
        }
    }

    ; "Ctrl+Shift+F12" -> "^+F12". Старая запись вида "^+F12" тоже работает.
    static ParseHotkey(s) {
        parts := StrSplit(s, "+", " `t")
        if (parts.Length < 2)
            return s
        mods := ""
        loop parts.Length - 1 {
            w := StrLower(parts[A_Index])
            if (w = "ctrl" || w = "control")
                mods .= "^"
            else if (w = "shift")
                mods .= "+"
            else if (w = "alt")
                mods .= "!"
            else if (w = "win" || w = "windows" || w = "super")
                mods .= "#"
            else
                return s                    ; не словесная запись - считаем, что это символьная
        }
        key := parts[parts.Length]
        if (key = "")
            return s
        return mods . key
    }

    ; ========================================================================
    ;  RAW INPUT: источник ФИЗИЧЕСКИХ событий. WM_INPUT не проходит через цепочку
    ;  хуков, поэтому ядро MouseMacros (хук которого может стоять выше нашего и
    ;  глотать события) не может скрыть физическое нажатие/отпускание/колесо.
    ;  Ввод от SendInput тоже приходит сюда, но с hDevice = 0 - такой отбрасываем,
    ;  остаётся только физика.
    ; ========================================================================
    static StartRaw() {
        this.RawOk := false
        if (StrLower(Trim(this.Cfg["PhysSource"])) != "raw")
            return
        try {
            this.RawGui := Gui("+ToolWindow", "InputOverlay_RawSink")
            hwnd := this.RawGui.Hwnd
            sz := 8 + A_PtrSize
            rid := Buffer(sz * 2, 0)
            NumPut("UShort", 1, "UShort", 2, "UInt", 0x100, "Ptr", hwnd, rid, 0)
            NumPut("UShort", 1, "UShort", 6, "UInt", 0x100, "Ptr", hwnd, rid, sz)
            if !DllCall("RegisterRawInputDevices", "Ptr", rid, "UInt", 2, "UInt", sz, "Int")
                return
            OnMessage(0x00FF, ObjBindMethod(this, "OnRawInput"))
            this.RawOk := true
        }
    }

    static OnRawInput(wParam, lParam, msg, hwnd) {
        global gQueue
        static buf := Buffer(128, 0)
        size := 128
        n := DllCall("GetRawInputData", "Ptr", lParam, "UInt", 0x10000003, "Ptr", buf, "UInt*", &size, "UInt", 8 + 2 * A_PtrSize, "Int")
        if (n <= 0)
            return
        ; ВАЖНО: SendInput тоже порождает WM_INPUT, но с hDevice = 0 (нет физического
        ; устройства). Такие события - синтетика, их ловит хук с флагом injected.
        if (NumGet(buf, 8, "Ptr") = 0)
            return
        tick := DllCall("GetMessageTime", "Int") & 0xFFFFFFFF
        off := 8 + 2 * A_PtrSize
        if (NumGet(buf, 0, "UInt") = 1) {
            ; RAWKEYBOARD: MakeCode(0) Flags(2) Reserved(4) VKey(6)
            sc := NumGet(buf, off, "UShort")
            fl := NumGet(buf, off + 2, "UShort")
            vk := NumGet(buf, off + 6, "UShort")
            if (vk = 0xFF || vk = 0)
                return                                   ; фейковые события (Fake Shift у NumLock и т.п.)
            e0 := (fl & 2) ? 1 : 0
            if (vk = 0x10)
                vk := (sc = 0x36) ? 0xA1 : 0xA0
            else if (vk = 0x11)
                vk := e0 ? 0xA3 : 0xA2
            else if (vk = 0x12)
                vk := e0 ? 0xA5 : 0xA4
            gQueue.Push([3, (fl & 1), vk, sc, e0, tick])
        } else if (NumGet(buf, 0, "UInt") = 0) {
            ; RAWMOUSE: usFlags(0) pad(2) usButtonFlags(4) usButtonData(6)
            bf := NumGet(buf, off + 4, "UShort")
            bd := NumGet(buf, off + 6, "Short")
            for bit in [0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x100, 0x200, 0x400, 0x800] {
                if (bf & bit)
                    gQueue.Push([4, bit, bd, 0, 0, tick])
            }
        }
    }

    static InstallHooks() {
        this.CbKb := CallbackCreate(KbHookProc, "Fast", 3)
        this.CbMs := CallbackCreate(MsHookProc, "Fast", 3)
        hMod := DllCall("GetModuleHandle", "Ptr", 0, "Ptr")
        this.HookKb := DllCall("SetWindowsHookEx", "Int", 13, "Ptr", this.CbKb, "Ptr", hMod, "UInt", 0, "Ptr")
        this.HookMs := DllCall("SetWindowsHookEx", "Int", 14, "Ptr", this.CbMs, "Ptr", hMod, "UInt", 0, "Ptr")
        if (!this.HookKb || !this.HookMs)
            MsgBox("Не удалось установить хуки.`nКлавиатура: " this.HookKb "`nМышь: " this.HookMs, "InputOverlay", "Iconx")
    }

    ; Хук, поставленный позже, срабатывает раньше. Если MouseMacros стартовал/перезагрузился
    ; после оверлея, его хук идёт первым и "съедает" физические события до нас.
    ; Поэтому периодически ставим новые хуки поверх и снимаем старые.
    static Rehook(force := false) {
        this.LastRehook := A_TickCount
        if (this.RawOk && !force)
            return
        if (!this.HookKb || !this.HookMs)
            return
        Critical "On"
        oldK := this.HookKb
        oldM := this.HookMs
        hMod := DllCall("GetModuleHandle", "Ptr", 0, "Ptr")
        nk := DllCall("SetWindowsHookEx", "Int", 13, "Ptr", this.CbKb, "Ptr", hMod, "UInt", 0, "Ptr")
        nm := DllCall("SetWindowsHookEx", "Int", 14, "Ptr", this.CbMs, "Ptr", hMod, "UInt", 0, "Ptr")
        if nk {
            this.HookKb := nk
            if oldK
                DllCall("UnhookWindowsHookEx", "Ptr", oldK)
        }
        if nm {
            this.HookMs := nm
            if oldM
                DllCall("UnhookWindowsHookEx", "Ptr", oldM)
        }
        Critical "Off"
    }

    ; ========================================================================
    ;  МОСТ К ЯДРУ MouseMacros (UDP 127.0.0.1, только приём)
    ; ------------------------------------------------------------------------
    ;  ПРОТОКОЛ. Датаграмма = одна или несколько строк "ТИП|tick|поле|поле...".
    ;  tick - A_TickCount ядра (общий системный счётчик, сравним с тиками хуков).
    ;    HELLO|tick|pid|ver|скрипт      ядро запущено/перезагружено
    ;    READY|tick                     ядро закончило старт -> переустановить хуки
    ;    BYE|tick                       ядро завершается
    ;    NOTE|tick|текст                UI.DebugTip
    ;    ROUTE|tick|клавиша|вид|спек|суффикс   решение по нажатию
    ;    REL|tick|клавиша|как           отпускание привязанной клавиши
    ;    MACRO|tick|S|id|клавиша|текст  /  MACRO|tick|E|id|клавиша|мс|результат
    ;    STEP|tick|id|№|тип|значение    шаг макроса (опционально)
    ;    LAYER|tick|буква|уровень|почему
    ;    GEST|tick|фаза|кнопка|модиф|имя|инфо
    ;    STOP|tick|источник  /  SAFE|tick|причина
    ;    STATE|tick|exe|cls|prof|ctx|layers|gest|mouse|held|run|udp|safe
    ; ========================================================================
    static StartBridge() {
        this.BridgeOn := false
        if (this.N("BridgeEnabled") = 0)
            return
        port := Integer(this.N("BridgePort"))
        if (port < 1024 || port > 65535) {
            this.BridgeErr := "неверный BridgePort"
            return
        }
        try {
            wsa := Buffer(512, 0)
            if (DllCall("ws2_32\WSAStartup", "UShort", 0x0202, "Ptr", wsa, "Int") != 0)
                throw Error("WSAStartup не удался")
            sock := DllCall("ws2_32\socket", "Int", 2, "Int", 2, "Int", 17, "Ptr")
            if (sock = -1 || sock = 0)
                throw Error("не создан UDP-сокет")
            addr := Buffer(16, 0)
            NumPut("UShort", 2, addr, 0)
            NumPut("UShort", DllCall("ws2_32\htons", "UShort", port, "UShort"), addr, 2)
            NumPut("UInt", 0x0100007F, addr, 4)
            if (DllCall("ws2_32\bind", "Ptr", sock, "Ptr", addr, "Int", 16, "Int") = -1) {
                DllCall("ws2_32\closesocket", "Ptr", sock)
                throw Error("порт " port " занят")
            }
            one := 1
            DllCall("ws2_32\ioctlsocket", "Ptr", sock, "UInt", 0x8004667E, "UInt*", &one, "Int")
            this.BSock := sock
            this.BBuf := Buffer(4096, 0)
            ; скрытое окно-маркер: по нему ядро понимает, что оверлей запущен
            this.BMarker := Gui("+ToolWindow", "InputOverlay_BridgeMarker_v1")
            this.BridgeOn := true
        } catch as e {
            this.BridgeErr := e.Message
        }
    }

    static StopBridge() {
        if this.BSock {
            DllCall("ws2_32\closesocket", "Ptr", this.BSock)
            this.BSock := 0
        }
        if this.BMarker {
            try this.BMarker.Destroy()
            this.BMarker := 0
        }
        this.BridgeOn := false
    }

    ; Вычитывает все накопленные датаграммы. Вызывается в Tick ПЕРЕД обработкой
    ; очереди хуков: ядро шлёт ROUTE до того, как отправит синтетическое событие,
    ; поэтому к моменту обработки синтетики причина уже известна.
    static PollBridge() {
        out := []
        if !this.BSock
            return out
        loop 200 {
            n := DllCall("ws2_32\recvfrom", "Ptr", this.BSock, "Ptr", this.BBuf, "Int", 4096, "Int", 0, "Ptr", 0, "Ptr", 0, "Int")
            if (n <= 0)
                break
            data := StrGet(this.BBuf, n, "UTF-8")
            for ln in StrSplit(data, "`n", "`r") {
                if (ln != "")
                    out.Push(ln)
            }
        }
        return out
    }

    static P(parts, i) {
        return (parts.Length >= i) ? parts[i] : ""
    }

    static HandleCore(line) {
        parts := StrSplit(line, "|")
        if (parts.Length < 2 || !IsInteger(parts[2]))
            return
        kind := parts[1]
        tick := Integer(parts[2])
        now := A_TickCount
        c := this.Core
        c.alive := true
        c.lastMsg := now
        this.StateDirty := true
        txt := ""
        sub := "core"
        switch kind {
            case "HELLO":
                c.pid := this.P(parts, 3)
                c.hello := now
                this.Causes := []
                this.Running := Map()
                this.BurstUntil := now + 4000
                this.LastRehook := 0
                txt := "ядро запущено (pid " c.pid ")"
            case "READY":
                this.BurstUntil := now + 2500
                this.LastRehook := 0
            case "BYE":
                txt := "ядро завершает работу / перезагрузка"
                sub := "dim"
                c.alive := false
                c.lastMsg := 0
            case "NOTE":
                c.note := this.P(parts, 3)
                c.noteTick := tick
                if InStr(c.note, "СТОРОЖ") {
                    c.warn := c.note
                    c.warnTick := now
                    this.Anomaly("сторож модификаторов")
                }
                if this.CoreNotes {
                    txt := "NOTE " c.note
                    sub := "dim"
                }
            case "ROUTE":
                key := this.P(parts, 3)
                rk := this.P(parts, 4)
                spec := this.P(parts, 5)
                suf := this.P(parts, 6)
                this.OpenCause(tick, key, suf, rk)
                txt := "ROUTE " key suf " -> " rk . (spec != "" ? " '" spec "'" : "") . this.PhysHint(key, tick, rk)
                if (rk = "invalid")
                    sub := "warn"
                else if (rk = "nobind" || rk = "layerblock")
                    sub := "dim"
                c.last := txt
                c.lastTick := tick
            case "REL":
                key := this.P(parts, 3)
                i := this.Causes.Length
                while (i >= 1) {
                    cs := this.Causes[i]
                    if (cs.key = key && cs.t1 = 0) {
                        cs.t1 := tick
                        break
                    }
                    i -= 1
                }
            case "MACRO":
                ph := this.P(parts, 3)
                id := this.P(parts, 4)
                key := this.P(parts, 5)
                if (ph = "S") {
                    this.Running[id] := {key: key, tick: tick, n: 0, cur: "", stepTick: tick}
                    found := false
                    i := this.Causes.Length
                    while (i >= 1) {
                        cs := this.Causes[i]
                        if (cs.kind = "macro" && cs.key = key && cs.id = 0 && tick - cs.t0 < 500) {
                            cs.id := id
                            cs.t1 := 0
                            found := true
                            break
                        }
                        i -= 1
                    }
                    if !found {
                        this.Causes.Push({key: key, label: key, kind: "macro", t0: tick, t1: 0, id: id})
                        txt := "MACRO #" id " старт " key " '" this.P(parts, 6) "'"
                    }
                } else {
                    res := this.P(parts, 7)
                    if this.Running.Has(id)
                        this.Running.Delete(id)
                    for cs in this.Causes {
                        if (cs.id = id)
                            cs.t1 := tick
                    }
                    txt := "MACRO #" id " " key " " res " " this.P(parts, 6) "мс"
                    sub := (res = "ok") ? "core" : (res = "stopped" ? "dim" : "warn")
                }
            case "STEP":
                sid := this.P(parts, 3)
                if this.Running.Has(sid) {
                    rr := this.Running[sid]
                    rr.n += 1
                    rr.cur := this.P(parts, 5) " " this.P(parts, 6)
                    rr.stepTick := tick
                }
                if this.ShowSteps {
                    txt := "STEP #" sid "." this.P(parts, 4) " " this.P(parts, 5) " " this.P(parts, 6)
                    sub := "dim"
                }
            case "LAYER":
                txt := "LAYER " this.P(parts, 3) " -> " this.P(parts, 4) " (" this.P(parts, 5) ")"
            case "GEST":
                mods := this.P(parts, 5)
                nm := this.P(parts, 6)
                inf := this.P(parts, 7)
                txt := "GEST " this.P(parts, 3) " " . (mods != "" ? mods "+" : "") . this.P(parts, 4) . (nm != "" ? " '" nm "'" : "") . (inf != "" ? " " inf : "")
                sub := "gest"
                c.last := txt
                c.lastTick := tick
            case "STOP":
                txt := "STOP все макросы остановлены" (this.P(parts, 3) != "" ? " (" this.P(parts, 3) ")" : "")
                sub := "warn"
                this.Running := Map()
                for cs in this.Causes {
                    if (cs.t1 = 0)
                        cs.t1 := tick
                }
                c.warn := txt
                c.warnTick := now
                this.Anomaly("STOP макросов")
            case "SAFE":
                txt := "SAFE сброс GestureSafety: " this.P(parts, 3)
                sub := "warn"
                c.warn := txt
                c.warnTick := now
                this.Anomaly("SAFE сброс")
            case "STATE":
                c.exe := this.P(parts, 3)
                c.cls := this.P(parts, 4)
                c.prof := this.P(parts, 5)
                c.ctx := this.P(parts, 6)
                c.layers := this.P(parts, 7)
                c.gest := this.P(parts, 8)
                c.mouse := this.P(parts, 9)
                c.held := this.P(parts, 10)
                c.run := this.P(parts, 11)
                c.udp := this.P(parts, 12)
                c.safe := this.P(parts, 13)
        }
        if (txt != "")
            this.PushCore(tick, sub, txt)
    }

    ; Окно причины: какие синтетические события объясняются этим решением ядра
    static OpenCause(tick, key, suf, rk) {
        t1 := 0
        if (rk = "macro" || rk = "hold" || rk = "passthrough")
            t1 := 0                                   ; открыто до MACRO E / REL / STOP
        else if (rk = "click")
            t1 := tick + 500
        else if (rk = "mouse" || rk = "text")
            t1 := tick + 2000
        else if (rk = "cond")
            t1 := tick + 5000
        else
            t1 := tick + 300
        this.Causes.Push({key: key, label: key suf, kind: rk, t0: tick, t1: t1, id: 0})
        if (this.Causes.Length > 40)
            this.Causes.RemoveAt(1)
    }

    static FindCause(t) {
        i := this.Causes.Length
        while (i >= 1) {
            cs := this.Causes[i]
            if (cs.t0 - 30 <= t) {
                if (cs.t1 = 0) {
                    if (t - cs.t0 < 60000)
                        return cs
                } else if (t <= cs.t1 + 120) {
                    return cs
                }
            }
            i -= 1
        }
        return 0
    }

    ; "Ctrl+F13" -> "F13", "RButton" -> "RMB"
    static KeyToken(key) {
        t := key
        p := InStr(t, "+", , -1)
        if (p > 0 && p < StrLen(t))
            t := SubStr(t, p + 1)
        l := StrLower(t)
        if (l = "rbutton")
            return "RMB"
        if (l = "lbutton")
            return "LMB"
        if (l = "mbutton")
            return "MMB"
        if (l = "xbutton1")
            return "X1"
        if (l = "xbutton2")
            return "X2"
        return t
    }

    ; Сколько мс прошло от физического нажатия до решения ядра (или "PHYS не виден")
    static PhysHint(key, tick, rk) {
        if (InStr(key, "Gesture") || rk = "nobind")
            return ""
        tok := StrUpper(this.KeyToken(key))
        ph := this.PhysDown.Get(tok, 0)
        if (ph && tick - ph >= -20 && tick - ph < 1500)
            return "  [+" (tick - ph) "мс от PHYS]"
        return this.RawOk ? "" : "  [PHYS не виден]"
    }

    static AddHist(ln) {
        this.Hist.Push(ln)
        if (this.Hist.Length > this.HistMax)
            this.Hist.RemoveAt(1, this.Hist.Length - this.HistMax)
    }

    ; Событие ядра -> лог, история, файл
    static PushCore(tick, sub, text) {
        ln := A_YYYY "-" A_MM "-" A_DD " " this.TimeStr(tick) " | CORE | " text
        this.AddHist(ln)
        if this.FileOn {
            this.FileLines.Push(ln)
            this.FileDirty := true
        }
        if !this.ShowCore
            return
        dt := this.LogEntries.Length ? Max(0, tick - this.LogEntries[1].tick) : 0
        this.LogEntries.InsertAt(1, {kind: "CORE", sub: sub, time: this.TimeStr(tick), text: text, tick: tick, dt: dt, type: "CORE", name: text, raw: text, tag: "", state: "", count: 1, cause: "", note: ""})
        while (this.LogEntries.Length > this.LogCount)
            this.LogEntries.Pop()
        this.LogDirty := true
    }

    ; ========================================================================
    ;  ПЕРЕКЛЮЧАТЕЛИ
    ; ========================================================================
    static ShowAll() {
        for p in this.Panels
            p.Show()
        this.KeysDirty := true
        this.LogDirty := true
        this.StateDirty := true
        this.Visible := true
    }

    static ToggleVisible() {
        if this.Visible {
            if this.EditMode
                this.SetEdit(false)
            for p in this.Panels
                p.Hide()
            this.Visible := false
        } else {
            this.ShowAll()
        }
    }

    static SetEdit(on) {
        this.EditMode := on
        for p in this.Panels
            p.SetEdit(on)
        this.KeysDirty := true
        this.LogDirty := true
        this.StateDirty := true
    }

    static ToggleEdit() {
        if !this.Visible
            this.ShowAll()
        this.SetEdit(!this.EditMode)
    }

    static CycleFilter() {
        if (this.Filter = "ALL")
            this.Filter := "PHYS"
        else if (this.Filter = "PHYS")
            this.Filter := "SYNTH"
        else
            this.Filter := "ALL"
        this.Items := []
        this.Held := Map()
        this.KeysDirty := true
        this.LogDirty := true
    }

    static ToggleLogMode() {
        this.LogMode := (this.LogMode = "EVENTS") ? "COMBOS" : "EVENTS"
        this.LogDirty := true
    }

    static ClearLog() {
        this.LogEntries := []
        this.LogDirty := true
    }

    ; --- перетаскивание блоков в режиме перемещения ---
    static OnLButtonDown(wParam, lParam, msg, hwnd) {
        if !this.EditMode
            return
        for p in this.Panels {
            if (p.Hwnd = hwnd) {
                PostMessage(0x00A1, 2, 0, , "ahk_id " hwnd)   ; WM_NCLBUTTONDOWN, HTCAPTION
                return 0
            }
        }
    }

    static OnExitSizeMove(wParam, lParam, msg, hwnd) {
        for p in this.Panels {
            if (p.Hwnd != hwnd)
                continue
            WinGetPos(&x, &y, , , "ahk_id " hwnd)
            rx := x - this.MonL
            ry := y - this.MonT
            p.X := x
            p.Y := y
            try IniWrite(rx, this.IniPath, "Position", p.CfgX)
            try IniWrite(ry, this.IniPath, "Position", p.CfgY)
            this.Cfg[p.CfgX] := rx
            this.Cfg[p.CfgY] := ry
        }
    }

    ; ========================================================================
    ;  ОБРАБОТКА СОБЫТИЙ
    ; ========================================================================
    static ProcessQueue(flush := false) {
        global gQueue
        ; Всё (датаграммы ядра и события ввода) складываем в общий список Pending и
        ; обрабатываем строго по времени. При равном времени: физика -> ядро -> синтетика.
        ; Показ задерживается на SettleMs, чтобы к моменту обработки физического события
        ; в списке уже были: его копия из хука (значит, оно прошло выше оверлея),
        ; решение ядра (ROUTE/GEST) и синтетическая замена. Так определяется "судьба".
        if this.Replaying {
            ; во время воспроизведения живой ввод и события ядра отбрасываем
            Critical "On"
            gQueue := []
            Critical "Off"
            if this.BridgeOn
                this.PollBridge()
        } else {
            if this.BridgeOn {
                for ln in this.PollBridge() {
                    pr := StrSplit(ln, "|")
                    t := (pr.Length >= 2 && IsInteger(pr[2])) ? Integer(pr[2]) : A_TickCount
                    this.Pending.Push({t: t, p: 2, core: ln, claim: this.MakeClaim(ln), claimUsed: false})
                    this.Ring.Push({k: "C", t: t, s: ln})
                }
            }
            if (gQueue.Length > 0) {
                Critical "On"
                batch := gQueue
                gQueue := []
                Critical "Off"
                for ev in batch {
                    d := (ev[1] <= 2) ? this.DecodeHook(ev) : this.DecodeRaw(ev)
                    this.Pending.Push({t: ev[6], p: (ev[1] >= 3) ? 1 : 3, ev: ev, d: d, used: false, claimUsed: false})
                    this.Ring.Push({k: "I", t: ev[6], ev: ev})
                }
            }
            rl := A_TickCount - this.RingSec * 1000
            while (this.Ring.Length > 0 && this.Ring[1].t < rl)
                this.Ring.RemoveAt(1)
        }
        items := this.Pending
        if (items.Length > 1) {
            i := 2
            while (i <= items.Length) {                 ; устойчивая сортировка вставками
                x := items[i]
                j := i - 1
                while (j >= 1 && (items[j].t > x.t || (items[j].t = x.t && items[j].p > x.p))) {
                    items[j + 1] := items[j]
                    j -= 1
                }
                items[j + 1] := x
                i += 1
            }
        }
        cut := flush ? 0x7FFFFFFF : A_TickCount - this.SettleMs
        n := 0
        for it in items {
            if (it.t > cut)
                break
            n += 1
            this.HandleItem(it)
        }
        if (n > 0) {
            loop n
                this.Recent.Push(items[A_Index])
            items.RemoveAt(1, n)
        }
        lim := A_TickCount - 1500
        while (this.Recent.Length > 0 && this.Recent[1].t < lim)
            this.Recent.RemoveAt(1)
        if (this.FileLines.Length > this.FileMax)
            this.FileLines.RemoveAt(1, this.FileLines.Length - this.FileMax)
    }

    static HandleItem(it) {
        if it.HasOwnProp("core") {
            this.HandleCore(it.core)
            return
        }
        ev := it.ev
        fate := ""
        if (ev[1] >= 3)
            fate := this.ComputeFate(it)
        else if (IsObject(it.d) && it.d.synth)
            fate := this.FateObj("ok", "")
        ln := this.HandleEvent(ev, fate)
        if (ln != "") {
            this.AddHist(ln)
            if (this.FileOn && !this.Replaying) {
                this.FileLines.Push(ln)
                this.FileDirty := true
            }
        }
    }

    ; ------------------------------------------------------------------------
    ;  "СУДЬБА" СОБЫТИЯ: дошло ли физическое событие до Windows
    ;  Факты (все независимы от порядка хуков):
    ;   1. Raw Input видит физическое событие всегда.
    ;   2. Если его копии нет среди событий нашего хука - его проглотил хук,
    ;      стоящий выше оверлея (обычно хук MouseMacros).
    ;   3. Если ядро объявило решение (ROUTE/GEST) для этой клавиши - ядро забрало
    ;      её себе (хоткеи ядра зарегистрированы с "*" без "~": физическое событие
    ;      проглатывается всегда, а в систему уходит то, что пошлёт ядро).
    ;   4. Если после этого пришло синтетическое событие той же клавиши - значит,
    ;      вместо физического в систему ушла синтетическая копия.
    ;  Ограничение: хуки, стоящие НИЖЕ оверлея, не видны; "ДОШЛО" значит "дошло до
    ;  хука оверлея и ядро не вмешивалось".
    ; ------------------------------------------------------------------------
    static FateObj(code, who) {
        if (code = "ok")
            return {code: "ok", short: "ДОШЛО", long: "ОС:дошло", who: who}
        if (code = "repl")
            return {code: "repl", short: "ЗАМЕНА", long: "ОС:заменено синтетикой", who: who}
        if (code = "block")
            return {code: "block", short: "ПЕРЕХВ", long: "ОС:НЕ дошло", who: who}
        return {code: "unk", short: "?", long: "ОС:неизвестно", who: who}
    }

    static DecodeHook(ev) {
        kind := ev[1]
        wp := ev[2]
        a := ev[3]
        sc := ev[4]
        fl := ev[5]
        if (kind = 1) {
            info := this.KeyInfo(a, sc | ((fl & 1) << 8))
            return {tok: StrUpper(info.label), state: (wp = 0x101 || wp = 0x105) ? "UP" : "DOWN", synth: ((fl & 0x12) != 0)}
        }
        synth := ((fl & 0x03) != 0)
        if (wp = 0x20A || wp = 0x20E) {
            dl := (a >> 16) & 0xFFFF
            if (dl >= 0x8000)
                dl -= 0x10000
            if (dl = 0)
                return ""
            if (wp = 0x20A)
                id := (dl > 0) ? "WheelUp" : "WheelDown"
            else
                id := (dl > 0) ? "WheelRight" : "WheelLeft"
            return {tok: StrUpper(id), state: "SCROLL", synth: synth}
        }
        if (wp = 0x20B || wp = 0x20C) {
            xb := (a >> 16) & 0xFFFF
            return {tok: (xb = 1) ? "X1" : "X2", state: (wp = 0x20B) ? "DOWN" : "UP", synth: synth}
        }
        m := this.MouseMap.Get(wp, 0)
        if !m
            return ""
        return {tok: StrUpper(m[1]), state: m[2], synth: synth}
    }

    static DecodeRaw(ev) {
        kind := ev[1]
        wp := ev[2]
        a := ev[3]
        sc := ev[4]
        fl := ev[5]
        if (kind = 3) {
            info := this.KeyInfo(a, sc | (fl << 8))
            return {tok: StrUpper(info.label), state: wp ? "UP" : "DOWN", synth: false}
        }
        ids := Map(0x01, ["LMB", "DOWN"], 0x02, ["LMB", "UP"], 0x04, ["RMB", "DOWN"], 0x08, ["RMB", "UP"]
            , 0x10, ["MMB", "DOWN"], 0x20, ["MMB", "UP"], 0x40, ["X1", "DOWN"], 0x80, ["X1", "UP"]
            , 0x100, ["X2", "DOWN"], 0x200, ["X2", "UP"])
        if ids.Has(wp)
            return {tok: ids[wp][1], state: ids[wp][2], synth: false}
        if (a = 0)
            return ""
        if (wp = 0x400)
            id := (a > 0) ? "WheelUp" : "WheelDown"
        else
            id := (a > 0) ? "WheelRight" : "WheelLeft"
        return {tok: StrUpper(id), state: "SCROLL", synth: false}
    }

    ; Решение ядра, которое "забирает" физическую клавишу
    static MakeClaim(line) {
        parts := StrSplit(line, "|")
        if (parts.Length < 4)
            return ""
        k := parts[1]
        if (k = "ROUTE")
            return {tok: StrUpper(this.KeyToken(parts[3])), kind: parts[4], spec: this.P(parts, 5), weakOk: !InStr(parts[3], "Gesture"), weak: false, t: 0}
        if (k = "GEST" && (parts[3] = "pend" || parts[3] = "passthru"))
            return {tok: StrUpper(this.KeyToken(parts[4])), kind: "жест " parts[3], spec: "", weakOk: false, weak: false, t: 0}
        return ""
    }

    static ComputeFate(it) {
        d := it.d
        if !IsObject(d)
            return ""
        tok := d.tok
        hookObj := 0
        replObj := 0
        claim := 0
        claimSrc := 0
        for arr in [this.Recent, this.Pending] {
            for o in arr {
                if (ObjPtr(o) = ObjPtr(it))
                    continue
                dt := o.t - it.t
                if o.HasOwnProp("core") {
                    c := o.claim
                    if (!IsObject(claim) && IsObject(c) && c.tok = tok && dt >= -40 && dt <= 150) {
                        claim := c
                        claimSrc := o
                    }
                    continue
                }
                if (o.ev[1] > 2 || !IsObject(o.d))
                    continue
                od := o.d
                if (od.tok != tok || od.state != d.state)
                    continue
                if !od.synth {
                    if (!hookObj && !o.used && dt >= -40 && dt <= 80)
                        hookObj := o
                } else if (!replObj && dt >= -5 && dt <= 250) {
                    replObj := o
                }
            }
        }
        if hookObj
            hookObj.used := true
        ; ядро могло назвать клавишу иначе (физическая "И" -> хоткей F14): ищем решение рядом по времени
        if (!IsObject(claim) && d.state = "DOWN") {
            for arr in [this.Recent, this.Pending] {
                for o in arr {
                    if (!o.HasOwnProp("core") || !IsObject(o.claim) || !o.claim.weakOk || o.claimUsed)
                        continue
                    dt := o.t - it.t
                    if (dt >= -5 && dt <= 30) {
                        claim := o.claim
                        claimSrc := o
                        break
                    }
                }
                if IsObject(claim)
                    break
            }
        }
        if (claimSrc && IsObject(claim))
            claimSrc.claimUsed := true
        isNew := IsObject(claim)
        if (isNew) {
            cc := {tok: claim.tok, kind: claim.kind, spec: claim.spec, weak: (claimSrc && claimSrc.claim.tok != tok), t: it.t}
            claim := cc
            if (d.state = "DOWN")
                this.Claim[tok] := cc
        } else if (d.state != "SCROLL") {
            c0 := this.Claim.Get(tok, "")
            if (IsObject(c0) && it.t - c0.t < 120000)
                claim := c0
        }
        if (d.state = "UP" && this.Claim.Has(tok))
            this.Claim.Delete(tok)

        if IsObject(claim) {
            sp := claim.spec
            if (StrLen(sp) > 22)
                sp := SubStr(sp, 1, 21) "~"
            who := "ядро:" claim.kind . (sp != "" ? " '" sp "'" : "") . (claim.weak ? " ~" : "")
            this.FateRun := 0
            return this.FateObj(replObj ? "repl" : "block", who)
        }
        if hookObj {
            this.FateRun := 0
            return this.FateObj("ok", "")
        }
        ; в хук оверлея не пришло, ядро не объявляло
        this.FateRun += 1
        if (this.FateRun >= 4) {
            if (A_TickCount - this.LastFateRehook > 5000) {
                this.LastFateRehook := A_TickCount
                this.Rehook(true)
                this.PushCore(A_TickCount, "warn", "хук оверлея не видит ввод - переустановлен")
            }
            return this.FateObj("unk", "хук оверлея, возможно, снят системой")
        }
        return this.FateObj(replObj ? "repl" : "block", "выше хука оверлея" . (replObj ? "" : " (кто - неизвестно)"))
    }

    ; Перезаписывает файл целиком последними N строками (через временный файл)
    static FlushFile() {
        this.FileDirty := false
        this.LastFlush := A_TickCount
        text := ""
        for ln in this.FileLines
            text .= ln "`n"
        try {
            tmp := this.FilePath ".tmp"
            f := FileOpen(tmp, "w", "UTF-8-RAW")
            f.Write(text)
            f.Close()
            FileMove(tmp, this.FilePath, 1)
        } catch {
            this.FileDirty := true
        }
    }

    static HandleEvent(ev, fate := "") {
        kind := ev[1]
        wp := ev[2]
        a := ev[3]
        sc := ev[4]
        fl := ev[5]
        tick := ev[6]
        if (kind = 3) {
            info := this.KeyInfo(a, sc | (fl << 8))
            return this.Dispatch("KEY", info.id, info.label, info.mod, info.vk, false, wp ? "UP" : "DOWN", tick, fate)
        }
        if (kind = 4) {
            ids := Map(0x01, ["LMB", "DOWN"], 0x02, ["LMB", "UP"], 0x04, ["RMB", "DOWN"], 0x08, ["RMB", "UP"]
                , 0x10, ["MMB", "DOWN"], 0x20, ["MMB", "UP"], 0x40, ["X1", "DOWN"], 0x80, ["X1", "UP"]
                , 0x100, ["X2", "DOWN"], 0x200, ["X2", "UP"])
            if ids.Has(wp) {
                m := ids[wp]
                return this.Dispatch("MOUSE", m[1], m[1], "", 0, false, m[2], tick, fate)
            }
            if (a = 0)
                return ""
            if (wp = 0x400)
                id := (a > 0) ? "WheelUp" : "WheelDown"
            else
                id := (a > 0) ? "WheelRight" : "WheelLeft"
            return this.Dispatch("MOUSE", id, id, "", 0, false, "SCROLL", tick, fate)
        }
        if (kind = 1) {
            ; KBDLLHOOKSTRUCT.flags: 0x01 extended, 0x02 lower-IL injected, 0x10 injected
            info := this.KeyInfo(a, sc | ((fl & 1) << 8))
            synth := ((fl & 0x12) != 0)
            if (this.RawOk && !synth)
                return ""                                ; физику берём из Raw Input
            state := (wp = 0x101 || wp = 0x105) ? "UP" : "DOWN"
            return this.Dispatch("KEY", info.id, info.label, info.mod, info.vk, synth, state, tick, fate)
        }
        ; MSLLHOOKSTRUCT.flags: 0x01 injected, 0x02 lower-IL injected
        synth := ((fl & 0x03) != 0)
        if (this.RawOk && !synth)
            return ""
        id := ""
        state := ""
        if (wp = 0x20A || wp = 0x20E) {
            d := (a >> 16) & 0xFFFF
            if (d >= 0x8000)
                d -= 0x10000
            if (d = 0)
                return ""
            if (wp = 0x20A)
                id := (d > 0) ? "WheelUp" : "WheelDown"
            else
                id := (d > 0) ? "WheelRight" : "WheelLeft"
            state := "SCROLL"
        } else if (wp = 0x20B || wp = 0x20C) {
            xb := (a >> 16) & 0xFFFF
            id := (xb = 1) ? "X1" : "X2"
            state := (wp = 0x20B) ? "DOWN" : "UP"
        } else {
            m := this.MouseMap.Get(wp, 0)
            if !m
                return ""
            id := m[1]
            state := m[2]
        }
        return this.Dispatch("MOUSE", id, id, "", 0, synth, state, tick, fate)
    }

    ; Возвращает строку для файлового лога (или "")
    static Dispatch(type, id, label, mod, vk, synth, state, tick, fate := "") {
        tag := synth ? "SYNTH" : "PHYS"
        now := A_TickCount
        hid := id "|" tag                            ; PHYS и SYNTH одной кнопки - разные пилюли
        if (!synth && state = "DOWN")
            this.PhysDown[StrUpper(label)] := tick

        ; причина (из событий ядра) и пометки
        cause := ""
        if synth {
            cs := this.FindCause(tick)
            if cs
                cause := cs.label
        }
        note := ""
        if (vk = 0xFF)
            note := "vkFF"
        if (state = "UP" && !this.Held.Has(hid))
            note .= (note != "" ? "," : "") "dup-UP"
        if (IsObject(fate) && fate.who != "")
            note .= (note != "" ? " " : "") . fate.who

        line := A_YYYY "-" A_MM "-" A_DD " " this.TimeStr(tick) " | " type " | " label " | " tag " | " state
            . (IsObject(fate) ? " | " . fate.long : "")
            . (cause != "" ? " | <- " cause : "") . (note != "" ? " | " note : "")
        f := this.Filter
        if ((f = "PHYS" && synth) || (f = "SYNTH" && !synth))
            return line

        if (state = "UP") {
            if this.Held.Has(hid)
                this.Held.Delete(hid)
            this.ReleaseItem(hid, now)
            if (this.LogMode = "EVENTS")
                this.PushLog(tick, type, label, tag, state, cause, note, fate)
        } else {
            pre := 0
            if (state = "DOWN") {
                if this.Held.Has(hid)
                    return line                      ; автоповтор клавиши - игнорируем
                pre := this.Prefix(mod, tag)
                this.Held[hid] := {tag: tag, mod: mod}
                this.AddItem(hid, label, tag, mod, vk, now, fate)
            } else {
                pre := this.Prefix("", tag)
                this.ScrollItem(id, label, tag, now)
            }
            if (this.LogMode = "EVENTS") {
                this.PushLog(tick, type, label, tag, state, cause, note, fate)
            } else {
                name := label
                if (pre.names.Length) {
                    j := ""
                    for n in pre.names
                        j .= n "+"
                    name := j . label
                }
                this.PushLog(tick, type, name, pre.mixed ? "MIX" : tag, state, cause, note, fate)
            }
        }
        this.KeysDirty := true
        this.LogDirty := true
        return line
    }

    ; Какие модификаторы сейчас зажаты (кроме собственной группы нажатой клавиши)
    static Prefix(selfMod, tag) {
        names := []
        mixed := false
        for grp in ["Ctrl", "Alt", "Shift", "Win"] {
            if (grp = selfMod)
                continue
            found := false
            for hid, h in this.Held {
                if (h.mod = grp) {
                    found := true
                    if (h.tag != tag)
                        mixed := true
                }
            }
            if found
                names.Push(grp)
        }
        return {names: names, mixed: mixed}
    }

    static AddItem(id, label, tag, mod, vk, now, fate := "") {
        for i, it in this.Items {
            if (it.id = id) {
                this.Items.RemoveAt(i)
                break
            }
        }
        item := {id: id, label: label, tag: tag, mod: mod, vk: vk, tDown: now, tUp: 0, count: 1, warn: false, warned: false, heldMs: 0, fate: fate}
        if (this.ProbeOn && (tag = "SYNTH" || tag = "MIX"))
            this.LastSynth := A_TickCount
        if (mod != "") {
            pos := this.Items.Length + 1
            for i, it in this.Items {
                if (it.mod = "") {
                    pos := i
                    break
                }
            }
            this.Items.InsertAt(pos, item)
        } else {
            this.Items.Push(item)
        }
        if (this.Items.Length > 14)
            this.Items.RemoveAt(1)
    }

    static ReleaseItem(id, now) {
        for it in this.Items {
            if (it.id = id && it.tUp = 0) {
                it.tUp := now
                break
            }
        }
    }

    ; Колесо: серия прокруток склеивается в одну пилюлю с счётчиком
    static ScrollItem(id, label, tag, now) {
        for i, it in this.Items {
            if (it.id = id) {
                if (it.tUp != 0 && now - it.tUp < this.HoldMs) {
                    it.count += 1
                    it.tUp := now
                    it.tag := tag
                    return
                }
                this.Items.RemoveAt(i)
                break
            }
        }
        this.Items.Push({id: id, label: label, tag: tag, mod: "", vk: 0, tDown: now, tUp: now, count: 1, warn: false, warned: false, heldMs: 0})
    }

    static PushLog(tick, type, name, tag, state, cause := "", note := "", fate := "") {
        if (state = "SCROLL" && this.LogEntries.Length) {
            e := this.LogEntries[1]
            if (e.state = "SCROLL" && e.raw = name && e.tag = tag && tick - e.tick < 600) {
                e.count += 1
                e.tick := tick
                e.time := this.TimeStr(tick)
                e.name := name " x" e.count
                e.fate := fate
                return
            }
        }
        dt := this.LogEntries.Length ? Max(0, tick - this.LogEntries[1].tick) : 0
        this.LogEntries.InsertAt(1, {kind: "IN", sub: "", text: "", time: this.TimeStr(tick), type: type, name: name, raw: name, tag: tag, state: state, count: 1, tick: tick, dt: dt, cause: cause, note: note, fate: fate})
        while (this.LogEntries.Length > this.LogCount)
            this.LogEntries.Pop()
    }

    ; Имя клавиши по vk/scancode (с кэшем)
    static KeyInfo(vk, sc) {
        key := vk | (sc << 8)
        if this.KeyCache.Has(key)
            return this.KeyCache[key]
        m := this.ModMap.Get(vk, 0)
        if m {
            info := {id: m[1], label: this.ModSide ? m[1] : m[2], mod: m[2], vk: m[3]}
        } else {
            name := ""
            if sc
                name := GetKeyName(Format("vk{:02X}sc{:03X}", vk, sc))
            if (name = "")
                name := GetKeyName(Format("vk{:02X}", vk))
            if (name = "")
                name := Format("VK{:02X}", vk)
            if this.NameFix.Has(name)
                name := this.NameFix[name]
            else if (StrLen(name) = 1)
                name := StrUpper(name)
            info := {id: Format("{:02X}.{}", vk, sc >> 8), label: name, mod: "", vk: vk}
        }
        this.KeyCache[key] := info
        return info
    }

    static TimeStr(tick) {
        delta := Max(0, A_TickCount - tick)
        ms := Integer(A_MSec) - delta
        t := A_Now
        back := 0
        while (ms < 0) {
            ms += 1000
            back += 1
        }
        if back
            t := DateAdd(t, -back, "Seconds")
        return FormatTime(t, "HH:mm:ss") "." Format("{:03d}", ms)
    }

    static PadR(s, n) {
        if (StrLen(s) > n)
            s := SubStr(s, 1, n - 1) "~"
        while (StrLen(s) < n)
            s .= " "
        return s
    }

    ; ========================================================================
    ;  ЗАЛИПАНИЯ, СОСТОЯНИЕ ЯДРА, СНИМОК
    ; ========================================================================
    ; Синтетическая клавиша держится дольше StuckWarnMs. Если ядро не объявило
    ; причину (макрос/hold/passthrough) - это подозрение на залипание.
    static CheckSynthStuck(now) {
        ; чистим старые причины
        keep := []
        for cs in this.Causes {
            if ((cs.t1 != 0 && now - cs.t1 > 60000) || (cs.t1 = 0 && now - cs.t0 > 600000))
                continue
            keep.Push(cs)
        }
        this.Causes := keep
        if (this.StuckWarnMs <= 0)
            return
        for it in this.Items {
            if (it.tUp != 0 || it.tag != "SYNTH")
                continue
            held := now - it.tDown
            if (held < this.StuckWarnMs)
                continue
            cs := this.FindCause(now)
            it.heldMs := held
            it.warn := !cs
            this.KeysDirty := true
            if (!cs && !it.warned) {
                it.warned := true
                physUp := ""
                if (it.mod != "" && this.RawOk) {
                    anyPhys := false
                    for hid, h in this.Held {
                        if (h.tag = "PHYS" && h.mod = it.mod)
                            anyPhys := true
                    }
                    physUp := anyPhys ? ", физический " it.mod " ещё зажат" : ", физический " it.mod " УЖЕ ОТПУЩЕН (Raw Input)"
                }
                msg := "ЗАЛИПАНИЕ? SYNTH " it.label " зажат " Round(held / 1000, 1) "с, ядро причину не объявляло" physUp
                this.PushCore(now, "warn", msg)
                this.Core.warn := msg
                this.Core.warnTick := now
                this.Anomaly("залипание SYNTH")
            }
        }
    }

    static FlagWords(f) {
        out := ""
        if InStr(f, "P")
            out .= "физ "
        if InStr(f, "S")
            out .= "синт "
        if InStr(f, "R")
            out .= "ждёт-отпуск "
        if InStr(f, "T")
            out .= "passthrough "
        return Trim(out)
    }

    ; Строка "id~key~tick,..." -> "#id key 1.5с  #id2 ..."
    static RunText(run, now) {
        out := ""
        if (run = "")
            return out
        for part in StrSplit(run, ",") {
            f := StrSplit(part, "~")
            if (f.Length < 3 || !IsInteger(f[3]))
                continue
            out .= (out != "" ? "  " : "") "#" f[1] " " f[2] " " Round(Max(0, now - Integer(f[3])) / 1000, 1) "с"
        }
        return out
    }

    static RenderState() {
        p := this.StatePanel
        this.OpK := this.OpBy["State"]
        g := p.G
        sc := this.Scale
        p.Clear()
        pad := 10 * sc
        r := 10 * sc
        now := A_TickCount
        c := this.Core
        fresh := c.alive && (now - c.lastMsg < this.CoreStaleMs)
        Gfx.FillRR(g, 0.5, 0.5, p.W - 1, p.H - 1, r, this.Argb(this.BackColor, 216))
        Gfx.StrokeRR(g, 0.5, 0.5, p.W - 1, p.H - 1, r, this.Argb(this.BorderColor, 255), 1.5, false)
        if this.EditMode
            Gfx.StrokeRR(g, 2.5, 2.5, p.W - 5, p.H - 5, r, this.Argb(this.MixColor, 230), 1.5, true)
        f := this.fLog
        maxCh := Max(10, Floor((p.W - 2 * pad) / this.CharW))
        rows := []
        dim := this.Argb(this.DimColor, 255)
        txtc := this.Argb(this.TextColor, 255)
        warnc := this.Argb(this.WarnColor, 255)
        corec := this.Argb(this.CoreColor, 255)

        ; строка 1 - заголовок
        hdr := "MouseMacros: " (fresh ? "связь есть" : "нет связи")
        if (now < this.ToastUntil)
            hdr .= "   [" this.Toast "]"
        else if this.EditMode
            hdr .= "   [перетащите мышью]"
        rows.Push([hdr, fresh ? txtc : warnc])
        if (this.KeyPollMs > 0) {
            rows.Push([this.SysRow1, txtc])
            rows.Push([this.SysRow2, (this.SysRow2Col = "warn") ? warnc : (this.SysRow2Col = "mix") ? this.Argb(this.MixColor, 255) : dim])
        }

        if fresh {
            rows.Push(["Окно:    " . (c.exe != "" ? c.exe : "-") . (c.cls != "" ? "  [" c.cls "]" : ""), txtc])
            rows.Push(["Профиль: " . (c.prof != "" ? c.prof : "-") . (c.ctx != "" ? "   ctx: " c.ctx : ""), txtc])
            rows.Push(["Слои:    " (c.layers != "" ? c.layers : "-") "   Жест: " (c.gest != "" ? c.gest : "-"), txtc])
            ms := ""
            if (c.mouse != "") {
                for part in StrSplit(c.mouse, ",") {
                    kv := StrSplit(part, ":")
                    if (kv.Length >= 2)
                        ms .= (ms != "" ? "  " : "") kv[1] "[" this.FlagWords(kv[2]) "]"
                }
            }
            rows.Push(["Мышь:    " (ms != "" ? ms : "-"), (InStr(c.mouse, "P") && !InStr(c.mouse, "S") && !InStr(c.mouse, "T")) ? this.Argb(this.MixColor, 255) : txtc])
            rows.Push(["Зажато:  " (c.held != "" ? c.held : "-") "   (M макрос, H hold, C клик, T passthrough)", txtc])
            rt := this.RunText(c.run, now)
            rows.Push(["Макросы: " . (rt != "" ? rt : "-") . (c.udp != "" ? "   UDP: " c.udp : ""), rt != "" ? corec : txtc])
            sr := this.StepRow(now)
            rows.Push(["Шаг:     " . (sr.text != "" ? sr.text : "-"), sr.warn ? warnc : (sr.text != "" ? corec : txtc)])
            if (c.safe != "")
                rows.Push(["SAFE ждёт сброса: " c.safe, warnc])
            else if (c.warn != "" && now - c.warnTick < 8000)
                rows.Push([c.warn, warnc])
            else if (c.last != "")
                rows.Push([c.last " (" Round(Max(0, now - c.lastTick) / 1000, 1) "с назад)", dim])
            else
                rows.Push(["", dim])
        } else {
            rows.Push(["Ядро не отвечает (не запущено, мост выключен или порт не совпадает).", dim])
            rows.Push(["UDP 127.0.0.1:" Integer(this.N("BridgePort")) . (this.BridgeErr != "" ? "  ошибка: " this.BridgeErr : ""), dim])
            rows.Push(["В ядре: #Include OverlayBridge.ahk и OverlayBridge.Start()", dim])
        }

        y := pad
        for i, rw in rows {
            if (i > this.StateRows)
                break
            t := rw[1]
            if (StrLen(t) > maxCh)
                t := SubStr(t, 1, maxCh - 1) "~"
            if (i = 1) {
                Gfx.Text(g, "●", pad, y, f, this.Argb(fresh ? this.PhysColor : this.WarnColor, 255))
                Gfx.Text(g, t, pad + this.CharW * 2, y, f, rw[2])
            } else {
                Gfx.Text(g, t, pad, y, f, rw[2])
            }
            y += this.LogLineH
        }
        p.Present()
    }

    ; Снимок: состояние ядра + последние события -> буфер обмена (и файл)
    ; ========================================================================
    ;  РЕАЛЬНОЕ СОСТОЯНИЕ КЛАВИШ В СИСТЕМЕ vs ФИЗИКА (по Raw Input)
    ;  Система (GetAsyncKeyState) считает клавишу зажатой, а физически она
    ;  отпущена и ядро причину не объявляло -> вероятное залипание.
    ; ========================================================================
    static PollSysKeys(now) {
        static groups := [["Ctrl", [0xA2, 0xA3]], ["Shift", [0xA0, 0xA1]], ["Alt", [0xA4, 0xA5]], ["Win", [0x5B, 0x5C]]
            , ["LMB", [1]], ["RMB", [2]], ["MMB", [4]], ["X1", [5]], ["X2", [6]]]
        phys := Map()
        synth := Map()
        for hid, h in this.Held {
            nm := (h.mod != "") ? h.mod : StrSplit(hid, "|")[1]
            if (h.tag = "PHYS")
                phys[nm] := true
            else
                synth[nm] := true
        }
        sysList := ""
        physList := ""
        bad := ""
        macro := ""
        swallow := ""
        warnNow := ""
        cs := this.FindCause(now)
        for g in groups {
            nm := g[1]
            down := false
            for vk in g[2] {
                if (DllCall("GetAsyncKeyState", "Int", vk, "UShort") & 0x8000)
                    down := true
            }
            if down
                sysList .= (sysList != "" ? " " : "") nm
            if phys.Has(nm)
                physList .= (physList != "" ? " " : "") nm
            if (down && !phys.Has(nm)) {
                since := this.Mism.Get(nm, 0)
                if !since {
                    since := now
                    this.Mism[nm] := now
                }
                dur := now - since
                if cs {
                    macro .= (macro != "" ? "; " : "") nm " держит макрос " cs.label
                } else if (dur >= 300) {
                    bad .= (bad != "" ? "; " : "") nm " (" Round(dur / 1000, 1) "с" . (synth.Has(nm) ? ", синтетика" : "") . ")"
                    if (this.MismatchWarnMs > 0 && dur >= this.MismatchWarnMs && !this.MismWarned.Has(nm) && now - this.StartTick > 3000) {
                        warnNow := nm " " Round(dur / 1000, 1)
                        this.MismWarned[nm] := true
                    }
                }
            } else {
                if this.Mism.Has(nm)
                    this.Mism.Delete(nm)
                if this.MismWarned.Has(nm)
                    this.MismWarned.Delete(nm)
                if (!down && phys.Has(nm))
                    swallow .= (swallow != "" ? " " : "") nm
            }
        }
        this.SysRow1 := "Система: " . (sysList != "" ? sysList : "-") . "   Физика: " . (physList != "" ? physList : "-")
        if (bad != "") {
            this.SysRow2 := "!! система держит, физически отпущено: " bad
            this.SysRow2Col := "warn"
        } else if (this.ProbeText != "") {
            this.SysRow2 := this.ProbeText
            this.SysRow2Col := "warn"
        } else if (macro != "") {
            this.SysRow2 := "держит ядро: " macro
            this.SysRow2Col := "mix"
        } else if (swallow != "") {
            this.SysRow2 := "физически зажато, система не видит (перехвачено): " swallow
            this.SysRow2Col := "dim"
        } else {
            this.SysRow2 := "расхождений нет" . (this.ProbeOn ? " (проба окна вкл)" : "")
            this.SysRow2Col := "dim"
        }
        this.StateDirty := true
        if (warnNow != "") {
            msg := "ЗАЛИПАНИЕ? система считает зажатым " warnNow "с, физически отпущено, ядро причину не объявляло"
            this.PushCore(now, "warn", msg)
            this.Core.warn := msg
            this.Core.warnTick := now
            this.Anomaly("система держит " warnNow)
        }
    }

    ; ========================================================================
    ;  ПРОБА СОСТОЯНИЯ МОДИФИКАТОРОВ В ПОТОКЕ АКТИВНОГО ОКНА (опция ProbeWindow)
    ;  Окно хранит СВОЮ таблицу состояния клавиш. Если после синтетического
    ;  аккорда она осталась с "зажатым" Alt/Ctrl/Shift/Win, хотя система и
    ;  физика отпущены, окно ведёт себя странно (Del не работает до нажатия Win).
    ;  Ни GetAsyncKeyState, ни лог ядра этого не видят.
    ;  Меры предосторожности: только после синтетического ввода; только когда
    ;  система не держит ни одного модификатора; подключение к потоку на время
    ;  одного вызова GetKeyboardState (всегда отключается); свои окна пропускаются.
    ; ========================================================================
    static ProbeWindowKeys(now) {
        static groups := [["Shift", [0x10, 0xA0, 0xA1]], ["Ctrl", [0x11, 0xA2, 0xA3]]
            , ["Alt", [0x12, 0xA4, 0xA5]], ["Win", [0x5B, 0x5C]]]
        if (now - this.LastProbe < this.ProbeEveryMs)
            return
        if !(now - this.LastSynth <= this.ProbeWatchMs || this.ProbeMis.Count > 0) {
            if (this.ProbeText != "") {
                this.ProbeText := ""
                this.StateDirty := true
            }
            return
        }
        this.LastProbe := now
        ; если система держит модификатор (легально: пользователь или макрос) - не проверяем
        for g in groups {
            for vk in g[2] {
                if (DllCall("GetAsyncKeyState", "Int", vk, "UShort") & 0x8000)
                    return
            }
        }
        hwnd := DllCall("GetForegroundWindow", "Ptr")
        if !hwnd
            return
        pid := 0
        tid := DllCall("GetWindowThreadProcessId", "Ptr", hwnd, "UInt*", &pid, "UInt")
        if (!tid || pid = ProcessExist())
            return
        exe := ""
        try exe := WinGetProcessName("ahk_id " hwnd)
        myTid := DllCall("GetCurrentThreadId", "UInt")
        buf := Buffer(256, 0)
        if !DllCall("AttachThreadInput", "UInt", myTid, "UInt", tid, "Int", 1, "Int") {
            ; чаще всего окно запущено от администратора
            if (exe != "" && !this.ProbeNoted.Has(exe)) {
                this.ProbeNoted[exe] := true
                this.PushCore(now, "info", "проба окна: нет доступа к потоку " exe " (вероятно, запущен от администратора) - это окно не проверяется")
            }
            return
        }
        got := 0
        try {
            got := DllCall("GetKeyboardState", "Ptr", buf, "Int")
        } finally {
            DllCall("AttachThreadInput", "UInt", myTid, "UInt", tid, "Int", 0, "Int")
        }
        if !got
            return
        bad := ""
        for g in groups {
            nm := g[1]
            wdown := false
            for vk in g[2] {
                if (NumGet(buf, vk, "UChar") & 0x80)
                    wdown := true
            }
            if wdown {
                cnt := this.ProbeMis.Get(nm, 0) + 1
                this.ProbeMis[nm] := cnt
                if (cnt >= this.ProbeConfirm) {
                    bad .= (bad != "" ? " " : "") nm
                    if !this.ProbeWarned.Has(nm) {
                        this.ProbeWarned[nm] := true
                        msg := "ОКНО считает зажатым " nm " (" (exe != "" ? exe : "?") "), система и физика - отпущено. Так ведёт себя «Del не работает, пока не нажмёшь Win»"
                        this.PushCore(now, "warn", msg)
                        this.Core.warn := msg
                        this.Core.warnTick := now
                        this.Anomaly("окно считает зажатым " nm)
                    }
                }
            } else {
                if this.ProbeMis.Has(nm)
                    this.ProbeMis.Delete(nm)
                if this.ProbeWarned.Has(nm)
                    this.ProbeWarned.Delete(nm)
            }
        }
        txt := (bad != "") ? "!! окно " (exe != "" ? exe : "?") " считает зажатым: " bad " (система: отпущено)" : ""
        if (txt != this.ProbeText) {
            this.ProbeText := txt
            this.StateDirty := true
        }
    }

    ; Строка "Шаг:" - на каком шаге сейчас идёт каждый макрос
    static StepRow(now) {
        out := ""
        warn := false
        for id, r in this.Running {
            if (r.cur = "") {
                if (now - r.tick > 1500) {
                    out .= (out != "" ? "   " : "") "#" id " идёт " Round((now - r.tick) / 1000, 1) "с, шагов нет"
                    warn := true
                }
                continue
            }
            idle := now - r.stepTick
            part := "#" id " шаг " r.n ": " r.cur
            if (idle > 1200) {
                part .= "  [нет новых шагов " Round(idle / 1000, 1) "с - ожидание/OCR?]"
                warn := true
            }
            out .= (out != "" ? "   " : "") part
        }
        return {text: out, warn: warn}
    }

    static Anomaly(why) {
        if this.Replaying
            return
        if this.AutoSnap
            this.TakeSnapshot(true)
        if this.AutoDump
            this.DumpRing(true, why)
    }

    static ToastMsg(msg) {
        this.Toast := msg
        this.ToastUntil := A_TickCount + 3500
        this.StateDirty := true
        if !this.StatePanel {
            ToolTip("InputOverlay: " msg)
            SetTimer(() => ToolTip(), -3000)
        }
    }

    ; ========================================================================
    ;  ДАМП (кольцевой буфер в файл) И ВОСПРОИЗВЕДЕНИЕ
    ;  Формат .iolog: строки "I|tick|kind|wParam|данные|scan|flags" (ввод) и
    ;  "C|tick|СТРОКА_ЯДРА"; строки с "#" - комментарии/контекст.
    ; ========================================================================
    static DumpDirPath() {
        return (this.DumpDir != "") ? this.DumpDir : A_ScriptDir "\Dumps"
    }

    static DumpRing(auto := false, why := "") {
        now := A_TickCount
        if auto {
            if (now - this.LastDumpAuto < 10000)
                return
            this.LastDumpAuto := now
        }
        if (this.Ring.Length = 0) {
            if !auto
                this.ToastMsg("дамп пуст (событий за последние " this.RingSec " с не было)")
            return
        }
        c := this.Core
        try {
            dir := this.DumpDirPath()
            DirCreate(dir)
            path := dir "\dump_" A_YYYY A_MM A_DD "_" A_Hour A_Min A_Sec ".iolog"
            txt := "#IOLOG1 " A_YYYY "-" A_MM "-" A_DD " " A_Hour ":" A_Min ":" A_Sec "  причина: " . (why != "" ? why : "вручную") . "  буфер: " this.RingSec "с`n"
            txt .= "#STATE окно=" c.exe " [" c.cls "] профиль=" c.prof " ctx=" c.ctx " слои=" c.layers " жест=" c.gest "`n"
            txt .= "#STATE зажато(ядро)=" c.held " макросы=" this.RunText(c.run, now) " мышь=" c.mouse "`n"
            txt .= "#SYS " this.SysRow1 "  |  " this.SysRow2 "`n"
            pills := ""
            for it in this.Items
                pills .= it.label "(" it.tag . (it.tUp = 0 ? ",зажата" : "") ") "
            txt .= "#PILLS " pills "`n"
            for e in this.Ring {
                if (e.k = "I")
                    txt .= "I|" e.t "|" e.ev[1] "|" e.ev[2] "|" e.ev[3] "|" e.ev[4] "|" e.ev[5] "`n"
                else
                    txt .= "C|" e.t "|" e.s "`n"
            }
            fo := FileOpen(path, "w", "UTF-8")
            fo.Write(txt)
            fo.Close()
            this.LastDump := path
            this.PruneDumps(dir)
            if !auto
                this.ToastMsg("дамп сохранён: " path)
            else
                this.PushCore(now, "dim", "авто-дамп: " path)
        } catch as err {
            if !auto
                this.ToastMsg("не удалось сохранить дамп: " err.Message)
        }
    }

    static PruneDumps(dir) {
        names := ""
        loop files dir "\dump_*.iolog"
            names .= A_LoopFileName "`n"
        names := Sort(Trim(names, "`n"))
        list := StrSplit(names, "`n")
        extra := list.Length - 20
        if (extra > 0 && names != "") {
            loop extra
                try FileDelete(dir "\" list[A_Index])
        }
    }

    static NewestDump() {
        dir := this.DumpDirPath()
        best := ""
        loop files dir "\dump_*.iolog" {
            if (best = "" || A_LoopFileName > best)
                best := A_LoopFileName
        }
        return (best != "") ? dir "\" best : ""
    }

    static PickReplay() {
        if this.Replaying {
            this.StopReplay(true)
            return
        }
        dir := this.DumpDirPath()
        f := FileSelect(3, DirExist(dir) ? dir : A_ScriptDir, "Дамп событий", "Дампы (*.iolog)")
        if (f != "")
            this.StartReplay(f)
    }

    static StartReplay(path := "") {
        global gQueue
        if this.Replaying {
            this.StopReplay(true)
            return
        }
        if (path = "")
            path := this.LastDump
        if (path = "" || !FileExist(path))
            path := this.NewestDump()
        if (path = "") {
            this.ToastMsg("нет сохранённых дампов (Ctrl+Shift+F9 - сохранить)")
            return
        }
        txt := ""
        try txt := FileRead(path, "UTF-8")
        recs := []
        t0 := 0
        t1 := 0
        for ln in StrSplit(txt, "`n", "`r") {
            if (ln = "" || SubStr(ln, 1, 1) = "#")
                continue
            parts := StrSplit(ln, "|", "", 3)
            if (parts.Length < 3 || !IsInteger(parts[2]))
                continue
            t := Integer(parts[2])
            if (recs.Length = 0 || t < t0)
                t0 := t
            if (t > t1)
                t1 := t
            if (parts[1] = "I") {
                f := StrSplit(parts[3], "|")
                if (f.Length < 5)
                    continue
                recs.Push({k: "I", t: t, ev: [Integer(f[1]), Integer(f[2]), Integer(f[3]), Integer(f[4]), Integer(f[5]), t]})
            } else if (parts[1] = "C") {
                recs.Push({k: "C", t: t, s: parts[3]})
            }
        }
        if (recs.Length = 0) {
            this.ToastMsg("в файле нет событий: " path)
            return
        }
        ; чистим состояние и ставим события на будущее время
        Critical "On"
        gQueue := []
        Critical "Off"
        this.Pending := []
        this.Recent := []
        this.Claim := Map()
        this.Causes := []
        this.Running := Map()
        this.PhysDown := Map()
        this.Held := Map()
        this.Items := []
        this.LogEntries := []
        this.FateRun := 0
        base := A_TickCount + 400
        for e in recs {
            nt := base + (e.t - t0)
            if (e.k = "I") {
                ev := e.ev
                ev[6] := nt
                d := (ev[1] <= 2) ? this.DecodeHook(ev) : this.DecodeRaw(ev)
                this.Pending.Push({t: nt, p: (ev[1] >= 3) ? 1 : 3, ev: ev, d: d, used: false, claimUsed: false})
            } else {
                pr := StrSplit(e.s, "|")
                if (pr.Length < 2)
                    continue
                pr[2] := nt
                out := ""
                for x in pr
                    out .= (A_Index > 1 ? "|" : "") x
                this.Pending.Push({t: nt, p: 2, core: out, claim: this.MakeClaim(out), claimUsed: false})
            }
        }
        this.Replaying := true
        this.ReplayEnd := base + (t1 - t0) + 3000
        this.KeysDirty := true
        this.LogDirty := true
        this.StateDirty := true
        this.ToastMsg("воспроизведение: " recs.Length " событий, " Round((t1 - t0) / 1000, 1) " с")
    }

    static StopReplay(byUser := true) {
        this.Replaying := false
        this.Pending := []
        this.Recent := []
        this.Held := Map()
        this.ToastMsg(byUser ? "воспроизведение остановлено" : "воспроизведение завершено")
        this.KeysDirty := true
        this.LogDirty := true
    }

    static TakeSnapshot(auto := false) {
        now := A_TickCount
        if auto {
            if (now - this.LastSnapAuto < 5000 || this.SnapDir = "")
                return
            this.LastSnapAuto := now
        }
        c := this.Core
        fresh := c.alive && (now - c.lastMsg < this.CoreStaleMs)
        t := "InputOverlay snapshot " A_YYYY "-" A_MM "-" A_DD " " A_Hour ":" A_Min ":" A_Sec "`n"
        t .= "фильтр=" this.Filter "  режим лога=" this.LogMode "`n"
        t .= "ядро: " (fresh ? "на связи" : "НЕТ СВЯЗИ") "  pid=" c.pid "`n"
        t .= "  окно: " c.exe " [" c.cls "]`n"
        t .= "  профиль: " c.prof "  ctx: " c.ctx "`n"
        t .= "  слои: " c.layers "  жест: " c.gest "`n"
        t .= "  мышь: " c.mouse "`n"
        t .= "  зажато: " c.held "`n"
        t .= "  макросы: " this.RunText(c.run, now) "  udp: " c.udp "`n"
        if (c.safe != "")
            t .= "  SAFE: " c.safe "`n"
        if (c.warn != "")
            t .= "  последнее предупреждение: " c.warn "`n"
        t .= "пилюли сейчас: "
        for it in this.Items
            t .= it.label "(" it.tag . (it.tUp = 0 ? ",зажата" : "") . ") "
        t .= "`nсистема: " this.SysRow1 "  |  " this.SysRow2 "`n"
        t .= "`n--- события (старые сверху) ---`n"
        for ln in this.Hist
            t .= ln "`n"
        if !auto
            A_Clipboard := t
        saved := ""
        if (this.SnapDir != "") {
            try {
                DirCreate(this.SnapDir)
                path := this.SnapDir "\snapshot_" A_YYYY A_MM A_DD "_" A_Hour A_Min A_Sec ".txt"
                fo := FileOpen(path, "w", "UTF-8")
                fo.Write(t)
                fo.Close()
                saved := " + файл"
            }
        }
        if !auto {
            this.Toast := "снимок скопирован" saved " (" this.Hist.Length ")"
            this.ToastUntil := now + 2500
            this.StateDirty := true
            if !this.StatePanel {
                ToolTip("InputOverlay: " this.Toast)
                SetTimer(() => ToolTip(), -2000)
            }
        }
    }

    ; ========================================================================
    ;  ТАЙМЕР: очередь -> состояние -> рендер
    ; ========================================================================
    static Tick() {
        try {
            this.ProcessQueue()
            now := A_TickCount
            if (this.Replaying && now > this.ReplayEnd && this.Pending.Length = 0)
                this.StopReplay(false)
            if (this.FileOn && this.FileDirty && now - this.LastFlush >= 1000)
                this.FlushFile()
            iv := (now < this.BurstUntil) ? 400 : this.RehookMs
            if (iv > 0 && now - this.LastRehook >= iv)
                this.Rehook()
            if (now - this.LastStuckWarn > 300) {
                this.LastStuckWarn := now
                this.CheckSynthStuck(now)
            }

            if (this.KeyPollMs > 0 && !this.Replaying && now - this.LastKeyPoll >= this.KeyPollMs) {
                this.LastKeyPoll := now
                this.PollSysKeys(now)
            }

            ; ОПЦИОНАЛЬНАЯ проба состояния клавиш в потоке активного окна (ProbeWindow=1).
            ; Любая ошибка пробы только выключает пробу, оверлей продолжает работать.
            if (this.ProbeOn && !this.Replaying) {
                try {
                    this.ProbeWindowKeys(now)
                } catch as pe {
                    this.ProbeOn := false
                    this.ProbeText := ""
                    this.PushCore(now, "warn", "проба окна отключена из-за ошибки: " pe.Message)
                }
            }

            ; удаляем полностью угасшие пилюли
            alive := []
            changed := false
            for it in this.Items {
                if (it.tUp != 0 && now - it.tUp > this.HoldMs + this.FadeMs)
                    changed := true
                else
                    alive.Push(it)
            }
            if changed {
                this.Items := alive
                this.KeysDirty := true
            }

            ; пропущенное отпускание клавиши: сверяемся с реальным состоянием
            if (this.StuckCheck && !this.Replaying && now - this.LastStuck > 300) {
                this.LastStuck := now
                for it in this.Items {
                    if (it.tUp = 0 && it.vk && now - it.tDown > 800) {
                        if !(DllCall("GetAsyncKeyState", "Int", it.vk, "UShort") & 0x8000) {
                            it.tUp := now
                            if this.Held.Has(it.id)
                                this.Held.Delete(it.id)
                            this.KeysDirty := true
                        }
                    }
                }
            }

            if !this.Visible
                return

            ; другие topmost-окна могут перекрыть оверлей - поднимаем раз в 2 секунды
            if (now - this.LastTop > 2000) {
                this.LastTop := now
                for p in this.Panels
                    p.Top()
            }

            if (this.KeysPanel && (this.KeysDirty || this.Items.Length > 0 || this.EditMode)) {
                this.RenderKeys()
                this.KeysDirty := false
            }
            if (this.LogPanel && (this.LogDirty || this.EditMode)) {
                this.RenderLog()
                this.LogDirty := false
            }
            if (this.StatePanel && (this.StateDirty || this.EditMode || now - this.LastStateRender > 250)) {
                this.RenderState()
                this.StateDirty := false
                this.LastStateRender := now
            }
        } catch as e {
            SetTimer(this.TickCb, 0)
            MsgBox("InputOverlay: ошибка в рендере`n`n" e.Message "`nСтрока: " e.Line "`nФайл: " e.File, "InputOverlay", "Iconx")
            ExitApp
        }
    }

    ; ========================================================================
    ;  РЕНДЕР
    ; ========================================================================
    static Argb(rgb, a) {
        a := Integer(Max(0, Min(255, a * this.OpK)))
        return (a << 24) | (rgb & 0xFFFFFF)
    }

    static TagColor(tag) {
        if (tag = "SYNTH")
            return this.SynthColor
        if (tag = "MIX")
            return this.MixColor
        return this.PhysColor
    }

    static ItemAlpha(it, now) {
        a := 1.0
        if it.tUp {
            dt := now - it.tUp - this.HoldMs
            if (dt > 0)
                a := 1 - dt / this.FadeMs
        }
        fin := Min(1, 0.35 + (now - it.tDown) / 120)
        return Max(0, a) * fin
    }

    static RenderKeys() {
        p := this.KeysPanel
        this.OpK := this.OpBy["Keys"]
        g := p.G
        sc := this.Scale
        p.Clear()
        now := A_TickCount
        list := this.Items
        if this.EditMode {
            Gfx.FillRR(g, 0.5, 0.5, p.W - 1, p.H - 1, 10 * sc, this.Argb(this.MixColor, 40))
            Gfx.StrokeRR(g, 1.5, 1.5, p.W - 3, p.H - 3, 10 * sc, this.Argb(this.MixColor, 230), 1.5, true)
            Gfx.Text(g, "КЛАВИШИ - перетащите мышью", 8 * sc, p.H - this.LogLineH - 2 * sc, this.fLog, this.Argb(this.DimColor, 255))
            if (list.Length = 0)
                list := this.Demo
        }
        pad := 6 * sc
        padX := 14 * sc
        padY := this.PillPadY
        ph := this.PillH
        rr := 10 * sc
        sepW := 24 * sc
        rowStep := ph + 8 * sc
        fK := this.fKeys
        fT := this.fTag
        plusW := Gfx.Width(g, "+", fK)
        x := pad
        y := pad
        first := true
        for it in list {
            a := this.ItemAlpha(it, now)
            if (a <= 0.01)
                continue
            lbl := it.label . (it.count > 1 ? " x" . it.count : "")
            if (it.tUp = 0 && it.HasProp("heldMs") && it.heldMs > 0)
                lbl .= " " . Round(it.heldMs / 1000, 1) . "s"
            tw := Gfx.Width(g, lbl, fK)
            tg := ""
            if (this.PillTag = 2 || (this.PillTag = 1 && it.tag != "PHYS"))
                tg := it.tag
            tgw := (tg != "") ? Gfx.Width(g, tg, fT) + 8 * sc : 0
            fg := ""
            if (it.HasProp("fate") && IsObject(it.fate) && it.fate.code != "ok")
                fg := it.fate.short
            fgw := (fg != "") ? Gfx.Width(g, fg, fT) + 8 * sc : 0
            pw := tw + 2 * padX + tgw + fgw
            if (!first && x + sepW + pw > p.W - pad) {
                x := pad
                y += rowStep
                first := true
            }
            if (y + ph > p.H)
                break
            if !first {
                Gfx.Text(g, "+", x + (sepW - plusW) / 2, y + padY, fK, this.Argb(this.DimColor, 255 * a))
                x += sepW
            }
            col := (it.HasProp("warn") && it.warn) ? this.WarnColor : this.TagColor(it.tag)
            Gfx.FillRR(g, x, y, pw, ph, rr, this.Argb(this.BackColor, 235 * a))
            if (it.tUp = 0)
                Gfx.FillRR(g, x, y, pw, ph, rr, this.Argb(col, 60 * a))
            Gfx.StrokeRR(g, x + 1, y + 1, pw - 2, ph - 2, rr, this.Argb(col, 255 * a), 2 * sc, false)
            Gfx.Text(g, lbl, x + padX, y + padY, fK, this.Argb(this.TextColor, 255 * a))
            if (tg != "")
                Gfx.Text(g, tg, x + padX + tw + 6 * sc, y + (ph - this.TagH) / 2, fT, this.Argb(col, 255 * a))
            if (fg != "") {
                fcol := (it.fate.code = "repl") ? this.MixColor : (it.fate.code = "block") ? this.WarnColor : this.DimColor
                Gfx.Text(g, fg, x + padX + tw + 6 * sc + tgw, y + (ph - this.TagH) / 2, fT, this.Argb(fcol, 255 * a))
            }
            x += pw
            first := false
        }
        p.Present()
    }

    static RenderLog() {
        p := this.LogPanel
        this.OpK := this.OpBy["Log"]
        g := p.G
        sc := this.Scale
        p.Clear()
        pad := 10 * sc
        r := 10 * sc
        Gfx.FillRR(g, 0.5, 0.5, p.W - 1, p.H - 1, r, this.Argb(this.BackColor, 216))
        Gfx.StrokeRR(g, 0.5, 0.5, p.W - 1, p.H - 1, r, this.Argb(this.BorderColor, 255), 1.5, false)
        if this.EditMode
            Gfx.StrokeRR(g, 2.5, 2.5, p.W - 5, p.H - 5, r, this.Argb(this.MixColor, 230), 1.5, true)
        f := this.fLog
        y := pad
        hdr := "Лог | фильтр: " . this.Filter . " | режим: " . this.LogMode . (this.EditMode ? "   [перетащите мышью]" : "") . (this.Replaying ? "   [REPLAY]" : "")
        Gfx.Text(g, hdr, pad, y, f, this.Argb(this.DimColor, 255))
        y += this.LogLineH
        for i, e in this.LogEntries {
            if (y + this.LogLineH > p.H - pad + 2)
                break
            fade := 1 - 0.5 * (i - 1) / Max(1, this.LogCount - 1)
            if (e.kind = "CORE") {
                if (e.sub = "warn")
                    ccol := this.WarnColor
                else if (e.sub = "gest")
                    ccol := this.MixColor
                else if (e.sub = "dim")
                    ccol := this.DimColor
                else
                    ccol := this.CoreColor
                Gfx.Text(g, e.time . " | " . this.PadR("CORE", 5) . " | ", pad, y, f, this.Argb(this.TextColor, 255 * fade))
                ct := e.text
                maxc := Max(10, this.LogChars - 23)
                if (StrLen(ct) > maxc)
                    ct := SubStr(ct, 1, maxc - 1) . "~"
                Gfx.Text(g, ct, pad + this.CharW * 23, y, f, this.Argb(ccol, 255 * fade))
                y += this.LogLineH
                continue
            }
            pre := e.time . " | " . this.PadR(e.type, 5) . " | " . this.PadR(e.name, this.NameChars) . " | "
            tagCol := StrLen(pre)
            line := pre . "      | " . this.PadR(e.state, 6)
            Gfx.Text(g, line, pad, y, f, this.Argb(this.TextColor, 255 * fade))
            Gfx.Text(g, e.tag, pad + this.CharW * tagCol, y, f, this.Argb(this.TagColor(e.tag), 255 * fade))
            x0 := pad + this.CharW * (StrLen(line) + 1)
            if this.ShowFate {
                if (e.HasProp("fate") && IsObject(e.fate)) {
                    fc := e.fate.code
                    fcol := (fc = "ok") ? this.OkColor : (fc = "repl") ? this.MixColor : (fc = "block") ? this.WarnColor : this.DimColor
                    Gfx.Text(g, e.fate.short, x0, y, f, this.Argb(fcol, 255 * fade))
                }
                x0 += this.CharW * 8
            }
            if this.ShowDelta {
                dts := ""
                if (e.dt < 1000)
                    dts := "+" . e.dt . "ms"
                else if (e.dt < 10000)
                    dts := "+" . Round(e.dt / 1000, 1) . "s"
                Gfx.Text(g, dts, x0, y, f, this.Argb(this.DimColor, 255 * fade))
                x0 += this.CharW * 8
            }
            if this.ShowCause {
                if (e.cause != "") {
                    Gfx.Text(g, "<- " . e.cause, x0, y, f, this.Argb(this.CoreColor, 255 * fade))
                    x0 += this.CharW * (StrLen(e.cause) + 4)
                }
                if (e.note != "")
                    Gfx.Text(g, e.note, x0, y, f, this.Argb(this.WarnColor, 255 * fade))
            }
            y += this.LogLineH
        }
        p.Present()
    }
}

; ============================================================================
;  ЗАПУСК
; ============================================================================
InputOverlay.Start()
