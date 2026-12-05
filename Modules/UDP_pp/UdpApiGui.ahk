; ============================================================================
;  UdpApiGui.ahk — GUI управления клиентами и настройками сервера
; ============================================================================
class UdpApiGui {
    static GuiActive := false
    static SrvActive := false
    static SelectedIdx := 0
    static GuiObj := 0
    static LvObj := 0
    static StateLabel := 0
    static ChkAlwaysOnTop := 0
    static EdName := 0
    static EdToken := 0
    static EdPort := 0
    static EdPriority := 0
    static EdQuota := 0
    static EdRateLimit := 0
    static EdRateBurst := 0
    static EdTimeout := 0
    static EdCacheScreens := 0
    static EdDir := 0
    static EdDirCache := 0
    static EdDirLog := 0
    static LbBlocked := 0
    static EdBlockedNew := 0
    static BtnBlockedAdd := 0
    static BtnBlockedDel := 0
    static BlockedKeysList := []
    static ChkOverride := 0
    static ChkPerms := Map()
    static PermCatDDL := 0
    static PermCatCtrls := Map()
    static PermCatNames := []
    static Presets := Map()
    static BuiltInPresetNames := Map()
    static CustomPresetsFile := A_ScriptDir "\UdpApiCustomPresets.ini"
    static SrvCtrls := Map()
    static _CtxRuleResult := ""

    static EdScrWidth := 0
    static DdlScrWidthUnit := 0
    static EdScrHeight := 0
    static DdlScrHeightUnit := 0
    static DdlContextMode := 0
    static LvContextRules := 0

    static FormDirty := false
    static _LoadingForm := false
    static _SuppressReload := false
    static FilterText := ""
    static EdFilterName := 0
    static RowMap := []
    static SortColumn := 1
    static SortDesc := false
    static BtnExportClient := 0
    static BtnImportClient := 0
    static BtnViewLogs := 0
    static _PresetPickResult := ""
    static _LogViewerFiles := []
    static _LogViewerCurrentPath := ""
    static FormCtrls := []

    static LIST_X := 10
    static LIST_Y := 160
    static LIST_W := 280
    static TAB_X := 310
    static TAB_Y := 160
    static TAB_W := 620
    static CONTENT_H := 400
    static BOTTOM_RESERVED := 112
    static WIN_W := 960
    static WIN_H := 700
    static TabObj := 0
    static BtnListAdd := 0
    static BtnListDel := 0
    static BtnListDup := 0
    static BtnClientSave := 0
    static BtnGenToken := 0
    static TxtPresetLabel := 0
    static DdlPreset := 0
    static BtnApplyPreset := 0
    static BtnSavePreset := 0
    static BtnDeletePreset := 0

    static InitPresets() {
        if (UdpApiGui.Presets.Count > 0)
            return
        UdpApiGui.Presets["Наблюдатель"] := {
            permissions: ["get_context", "get_cursor_pos", "screenshot", "read_folders", "read_client_bindings", "read_main_bindings"],
            priority: 10,
            priority_quota: 5,
            allow_override_user: false
        }
        UdpApiGui.Presets["Помощник"] := {
            permissions: ["get_context", "get_cursor_pos", "screenshot", "read_folders", "read_client_bindings", "read_main_bindings", "exec_client_key", "mouse_move", "mouse_click"],
            priority: 50,
            priority_quota: 15,
            allow_override_user: false
        }
        UdpApiGui.Presets["Компаньон"] := {
            permissions: ["get_context", "get_cursor_pos", "screenshot", "read_folders", "write_folders", "read_client_bindings", "write_client_bindings", "read_main_bindings", "exec_client_key", "exec_main_key", "exec_raw_macro", "exec_mmf", "mouse_move", "mouse_click", "mouse_drag", "filerun_admin", "interact_admin_windows", "system_commands", "allow_override_user"],
            priority: 100,
            priority_quota: 30,
            allow_override_user: true
        }
        UdpApiGui.Presets["Администратор GUI"] := {
            permissions: ["list_clients", "read_logs", "read_security_logs", "get_context", "get_processes", "get_services", "get_system_info"],
            priority: 100,
            priority_quota: 50,
            allow_override_user: false
        }
        UdpApiGui.Presets["Наблюдатель системы"] := {
            permissions: ["get_context", "get_cursor_pos", "get_processes", "get_services", "get_system_info"],
            priority: 10,
            priority_quota: 5,
            allow_override_user: false
        }
        UdpApiGui.BuiltInPresetNames := Map()
        for name, _ in UdpApiGui.Presets
            UdpApiGui.BuiltInPresetNames[name] := true
        UdpApiGui._LoadCustomPresets()
    }

    static AddTrayItem() {
        UdpApiGui.InitPresets()
        try A_TrayMenu.Add("Управление клиентами (UDP)", (*) => UdpApiGui.Show())
    }

    static Show() {
        if UdpApiGui.GuiActive {
            try {
                UdpApiGui.GuiObj.Restore()
                UdpApiGui.GuiObj.Show()
            }
            return
        }
        UdpApiGui.InitPresets()
        UdpApiGui.GuiActive := true
        UdpApiGui.SelectedIdx := 0
        UdpApiGui.ChkPerms := Map()
        g := Gui("+Resize +MinimizeBox +MaximizeBox", "UDP API: Редактор клиентов")
        g.Opt("+MinSize" UdpApiGui.WIN_W "x" UdpApiGui.WIN_H)
        g.SetFont("s10", "Segoe UI")
        UdpApiGui.GuiObj := g
        stateText := UdpApiGui._StateText()
        UdpApiGui.StateLabel := g.Add("Text", "x10 y12 w560", stateText)
        initOnTop := false
        try initOnTop := UdpApiServerSettings.GetBool("GuiAlwaysOnTop", false)
        UdpApiGui.ChkAlwaysOnTop := g.Add("CheckBox", "x" (UdpApiGui.WIN_W-300) " y14 w280", "Поверх остальных окон")
        UdpApiGui.ChkAlwaysOnTop.Value := initOnTop ? 1 : 0
        if initOnTop
            g.Opt("+AlwaysOnTop")
        UdpApiGui.ChkAlwaysOnTop.OnEvent("Click", (*) => UdpApiGui._OnAlwaysOnTopChange())

        btnUnlock := g.Add("Button", "x10 y42 w136 h30", "Разблокировать")
        btnGen := g.Add("Button", "x154 y42 w172 h30", "Сгенерировать ключ")
        btnSettings := g.Add("Button", "x334 y42 w166 h30", "Настройки сервера")
        btnRefresh := g.Add("Button", "x508 y42 w110 h30", "Обновить")

        listX := UdpApiGui.LIST_X
        listY := UdpApiGui.LIST_Y
        listW := UdpApiGui.LIST_W
        listH := UdpApiGui.CONTENT_H
        tabX := UdpApiGui.TAB_X
        tabY := UdpApiGui.TAB_Y
        tabW := UdpApiGui.TAB_W
        tabH := UdpApiGui.CONTENT_H

        ; --- Поиск по списку клиентов ---
        filterY := listY - 56
        g.Add("Text", "x" listX " y" filterY+3 " w40", "Поиск:")
        UdpApiGui.EdFilterName := g.Add("Edit", "x" listX+42 " y" filterY " w" listW-42 " h24")
        UdpApiGui.EdFilterName.OnEvent("Change", (*) => UdpApiGui._OnFilterChange())

        g.Add("Text", "x" listX " y" listY-20 " w280", "Список клиентов:")
        g.Add("Text", "x" tabX " y" tabY-20 " w250", "Параметры клиента:")
        lv := g.Add("ListView", "x" listX " y" listY " w" listW " h" listH, ["Имя", "Порт", "Приоритет", "Онлайн"])
        lv.ModifyCol(1, 120)
        lv.ModifyCol(2, 52)
        lv.ModifyCol(3, 60)
        lv.ModifyCol(4, 44)
        UdpApiGui.LvObj := lv
        btnRowY := listY + listH + 12
        btnAdd := g.Add("Button", "x" listX " y" btnRowY " w88 h30", "Добавить")
        btnDel := g.Add("Button", "x" listX+94 " y" btnRowY " w88 h30", "Удалить")
        btnDup := g.Add("Button", "x" listX+188 " y" btnRowY " w88 h30", "Копия")
        UdpApiGui.BtnListAdd := btnAdd
        UdpApiGui.BtnListDel := btnDel
        UdpApiGui.BtnListDup := btnDup

        tab := g.Add("Tab3", "x" tabX " y" tabY " w" tabW " h" tabH, ["Общее", "Лимиты", "Права", "Пути", "Контексты"])
        UdpApiGui.TabObj := tab
        cx := tabX + 10
        cw := tabW - 20
        colGap := 14
        colW := (cw - colGap) // 2
        labelW := 150
        col1X := cx
        col2X := cx + colW + colGap

        ; ================= Вкладка "Общее" =================
        tab.UseTab(1)
        ty := tabY + 40
        g.Add("Text", "x" cx " y" ty+3 " w" labelW, "Имя клиента:")
        UdpApiGui.EdName := g.Add("Edit", "x" cx+labelW " y" ty " w" cw-labelW " h24")
        ty += 34
        g.Add("Text", "x" cx " y" ty+3 " w" labelW, "Токен:")
        UdpApiGui.EdToken := g.Add("Edit", "x" cx+labelW " y" ty " w" cw-labelW " h24")
        ty += 34
        g.Add("Text", "x" col1X " y" ty+3 " w" labelW, "Порт:")
        UdpApiGui.EdPort := g.Add("Edit", "x" col1X+labelW " y" ty " w100 h24")
        ty += 38
        UdpApiGui.ChkOverride := g.Add("CheckBox", "x" cx " y" ty " w" cw, "Разрешить работать поверх пользователя")

        ; ================= Вкладка "Лимиты" =================
        tab.UseTab(2)
        ty := tabY + 40
        g.Add("Text", "x" col1X " y" ty+3 " w" labelW, "Приоритет:")
        UdpApiGui.EdPriority := g.Add("Edit", "x" col1X+labelW " y" ty " w90 h24")
        g.Add("Text", "x" col2X " y" ty+3 " w" labelW, "Квота %:")
        UdpApiGui.EdQuota := g.Add("Edit", "x" col2X+labelW " y" ty " w90 h24")
        ty += 32
        g.Add("Text", "x" col1X " y" ty+3 " w" labelW, "Rate limit /сек:")
        UdpApiGui.EdRateLimit := g.Add("Edit", "x" col1X+labelW " y" ty " w90 h24")
        g.Add("Text", "x" col2X " y" ty+3 " w" labelW, "Rate burst:")
        UdpApiGui.EdRateBurst := g.Add("Edit", "x" col2X+labelW " y" ty " w90 h24")
        ty += 32
        g.Add("Text", "x" col1X " y" ty+3 " w" labelW, "Тайм-аут сессии:")
        UdpApiGui.EdTimeout := g.Add("Edit", "x" col1X+labelW " y" ty " w90 h24")
        g.Add("Text", "x" col2X " y" ty+3 " w" labelW, "Кеш скринов:")
        UdpApiGui.EdCacheScreens := g.Add("Edit", "x" col2X+labelW " y" ty " w90 h24")
        ty += 44
        g.Add("GroupBox", "x" cx " y" ty " w" cw " h84", "Лимиты скриншотов от курсора")
        gbY := ty + 26
        g.Add("Text", "x" cx+12 " y" gbY+3 " w130", "Макс. ширина:")
        UdpApiGui.EdScrWidth := g.Add("Edit", "x" cx+150 " y" gbY " w80 h24")
        UdpApiGui.DdlScrWidthUnit := g.Add("DropDownList", "x" cx+238 " y" gbY " w100", ["пиксели", "проценты"])
        gbY += 32
        g.Add("Text", "x" cx+12 " y" gbY+3 " w130", "Макс. высота:")
        UdpApiGui.EdScrHeight := g.Add("Edit", "x" cx+150 " y" gbY " w80 h24")
        UdpApiGui.DdlScrHeightUnit := g.Add("DropDownList", "x" cx+238 " y" gbY " w100", ["пиксели", "проценты"])

        ; ================= Вкладка "Права" =================
        tab.UseTab(3)
        ty := tabY + 40
        permCategories := UdpApiPermissions.Categories
        categories := UdpApiPermissions.CategoryOrder.Clone()
        UdpApiGui.PermCatNames := categories
        UdpApiGui.PermCatCtrls := Map()
        if (categories.Length == 0) {
            g.Add("Text", "x" cx " y" ty+30 " w" cw " cRed", "Не удалось загрузить категории разрешений.")
        } else {
            g.Add("Text", "x" cx " y" ty+3 " w180", "Категория разрешений:")
            ddl := g.Add("DropDownList", "x" cx+185 " y" ty " w" cw-185, categories)
            UdpApiGui.PermCatDDL := ddl
            ty += 34
            ; Легенда рисков
            legendY := ty
            g.Add("Text", "x" cx " y" legendY+3 " w70 c1E7A34", "● низкий")
            g.Add("Text", "x" cx+90 " y" legendY+3 " w80 cAD6A00", "● средний")
            g.Add("Text", "x" cx+190 " y" legendY+3 " w80 cC62828", "● высокий")
            g.Add("Text", "x" cx+290 " y" legendY+3 " w" cw-290 " c808080", "риск для безопасности системы")
            groupY := legendY + 26
            maxPerms := 0
            for catName, perms in permCategories {
                if (perms.Length > maxPerms)
                    maxPerms := perms.Length
            }
            groupH := maxPerms*22 + 36
            if (groupH < 160)
                groupH := 160
            if (groupH > 320)
                groupH := 320
            g.Add("GroupBox", "x" cx " y" groupY " w" cw " h" groupH, "Разрешения (цвет показывает критичность права)")
            baseX := cx + 14
            baseY := groupY + 26
            chkW := 222
            descX := baseX + chkW + 10
            descW := cw - 24 - chkW - 10
            catIndex := 0
            for catName in categories {
                catIndex++
                perms := permCategories[catName]
                ctrls := []
                py := baseY
                for perm in perms {
                    permColor := UdpApiPermissions.RiskColor(perm)
                    chkOpt := "x" baseX " y" py " w" chkW " h20"
                    if (permColor != "")
                        chkOpt .= " c" permColor
                    chk := g.Add("CheckBox", chkOpt, perm)
                    try chk.Visible := (catIndex == 1)
                    UdpApiGui.ChkPerms[perm] := chk
                    ctrls.Push(chk)
                    descTxt := g.Add("Text", "x" descX " y" py+2 " w" descW " h18 c707070", UdpApiPermissions.Describe(perm))
                    try descTxt.Visible := (catIndex == 1)
                    ctrls.Push(descTxt)
                    py += 22
                }
                UdpApiGui.PermCatCtrls[catIndex] := ctrls
            }
            try ddl.Choose(1)
            catChange := (*) => UdpApiGui._OnPermCatChange(ddl)
            try ddl.OnEvent("Change", catChange)
            UdpApiGui._OnPermCatChange(ddl)
        }

        ; ================= Вкладка "Пути" =================
        tab.UseTab(4)
        ty := tabY + 40
        g.Add("Text", "x" cx " y" ty+3 " w" labelW, "Директория клиента:")
        UdpApiGui.EdDir := g.Add("Edit", "x" cx+labelW " y" ty " w" cw-labelW " h24")
        ty += 34
        g.Add("Text", "x" cx " y" ty+3 " w" labelW, "Кеш скриншотов:")
        UdpApiGui.EdDirCache := g.Add("Edit", "x" cx+labelW " y" ty " w" cw-labelW " h24")
        ty += 34
        g.Add("Text", "x" cx " y" ty+3 " w" labelW, "Логи:")
        UdpApiGui.EdDirLog := g.Add("Edit", "x" cx+labelW " y" ty " w" cw-labelW " h24")
        ty += 40
        g.Add("Text", "x" cx " y" ty " w400", "Заблокированные клавиши (список, сортировка автоматическая):")
        ty += 24
        UdpApiGui.LbBlocked := g.Add("ListBox", "x" cx " y" ty " w" cw " h150 Sort VScroll", [])
        ty += 158
        g.Add("Text", "x" cx " y" ty+5 " w120", "Новая клавиша:")
        UdpApiGui.EdBlockedNew := g.Add("Edit", "x" cx+126 " y" ty " w160 h26")
        UdpApiGui.BtnBlockedAdd := g.Add("Button", "x" cx+294 " y" ty " w110 h28", "Добавить")
        UdpApiGui.BtnBlockedDel := g.Add("Button", "x" cx+412 " y" ty " w110 h28", "Удалить")
        UdpApiGui.BtnBlockedAdd.OnEvent("Click", (*) => UdpApiGui._AddBlockedKey())
        UdpApiGui.BtnBlockedDel.OnEvent("Click", (*) => UdpApiGui._DeleteBlockedKey())

        ; ================= Вкладка "Контексты" =================
        tab.UseTab(5)
        ty := tabY + 40
        g.Add("Text", "x" cx " y" ty " w" cw, "Режим whitelist: команды выполняются только в активных окнах из списка.")
        ty += 26
        g.Add("Text", "x" cx " y" ty+3 " w130", "Режим контекстов:")
        UdpApiGui.DdlContextMode := g.Add("DropDownList", "x" cx+135 " y" ty " w150", ["open", "whitelist"])
        ty += 32
        ctxLv := g.Add("ListView", "x" cx " y" ty " w" cw " h200", ["Контекст", "Включено"])
        ctxLv.ModifyCol(1, 420)
        ctxLv.ModifyCol(2, 120)
        UdpApiGui.LvContextRules := ctxLv
        ty += 210
        btnCtxAdd := g.Add("Button", "x" cx " y" ty " w100 h28", "Добавить")
        btnCtxEdit := g.Add("Button", "x" cx+106 " y" ty " w100 h28", "Изменить")
        btnCtxDel := g.Add("Button", "x" cx+212 " y" ty " w100 h28", "Удалить")
        btnCtxUp := g.Add("Button", "x" cx+318 " y" ty " w76 h28", "Вверх")
        btnCtxDown := g.Add("Button", "x" cx+400 " y" ty " w76 h28", "Вниз")
        btnCtxAdd.OnEvent("Click", (*) => UdpApiGui._AddContextRule())
        btnCtxEdit.OnEvent("Click", (*) => UdpApiGui._EditContextRule())
        btnCtxDel.OnEvent("Click", (*) => UdpApiGui._DeleteContextRule())
        btnCtxUp.OnEvent("Click", (*) => UdpApiGui._MoveContextRule(-1))
        btnCtxDown.OnEvent("Click", (*) => UdpApiGui._MoveContextRule(1))
        ctxLv.OnEvent("DoubleClick", (ctrl, row) => UdpApiGui._EditContextRule())

        tab.UseTab()

        ; --- Нижняя область ---
        btnSave := g.Add("Button", "x" tabX " y" btnRowY " w130 h30", "Сохранить")
        btnGenToken := g.Add("Button", "x" tabX+138 " y" btnRowY " w130 h30", "Новый токен")
        btnExport := g.Add("Button", "x" tabX+276 " y" btnRowY " w90 h30", "Экспорт")
        btnImport := g.Add("Button", "x" tabX+374 " y" btnRowY " w90 h30", "Импорт")
        btnViewLogs := g.Add("Button", "x" tabX+472 " y" btnRowY " w100 h30", "Логи")
        UdpApiGui.BtnClientSave := btnSave
        UdpApiGui.BtnGenToken := btnGenToken
        UdpApiGui.BtnExportClient := btnExport
        UdpApiGui.BtnImportClient := btnImport
        UdpApiGui.BtnViewLogs := btnViewLogs
        rowBY := btnRowY + 40
        txtPreset := g.Add("Text", "x" tabX " y" rowBY+7 " w55", "Пресет:")
        presetNames := []
        for name, _ in UdpApiGui.Presets
            presetNames.Push(UdpApiGui._PresetDisplayName(name))
        ddlPreset := g.Add("DropDownList", "x" tabX+58 " y" rowBY+3 " w170", presetNames)
        btnApply := g.Add("Button", "x" tabX+236 " y" rowBY " w95 h30", "Применить")
        btnSavePreset := g.Add("Button", "x" tabX+336 " y" rowBY " w180 h30", "Сохранить как пресет")
        btnDeletePreset := g.Add("Button", "x" tabX+521 " y" rowBY " w95 h30", "Удалить")
        UdpApiGui.TxtPresetLabel := txtPreset
        UdpApiGui.DdlPreset := ddlPreset
        UdpApiGui.BtnApplyPreset := btnApply
        UdpApiGui.BtnSavePreset := btnSavePreset
        UdpApiGui.BtnDeletePreset := btnDeletePreset

        btnUnlock.OnEvent("Click", (*) => UdpApiGui._UnlockClick())
        btnGen.OnEvent("Click", (*) => UdpApiGui._GenerateClick())
        btnSettings.OnEvent("Click", (*) => UdpApiGui.ShowServerSettings())
        btnRefresh.OnEvent("Click", (*) => UdpApiGui._RefreshAll())
        lv.OnEvent("ItemSelect", (ctrlObj, rowNum, isSelected) => UdpApiGui._OnSelect(rowNum, isSelected))
        try lv.OnEvent("ColClick", (ctrl, col) => UdpApiGui._OnListColClick(col))
        try lv.OnEvent("ContextMenu", (ctrl, item, isRightClick, x, y) => UdpApiGui._OnListContextMenu(ctrl, item, isRightClick, x, y))
        btnAdd.OnEvent("Click", (*) => UdpApiGui._AddClient())
        btnDel.OnEvent("Click", (*) => UdpApiGui._DeleteClient())
        btnDup.OnEvent("Click", (*) => UdpApiGui._DuplicateClient())
        btnSave.OnEvent("Click", (*) => UdpApiGui._SaveClient())
        btnGenToken.OnEvent("Click", (*) => UdpApiGui._GenToken())
        btnExport.OnEvent("Click", (*) => UdpApiGui._ExportClientConfig())
        btnImport.OnEvent("Click", (*) => UdpApiGui._ImportClientConfig())
        btnViewLogs.OnEvent("Click", (*) => UdpApiGui.ShowLogViewer())
        btnApply.OnEvent("Click", (*) => UdpApiGui._ApplyPreset(ddlPreset))
        btnSavePreset.OnEvent("Click", (*) => UdpApiGui._SavePresetClick(ddlPreset))
        btnDeletePreset.OnEvent("Click", (*) => UdpApiGui._DeletePresetClick(ddlPreset))

        g.OnEvent("Size", (guiObj, minMax, w, h) => UdpApiGui._OnGuiResize(minMax, w, h))
        g.OnEvent("Close", (*) => UdpApiGui._Close(g))

        ; --- Список контролов формы клиента — для заморозки, когда ничего не выбрано ---
        UdpApiGui.FormCtrls := [
            UdpApiGui.EdName, UdpApiGui.EdToken, UdpApiGui.EdPort, UdpApiGui.ChkOverride,
            UdpApiGui.EdPriority, UdpApiGui.EdQuota, UdpApiGui.EdRateLimit, UdpApiGui.EdRateBurst,
            UdpApiGui.EdTimeout, UdpApiGui.EdCacheScreens,
            UdpApiGui.EdScrWidth, UdpApiGui.DdlScrWidthUnit,
            UdpApiGui.EdScrHeight, UdpApiGui.DdlScrHeightUnit,
            UdpApiGui.PermCatDDL,
            UdpApiGui.EdDir, UdpApiGui.EdDirCache, UdpApiGui.EdDirLog,
            UdpApiGui.LbBlocked, UdpApiGui.EdBlockedNew, UdpApiGui.BtnBlockedAdd, UdpApiGui.BtnBlockedDel,
            UdpApiGui.DdlContextMode, UdpApiGui.LvContextRules, btnCtxAdd, btnCtxEdit, btnCtxDel, btnCtxUp, btnCtxDown,
            UdpApiGui.BtnClientSave, UdpApiGui.BtnGenToken, UdpApiGui.BtnExportClient,
            UdpApiGui.TxtPresetLabel, UdpApiGui.DdlPreset, UdpApiGui.BtnApplyPreset,
            UdpApiGui.BtnSavePreset, UdpApiGui.BtnDeletePreset
        ]
        for permName, chk in UdpApiGui.ChkPerms
            UdpApiGui.FormCtrls.Push(chk)
        ; Кнопки "Импорт" и "Логи" сознательно НЕ замораживаются: импорт создаёт
        ; нового клиента и не требует выбора, просмотр логов — отдельный инструмент.
        UdpApiGui._SetFormEnabled(false)

        UdpApiGui._WireDirtyTracking()
        UdpApiGui._RefreshList()
        showOpt := "w" UdpApiGui.WIN_W " h" UdpApiGui.WIN_H
        try {
            savedW := UdpApiGui._SafeInt(UdpApiServerSettings.Get("GuiWinW", 0), 0)
            savedH := UdpApiGui._SafeInt(UdpApiServerSettings.Get("GuiWinH", 0), 0)
            if (savedW >= UdpApiGui.WIN_W && savedH >= UdpApiGui.WIN_H) {
                showOpt := "w" savedW " h" savedH
                savedX := UdpApiServerSettings.Get("GuiWinX", "")
                savedY := UdpApiServerSettings.Get("GuiWinY", "")
                if (savedX != "" && savedY != "") {
                    sx := UdpApiGui._SafeInt(savedX, 999999)
                    sy := UdpApiGui._SafeInt(savedY, 999999)
                    vLeft := SysGet(76)
                    vTop := SysGet(77)
                    vRight := vLeft + SysGet(78)
                    vBottom := vTop + SysGet(79)
                    if (sx >= vLeft - 50 && sx < vRight - 100 && sy >= vTop - 50 && sy < vBottom - 100)
                        showOpt := "x" sx " y" sy " w" savedW " h" savedH
                }
            }
        }
        g.Show(showOpt)
        try {
            g.GetPos(&gx2, &gy2, &gw2, &gh2)
            UdpApiGui._OnGuiResize(0, gw2, gh2)
        }
    }

    static _OnGuiResize(minMax, w, h) {
        if (minMax == -1)
            return
        if !UdpApiGui.GuiActive
            return
        contentH := Max(200, h - UdpApiGui.LIST_Y - UdpApiGui.BOTTOM_RESERVED)
        tabW := Max(340, w - UdpApiGui.TAB_X - 10)
        btnRowY := UdpApiGui.LIST_Y + contentH + 12
        rowBY := btnRowY + 40
        try {
            UdpApiGui.LvObj.Move(, , UdpApiGui.LIST_W, contentH)
            UdpApiGui.TabObj.Move(, , tabW, contentH)
            UdpApiGui.BtnListAdd.Move(, btnRowY)
            UdpApiGui.BtnListDel.Move(, btnRowY)
            UdpApiGui.BtnListDup.Move(, btnRowY)
            UdpApiGui.BtnClientSave.Move(, btnRowY)
            UdpApiGui.BtnGenToken.Move(, btnRowY)
            UdpApiGui.BtnExportClient.Move(, btnRowY)
            UdpApiGui.BtnImportClient.Move(, btnRowY)
            UdpApiGui.BtnViewLogs.Move(, btnRowY)
            UdpApiGui.TxtPresetLabel.Move(, rowBY + 7)
            UdpApiGui.DdlPreset.Move(, rowBY + 3)
            UdpApiGui.BtnApplyPreset.Move(, rowBY)
            UdpApiGui.BtnSavePreset.Move(, rowBY)
            UdpApiGui.BtnDeletePreset.Move(, rowBY)
            UdpApiGui.ChkAlwaysOnTop.Move(w - 300)
        }
        try WinRedraw(UdpApiGui.GuiObj.Hwnd)
    }

    ; ========================================================================
    ;  Заблокированные клавиши
    ; ========================================================================
    static _AddBlockedKey() {
        if !IsObject(UdpApiGui.EdBlockedNew)
            return
        raw := Trim(UdpApiGui.EdBlockedNew.Value)
        if (raw == "")
            return
        key := StrLower(raw)
        for existing in UdpApiGui.BlockedKeysList {
            if (existing == key) {
                UdpApiGui.EdBlockedNew.Value := ""
                try UdpApiGui.EdBlockedNew.Focus()
                return
            }
        }
        UdpApiGui.BlockedKeysList.Push(key)
        try UdpApiGui.LbBlocked.Add([key])
        UdpApiGui.EdBlockedNew.Value := ""
        try UdpApiGui.EdBlockedNew.Focus()
        UdpApiGui._MarkDirty()
    }

    static _DeleteBlockedKey() {
        if !IsObject(UdpApiGui.LbBlocked)
            return
        selIdx := 0
        try selIdx := UdpApiGui.LbBlocked.Value
        if (!selIdx) {
            MsgBox("Выберите клавишу для удаления", "Ошибка", 48)
            return
        }
        selText := ""
        try selText := UdpApiGui.LbBlocked.Text
        for i, v in UdpApiGui.BlockedKeysList {
            if (v == selText) {
                UdpApiGui.BlockedKeysList.RemoveAt(i)
                break
            }
        }
        try UdpApiGui.LbBlocked.Delete(selIdx)
        UdpApiGui._MarkDirty()
    }

    ; ========================================================================
    ;  Настройки окна
    ; ========================================================================
    static _OnAlwaysOnTopChange() {
        isOn := UdpApiGui.ChkAlwaysOnTop.Value ? true : false
        try {
            if isOn
                UdpApiGui.GuiObj.Opt("+AlwaysOnTop")
            else
                UdpApiGui.GuiObj.Opt("-AlwaysOnTop")
        }
        try {
            UdpApiServerSettings.Set("GuiAlwaysOnTop", isOn ? 1 : 0)
            UdpApiServerSettings.Save()
        }
    }

    static _StateText() {
        if UdpApi.IsUnlocked()
            return "Состояние сервера: разблокирован. Клиенты загружены."
        if (UdpApi.State == "locked")
            return "Состояние сервера: заблокирован. Введите мастер-ключ."
        if (UdpApi.State == "no_clients")
            return "Состояние сервера: файл клиентов отсутствует. Можно сгенерировать мастер-ключ."
        if (UdpApi.State == "unsupported")
            return "Состояние сервера: неподдерживаемый формат файла клиентов."
        return "Состояние сервера: " UdpApi.State
    }

    static _UnlockClick() {
        try UdpApiKeyDialog.ShowTrayUnlock()
        UdpApiGui._RefreshAll()
    }

    static _GenerateClick() {
        needConfirm := false
        if (UdpApiClients.Clients.Length > 0)
            needConfirm := true
        if FileExist(UdpApiCrypto.FilePath)
            needConfirm := true
        if needConfirm {
            res := MsgBox(
                "Файл клиентов уже существует или клиенты загружены.`n"
                . "Генерация нового ключа создаст новый зашифрованный файл.`n"
                . "Старый файл будет сохранён как резервная копия, но без старого ключа он станет недоступен.`n`n"
                . "Продолжить?",
                "Опасно",
                "YesNo Icon!"
            )
            if (res == "No")
                return
        }
        pwd := UdpApiKeyDialog.ShowGenerateKey()
        if (pwd == "")
            return
        if !UdpApi.CreateNewAndUnlock(pwd) {
            MsgBox(
                "Не удалось создать новый зашифрованный файл клиентов.`n`n"
                . "Причина: " UdpApiCrypto.LastError "`n`n"
                . "Подробности могут быть в файле логов.",
                "Ошибка генерации ключа",
                48
            )
            return
        }
        UdpApiGui._RefreshAll()
    }

    static _RefreshAll() {
        try {
            if IsObject(UdpApiGui.StateLabel)
                UdpApiGui.StateLabel.Value := UdpApiGui._StateText()
        }
        UdpApiGui._RefreshList()
    }

    static _IsOnline(name) {
        online := false
        try online := (UdpApi._FindSessionByName(name) != "")
        return online
    }

    static _RefreshList() {
        if !UdpApiGui.GuiActive
            return
        lv := UdpApiGui.LvObj
        if !IsObject(lv)
            return
        try {
            lv.Delete()
            UdpApiGui.RowMap := []
            filterName := StrLower(Trim(UdpApiGui.FilterText))
            visible := []
            for i, client in UdpApiClients.Clients {
                if (filterName != "" && !InStr(StrLower(client.name), filterName))
                    continue
                visible.Push(i)
            }
            UdpApiGui._SortMemberIndices(visible)
            for i in visible {
                client := UdpApiClients.Clients[i]
                online := UdpApiGui._IsOnline(client.name) ? "да" : "нет"
                lv.Add("", client.name, client.port, client.priority, online)
                UdpApiGui.RowMap.Push({kind: "client", idx: i})
            }
        } catch {
        }
    }

    static _CompareClients(idxA, idxB, col) {
        a := UdpApiClients.Clients[idxA]
        b := UdpApiClients.Clients[idxB]
        if (col == 2) {
            va := a.port
            vb := b.port
        } else if (col == 3) {
            va := a.priority
            vb := b.priority
        } else if (col == 4) {
            va := UdpApiGui._IsOnline(a.name) ? 1 : 0
            vb := UdpApiGui._IsOnline(b.name) ? 1 : 0
        } else {
            va := StrLower(a.name)
            vb := StrLower(b.name)
        }
        if (va > vb)
            return 1
        if (va < vb)
            return -1
        return 0
    }

    static _SortMemberIndices(members) {
        col := UdpApiGui.SortColumn
        desc := UdpApiGui.SortDesc
        n := members.Length
        i := 2
        while (i <= n) {
            j := i
            while (j > 1) {
                cmp := UdpApiGui._CompareClients(members[j-1], members[j], col)
                if (desc)
                    cmp := -cmp
                if (cmp > 0) {
                    tmp := members[j-1]
                    members[j-1] := members[j]
                    members[j] := tmp
                    j--
                } else {
                    break
                }
            }
            i++
        }
        return members
    }

    static _OnListColClick(col) {
        if (UdpApiGui.SortColumn == col)
            UdpApiGui.SortDesc := !UdpApiGui.SortDesc
        else {
            UdpApiGui.SortColumn := col
            UdpApiGui.SortDesc := false
        }
        UdpApiGui._RefreshList()
    }

    static _OnFilterChange() {
        try UdpApiGui.FilterText := UdpApiGui.EdFilterName.Value
        UdpApiGui._RefreshList()
    }

    static _RowInfo(row) {
        if (row < 1 || row > UdpApiGui.RowMap.Length)
            return 0
        return UdpApiGui.RowMap[row]
    }

    static _IdxToRow(idx) {
        for row, info in UdpApiGui.RowMap {
            if (info.kind == "client" && info.idx == idx)
                return row
        }
        return 0
    }

    static _OnSelect(rowNum, isSelected := 1) {
        if (rowNum == 0 || !isSelected)
            return
        if (UdpApiGui._SuppressReload) {
            UdpApiGui._SuppressReload := false
            return
        }
        lv := UdpApiGui.LvObj
        ; Если выделено сразу несколько строк (массовые операции через правый клик) —
        ; форму редактирования не трогаем.
        try {
            first := lv.GetNext(0)
            second := (first > 0) ? lv.GetNext(first) : 0
            if (second > 0)
                return
        }
        info := UdpApiGui._RowInfo(rowNum)
        if !IsObject(info)
            return
        actualIdx := info.idx
        if (UdpApiGui.FormDirty && actualIdx != UdpApiGui.SelectedIdx && UdpApiGui.SelectedIdx > 0) {
            res := MsgBox("В форме клиента есть несохранённые изменения.`nСохранить их перед переключением?", "Несохранённые изменения", "YesNoCancel Icon?")
            if (res = "Cancel") {
                oldRow := UdpApiGui._IdxToRow(UdpApiGui.SelectedIdx)
                if (oldRow > 0) {
                    UdpApiGui._SuppressReload := true
                    try lv.Modify(oldRow, "Select Focus")
                }
                return
            } else if (res = "Yes") {
                UdpApiGui._SaveClient()
                if (UdpApiGui.FormDirty)
                    return
            }
        }
        UdpApiGui.SelectedIdx := actualIdx
        UdpApiGui._SetFormEnabled(true)
        UdpApiGui._LoadClientToForm(actualIdx)
    }

    static _LoadClientToForm(idx) {
        if (idx < 1 || idx > UdpApiClients.Clients.Length)
            return
        client := UdpApiClients.Clients[idx]
        UdpApiGui._LoadingForm := true
        try {
            UdpApiGui.EdName.Value := client.name
            UdpApiGui.EdToken.Value := client.token
            UdpApiGui.EdPort.Value := String(client.port)
            UdpApiGui.EdPriority.Value := String(client.priority)
            UdpApiGui.EdQuota.Value := String(client.priority_quota)
            UdpApiGui.EdRateLimit.Value := String(client.rate_limit)
            UdpApiGui.EdRateBurst.Value := String(client.rate_burst)
            UdpApiGui.EdTimeout.Value := String(client.session_timeout)
            UdpApiGui.EdCacheScreens.Value := String(client.cache_screens)
            UdpApiGui.ChkOverride.Value := client.allow_override_user ? 1 : 0
            UdpApiGui.EdDir.Value := client.dir
            UdpApiGui.EdDirCache.Value := client.dir_cache_screen
            UdpApiGui.EdDirLog.Value := client.log_dir
            for perm, chk in UdpApiGui.ChkPerms {
                has := false
                for p in client.permissions {
                    if (p == perm) {
                        has := true
                        break
                    }
                }
                chk.Value := has ? 1 : 0
            }
            UdpApiGui.BlockedKeysList := []
            for k in client.blocked_keys
                UdpApiGui.BlockedKeysList.Push(k)
            try UdpApiGui.LbBlocked.Delete()
            if (UdpApiGui.BlockedKeysList.Length > 0)
                try UdpApiGui.LbBlocked.Add(UdpApiGui.BlockedKeysList)

            ; лимиты скриншотов
            UdpApiGui.EdScrWidth.Value := String(client.screenshot_cursor_max_width)
            UdpApiGui.EdScrHeight.Value := String(client.screenshot_cursor_max_height)
            try {
                wIdx := (client.screenshot_cursor_width_unit == "pct") ? 2 : 1
                UdpApiGui.DdlScrWidthUnit.Choose(wIdx)
                hIdx := (client.screenshot_cursor_height_unit == "pct") ? 2 : 1
                UdpApiGui.DdlScrHeightUnit.Choose(hIdx)
            }

            ; контексты
            try {
                cmIdx := (client.context_mode == "whitelist") ? 2 : 1
                UdpApiGui.DdlContextMode.Choose(cmIdx)
            }
            UdpApiGui._RefreshContextRulesList(client.context_rules)
        } catch {
        } finally {
            UdpApiGui._LoadingForm := false
            UdpApiGui.FormDirty := false
            UdpApiGui._UpdateDirtyIndicator()
        }
    }

    static _SaveClient() {
        if !UdpApiGui._RequireUnlocked()
            return
        idx := UdpApiGui.SelectedIdx
        if (idx < 1 || idx > UdpApiClients.Clients.Length) {
            MsgBox("Выберите клиента для редактирования", "Ошибка", 48)
            return
        }
        client := UdpApiClients.Clients[idx]
        oldPort := client.port
        newName := Trim(UdpApiGui.EdName.Value)
        if (newName == "") {
            MsgBox("Имя не может быть пустым", "Ошибка", 48)
            return
        }
        portStr := Trim(UdpApiGui.EdPort.Value)
        if (!IsInteger(portStr) || Integer(portStr) <= 0) {
            MsgBox("Порт должен быть положительным числом", "Ошибка", 48)
            return
        }
        newPort := Integer(portStr)
        for i, c in UdpApiClients.Clients {
            if (i != idx && c.name == newName) {
                MsgBox("Клиент с именем '" newName "' уже существует", "Ошибка", 48)
                return
            }
        }
        if UdpApiClients.PortInUse(newPort, idx) {
            MsgBox("Порт " newPort " уже используется другим клиентом", "Ошибка", 48)
            return
        }

        client.name := newName
        client.token := Trim(UdpApiGui.EdToken.Value)
        client.port := newPort
        client.priority := UdpApiGui._SafeInt(UdpApiGui.EdPriority.Value, 0)
        client.priority_quota := UdpApiGui._SafeInt(UdpApiGui.EdQuota.Value, 0)
        client.rate_limit := UdpApiGui._SafeNum(UdpApiGui.EdRateLimit.Value, 10)
        client.rate_burst := UdpApiGui._SafeInt(UdpApiGui.EdRateBurst.Value, 20)
        client.session_timeout := UdpApiGui._SafeInt(UdpApiGui.EdTimeout.Value, 3600)
        client.cache_screens := UdpApiGui._SafeInt(UdpApiGui.EdCacheScreens.Value, 20)
        client.allow_override_user := (UdpApiGui.ChkOverride.Value != 0)

        dirVal := Trim(UdpApiGui.EdDir.Value)
        if (dirVal == "")
            dirVal := "Clients\" newName
        client.dir := dirVal
        cacheVal := Trim(UdpApiGui.EdDirCache.Value)
        if (cacheVal == "")
            cacheVal := dirVal "\cache"
        client.dir_cache_screen := cacheVal
        logVal := Trim(UdpApiGui.EdDirLog.Value)
        if (logVal == "")
            logVal := dirVal "\logs"
        client.log_dir := logVal

        perms := []
        for perm, chk in UdpApiGui.ChkPerms {
            if (chk.Value != 0)
                perms.Push(perm)
        }
        client.permissions := perms

        blocked := []
        for k in UdpApiGui.BlockedKeysList
            blocked.Push(k)
        client.blocked_keys := blocked

        ; лимиты скриншотов
        client.screenshot_cursor_max_width := UdpApiGui._SafeInt(UdpApiGui.EdScrWidth.Value, 0)
        client.screenshot_cursor_max_height := UdpApiGui._SafeInt(UdpApiGui.EdScrHeight.Value, 0)
        wUnitText := ""
        try wUnitText := UdpApiGui.DdlScrWidthUnit.Text
        client.screenshot_cursor_width_unit := (wUnitText == "проценты") ? "pct" : "px"
        hUnitText := ""
        try hUnitText := UdpApiGui.DdlScrHeightUnit.Text
        client.screenshot_cursor_height_unit := (hUnitText == "проценты") ? "pct" : "px"

        ; режим контекстов (правила редактируются сразу в client.context_rules)
        cmText := ""
        try cmText := UdpApiGui.DdlContextMode.Text
        client.context_mode := (cmText == "whitelist") ? "whitelist" : "open"

        UdpApiClients.EnsureClientDirs(client)
        if !UdpApiClients.SaveClients() {
            MsgBox("Не удалось сохранить клиентов. Проверьте мастер-ключ и права на файл.", "Ошибка", 48)
            return
        }
        UdpApiPermissions.InvalidateCache(client.name)
        if (oldPort != client.port) {
            if !UdpApiClients.PortInUse(oldPort)
                UdpApi._CloseSocket(oldPort)
            UdpApi._OpenSocket(client.port)
        }
        UdpApiGui.FormDirty := false
        UdpApiGui._UpdateDirtyIndicator()
        UdpApiGui._RefreshAll()
        row := UdpApiGui._IdxToRow(idx)
        if (row > 0) {
            UdpApiGui._SuppressReload := true
            try UdpApiGui.LvObj.Modify(row, "Select Focus")
        }
        MsgBox("Клиент '" newName "' сохранён", "Сохранено", 64)
    }

    static _AddClient() {
        if !UdpApiGui._RequireUnlocked()
            return
        name := "NewClient_" (UdpApiClients.Clients.Length + 1)
        while (UdpApiClients.FindByName(name) != "")
            name .= "_" A_Index
        port := UdpApiClients.GetFreePort()
        token := UdpApi._CryptRandomHex(32)
        client := UdpApiClients._DefaultClient(name, token, port)
        UdpApiClients.Clients.Push(client)
        UdpApiClients.EnsureClientDirs(client)
        UdpApiClients.SaveClients()
        UdpApi._OpenSocket(port)
        UdpApiPermissions.InvalidateCache(name)
        UdpApiGui._SelectNewClient()
    }

    ; Сбросить поиск и выделить последнего (только что добавленного) клиента.
    static _SelectNewClient() {
        UdpApiGui.FilterText := ""
        try UdpApiGui.EdFilterName.Value := ""
        UdpApiGui._RefreshList()
        newIdx := UdpApiClients.Clients.Length
        row := UdpApiGui._IdxToRow(newIdx)
        if (row > 0) {
            UdpApiGui._SuppressReload := true
            try UdpApiGui.LvObj.Modify(row, "Select Focus")
        }
        UdpApiGui.SelectedIdx := newIdx
        UdpApiGui._SetFormEnabled(true)
        UdpApiGui._LoadClientToForm(newIdx)
    }

    static _DeleteClient() {
        if !UdpApiGui._RequireUnlocked()
            return
        idx := UdpApiGui.SelectedIdx
        if (idx < 1 || idx > UdpApiClients.Clients.Length)
            return
        client := UdpApiClients.Clients[idx]
        name := client.name
        res := MsgBox("Удалить клиента '" name "'?", "Подтверждение", "YesNo Icon?")
        if (res == "No")
            return
        removed := UdpApiClients.Clients[idx]
        UdpApiClients.Clients.RemoveAt(idx)
        if !UdpApiClients.SaveClients() {
            UdpApiClients.Clients.InsertAt(idx, removed)
            MsgBox("Не удалось сохранить клиентов после удаления.", "Ошибка", 48)
            return
        }
        UdpApiPermissions.InvalidateCache(name)
        if !UdpApiClients.PortInUse(client.port)
            UdpApi._CloseSocket(client.port)
        UdpApi._RemoveSessionsForClient(name)
        UdpApiGui.SelectedIdx := 0
        UdpApiGui._ClearFormFields()
        UdpApiGui._SetFormEnabled(false)
        UdpApiGui._RefreshAll()
    }

    static _DuplicateClient() {
        if !UdpApiGui._RequireUnlocked()
            return
        idx := UdpApiGui.SelectedIdx
        if (idx < 1 || idx > UdpApiClients.Clients.Length)
            return
        src := UdpApiClients.Clients[idx]
        newName := src.name "_copy"
        while (UdpApiClients.FindByName(newName) != "")
            newName .= "_" A_Index
        port := UdpApiClients.GetFreePort()
        token := UdpApi._CryptRandomHex(32)
        dup := UdpApiClients._DefaultClient(newName, token, port)

        dup.priority := src.priority
        dup.priority_quota := src.priority_quota
        dup.session_timeout := src.session_timeout
        dup.cache_screens := src.cache_screens
        dup.allow_override_user := src.allow_override_user
        dup.rate_limit := src.rate_limit
        dup.rate_burst := src.rate_burst
        dup.permissions := []
        for p in src.permissions
            dup.permissions.Push(p)
        dup.blocked_keys := []
        for k in src.blocked_keys
            dup.blocked_keys.Push(k)
        dup.dir := "Clients\" newName
        dup.dir_cache_screen := "Clients\" newName "\cache"
        dup.log_dir := "Clients\" newName "\logs"

        dup.context_mode := src.context_mode
        dup.context_rules := []
        for rule in src.context_rules
            dup.context_rules.Push({context: rule.context, enabled: rule.enabled})

        dup.screenshot_cursor_max_width := src.screenshot_cursor_max_width
        dup.screenshot_cursor_max_height := src.screenshot_cursor_max_height
        dup.screenshot_cursor_width_unit := src.screenshot_cursor_width_unit
        dup.screenshot_cursor_height_unit := src.screenshot_cursor_height_unit

        UdpApiClients.Clients.Push(dup)
        UdpApiClients.EnsureClientDirs(dup)
        UdpApiClients.SaveClients()
        UdpApi._OpenSocket(port)
        UdpApiPermissions.InvalidateCache(newName)
        UdpApiGui._SelectNewClient()
    }

    static _GenToken() {
        try UdpApiGui.EdToken.Value := UdpApi._CryptRandomHex(32)
    }

    static _ApplyPreset(ddlPreset) {
        raw := ""
        try raw := ddlPreset.Text
        presetName := UdpApiGui._PresetNameFromDisplay(raw)
        if (presetName == "" || !UdpApiGui.Presets.Has(presetName)) {
            MsgBox("Выберите пресет из списка", "Ошибка", 48)
            return
        }
        preset := UdpApiGui.Presets[presetName]
        for perm, chk in UdpApiGui.ChkPerms {
            has := false
            for p in preset.permissions {
                if (p == perm) {
                    has := true
                    break
                }
            }
            chk.Value := has ? 1 : 0
        }
        try {
            UdpApiGui.EdPriority.Value := String(preset.priority)
            UdpApiGui.EdQuota.Value := String(preset.priority_quota)
            UdpApiGui.ChkOverride.Value := preset.allow_override_user ? 1 : 0
        }
        MsgBox("Пресет '" presetName "' применён к форме.`nНажмите «Сохранить» для записи.", "Пресет", 64)
    }

    ; ========================================================================
    ;  Контекстные правила
    ; ========================================================================
    static _RefreshContextRulesList(rules) {
        lv := UdpApiGui.LvContextRules
        if !IsObject(lv)
            return
        try {
            lv.Delete()
            for rule in rules
                lv.Add("", rule.context, rule.enabled ? "да" : "нет")
        }
    }

    static _AddContextRule() {
        idx := UdpApiGui.SelectedIdx
        if (idx < 1 || idx > UdpApiClients.Clients.Length) {
            MsgBox("Выберите клиента", "Ошибка", 48)
            return
        }
        client := UdpApiClients.Clients[idx]
        newRule := {context: "", enabled: true}
        result := UdpApiGui.ShowContextRuleEditor(newRule, client.context_rules, 0)
        if (result != "") {
            client.context_rules.Push(result)
            UdpApiGui._RefreshContextRulesList(client.context_rules)
            UdpApiGui._MarkDirty()
        }
    }

    ; Выбранный клиент и сфокусированное правило контекста: {client, row} или "".
    static _CtxFocused() {
        idx := UdpApiGui.SelectedIdx
        lv := UdpApiGui.LvContextRules
        if (idx < 1 || idx > UdpApiClients.Clients.Length || !IsObject(lv))
            return ""
        client := UdpApiClients.Clients[idx]
        row := 0
        try row := lv.GetNext(0, "Focused")
        if (row < 1 || row > client.context_rules.Length)
            return ""
        return {client: client, row: row}
    }

    static _EditContextRule() {
        sel := UdpApiGui._CtxFocused()
        if !IsObject(sel) {
            MsgBox("Выберите правило для редактирования", "Ошибка", 48)
            return
        }
        rules := sel.client.context_rules
        rule := rules[sel.row]
        result := UdpApiGui.ShowContextRuleEditor({context: rule.context, enabled: rule.enabled}, rules, sel.row)
        if (result != "") {
            rules[sel.row] := result
            UdpApiGui._RefreshContextRulesList(rules)
            UdpApiGui._MarkDirty()
        }
    }

    static _DeleteContextRule() {
        sel := UdpApiGui._CtxFocused()
        if !IsObject(sel) {
            MsgBox("Выберите правило для удаления", "Ошибка", 48)
            return
        }
        rules := sel.client.context_rules
        res := MsgBox("Удалить контекстное правило '" rules[sel.row].context "'?", "Подтверждение", "YesNo Icon?")
        if (res == "No")
            return
        rules.RemoveAt(sel.row)
        UdpApiGui._RefreshContextRulesList(rules)
        UdpApiGui._MarkDirty()
    }

    static _MoveContextRule(direction) {
        sel := UdpApiGui._CtxFocused()
        if !IsObject(sel)
            return
        rules := sel.client.context_rules
        newRow := sel.row + direction
        if (newRow < 1 || newRow > rules.Length)
            return
        temp := rules[sel.row]
        rules[sel.row] := rules[newRow]
        rules[newRow] := temp
        UdpApiGui._RefreshContextRulesList(rules)
        try UdpApiGui.LvContextRules.Modify(newRow, "Select Focus")
        UdpApiGui._MarkDirty()
    }

    static ShowContextRuleEditor(rule, allRules, editIndex := 0) {
        UdpApiGui._CtxRuleResult := ""
        g := Gui("+AlwaysOnTop +ToolWindow", "Контекстное правило")
        g.SetFont("s10", "Segoe UI")
        y := 10
        g.Add("Text", "x10 y" y " w100", "Контекст:")
        edContext := g.Add("Edit", "x115 y" y " w250")
        edContext.Value := rule.context
        y += 28
        g.Add("Text", "x10 y" y " w360 cGray", "Примеры: firefox.exe, blender.exe, desktop, default")
        y += 25
        chkEnabled := g.Add("CheckBox", "x10 y" y " w200", "Включено")
        chkEnabled.Value := rule.enabled ? 1 : 0
        y += 36
        btnOk := g.Add("Button", "x10 y" y " w100 h28", "OK")
        btnCancel := g.Add("Button", "x120 y" y " w100 h28", "Отмена")
        btnOk.OnEvent("Click", (*) => UdpApiGui._CtxRuleOk(edContext, chkEnabled, allRules, editIndex, g))
        btnCancel.OnEvent("Click", (*) => g.Destroy())
        g.OnEvent("Close", (*) => g.Destroy())
        hwnd := g.Hwnd
        g.Show("w380 h" (y + 40))
        while WinExist("ahk_id " hwnd)
            Sleep(50)
        return UdpApiGui._CtxRuleResult
    }

    static _CtxRuleOk(edContext, chkEnabled, allRules, editIndex, g) {
        ctx := Trim(edContext.Value)
        if (ctx == "") {
            MsgBox("Контекст не может быть пустым", "Ошибка", 48)
            return
        }
        ctx := UdpApiClients.NormalizeContextName(ctx)
        dupFound := false
        for i, r in allRules {
            if (i != editIndex && r.context == ctx) {
                dupFound := true
                break
            }
        }
        if dupFound {
            MsgBox("Контекст '" ctx "' уже существует", "Ошибка", 48)
            return
        }
        UdpApiGui._CtxRuleResult := {context: ctx, enabled: (chkEnabled.Value != 0)}
        g.Destroy()
    }

    ; ========================================================================
    ;  Пресеты
    ; ========================================================================
    static _SavePresetClick(ddlPreset) {
        rawSel := ""
        try rawSel := ddlPreset.Text
        defaultName := UdpApiGui._PresetNameFromDisplay(rawSel)
        if UdpApiGui.BuiltInPresetNames.Has(defaultName)
            defaultName := ""
        ib := InputBox("Введите имя пресета.`nТекущие настройки формы (права, приоритет, квота, «поверх пользователя») будут сохранены как шаблон.", "Сохранить как пресет", "w380 h170", defaultName)
        if (ib.Result != "OK")
            return
        name := Trim(ib.Value)
        if (name == "") {
            MsgBox("Имя пресета не может быть пустым.", "Ошибка", 48)
            return
        }
        if RegExMatch(name, "[\[\]★]") || (SubStr(name, 1, 1) == ";") {
            MsgBox("Имя пресета не должно содержать символы [ ] ★ и начинаться с «;».", "Ошибка", 48)
            return
        }
        if UdpApiGui.BuiltInPresetNames.Has(name) {
            MsgBox("Пресет '" name "' встроенный (отмечен ★) — его нельзя перезаписать.`nСохраните под другим именем, например «" name " (мой)».", "Недоступно", 48)
            return
        }
        if UdpApiGui.Presets.Has(name) {
            if (MsgBox("Пресет '" name "' уже существует. Перезаписать?", "Подтверждение", "YesNo Icon?") != "Yes")
                return
        }
        perms := []
        for perm, chk in UdpApiGui.ChkPerms {
            if (chk.Value != 0)
                perms.Push(perm)
        }
        preset := {
            permissions: perms,
            priority: UdpApiGui._SafeInt(UdpApiGui.EdPriority.Value, 0),
            priority_quota: UdpApiGui._SafeInt(UdpApiGui.EdQuota.Value, 0),
            allow_override_user: (UdpApiGui.ChkOverride.Value != 0)
        }
        UdpApiGui.Presets[name] := preset
        savedToDisk := UdpApiGui._SaveCustomPresetToDisk(name, preset)
        UdpApiGui._RefreshPresetDropdown(ddlPreset, name)
        if savedToDisk
            MsgBox("Пресет '" name "' сохранён (прав: " perms.Length ").", "Пресет", 64)
        else
            MsgBox("Пресет '" name "' добавлен только на время этой сессии: не удалось записать файл`n" UdpApiGui.CustomPresetsFile, "Пресет", 48)
    }

    static _DeletePresetClick(ddlPreset) {
        raw := ""
        try raw := ddlPreset.Text
        name := UdpApiGui._PresetNameFromDisplay(raw)
        if (name == "" || !UdpApiGui.Presets.Has(name)) {
            MsgBox("Выберите пресет из списка.", "Ошибка", 48)
            return
        }
        if UdpApiGui.BuiltInPresetNames.Has(name) {
            MsgBox("Пресет '" name "' встроенный (отмечен ★) — его нельзя удалить.", "Пресет", 48)
            return
        }
        if (MsgBox("Удалить пресет '" name "'?", "Подтверждение", "YesNo Icon?") != "Yes")
            return
        UdpApiGui.Presets.Delete(name)
        try IniDelete(UdpApiGui.CustomPresetsFile, name)
        UdpApiGui._RefreshPresetDropdown(ddlPreset)
    }

    static _RefreshPresetDropdown(ddlPreset, selectName := "") {
        names := []
        displayNames := []
        for n, _ in UdpApiGui.Presets {
            names.Push(n)
            displayNames.Push(UdpApiGui._PresetDisplayName(n))
        }
        try ddlPreset.Delete()
        if (displayNames.Length > 0)
            try ddlPreset.Add(displayNames)
        if (selectName != "") {
            for i, n in names {
                if (n == selectName) {
                    try ddlPreset.Choose(i)
                    break
                }
            }
        }
    }

    static _PresetDisplayName(name) {
        if UdpApiGui.BuiltInPresetNames.Has(name)
            return "★ " name
        return name
    }

    static _PresetNameFromDisplay(display) {
        display := Trim(display)
        if (SubStr(display, 1, 2) == "★ ")
            return SubStr(display, 3)
        return display
    }

    static _SaveCustomPresetToDisk(name, preset) {
        path := UdpApiGui.CustomPresetsFile
        try {
            IniWrite(preset.priority, path, name, "Priority")
            IniWrite(preset.priority_quota, path, name, "PriorityQuota")
            IniWrite(preset.allow_override_user ? 1 : 0, path, name, "AllowOverrideUser")
            IniWrite(StrJoin(preset.permissions, ","), path, name, "Permissions")
            return true
        } catch {
            return false
        }
    }

    static _LoadCustomPresets() {
        path := UdpApiGui.CustomPresetsFile
        if !FileExist(path)
            return
        sectionsRaw := ""
        try {
            sectionsRaw := IniRead(path)
        } catch {
            return
        }
        for sectionName in StrSplit(sectionsRaw, "`n", "`r") {
            name := Trim(sectionName)
            if (name == "")
                continue
            try {
                priority := UdpApiGui._SafeInt(IniRead(path, name, "Priority", "0"), 0)
                quota := UdpApiGui._SafeInt(IniRead(path, name, "PriorityQuota", "0"), 0)
                overrideRaw := Trim(IniRead(path, name, "AllowOverrideUser", "0"))
                permsRaw := IniRead(path, name, "Permissions", "")
                perms := []
                for p in StrSplit(permsRaw, ",") {
                    p := Trim(p)
                    if (p != "")
                        perms.Push(p)
                }
                UdpApiGui.Presets[name] := {
                    permissions: perms,
                    priority: priority,
                    priority_quota: quota,
                    allow_override_user: (overrideRaw == "1")
                }
            } catch {
                continue
            }
        }
    }

    static _Close(g) {
        if (UdpApiGui.FormDirty) {
            res := MsgBox("Есть несохранённые изменения клиента.`nСохранить перед закрытием?", "Несохранённые изменения", "YesNoCancel Icon?")
            if (res = "Cancel")
                return
            if (res = "Yes") {
                UdpApiGui._SaveClient()
                if (UdpApiGui.FormDirty)
                    return
            }
        }
        try {
            gx := 0, gy := 0, gw := 0, gh := 0
            g.GetPos(&gx, &gy, &gw, &gh)
            if (gw > 0 && gh > 0 && gx > -10000 && gy > -10000) {
                UdpApiServerSettings.Set("GuiWinX", gx)
                UdpApiServerSettings.Set("GuiWinY", gy)
                UdpApiServerSettings.Set("GuiWinW", gw)
                UdpApiServerSettings.Set("GuiWinH", gh)
                UdpApiServerSettings.Save()
            }
        }
        UdpApiGui.GuiActive := false
        UdpApiGui.SelectedIdx := 0
        UdpApiGui.GuiObj := 0
        UdpApiGui.LvObj := 0
        UdpApiGui.StateLabel := 0
        UdpApiGui.ChkPerms := Map()
        UdpApiGui.ChkAlwaysOnTop := 0
        UdpApiGui.TabObj := 0
        UdpApiGui.BtnListAdd := 0
        UdpApiGui.BtnListDel := 0
        UdpApiGui.BtnListDup := 0
        UdpApiGui.BtnClientSave := 0
        UdpApiGui.BtnGenToken := 0
        UdpApiGui.TxtPresetLabel := 0
        UdpApiGui.DdlPreset := 0
        UdpApiGui.BtnApplyPreset := 0
        UdpApiGui.BtnSavePreset := 0
        UdpApiGui.BtnDeletePreset := 0
        UdpApiGui.EdScrWidth := 0
        UdpApiGui.DdlScrWidthUnit := 0
        UdpApiGui.EdScrHeight := 0
        UdpApiGui.DdlScrHeightUnit := 0
        UdpApiGui.DdlContextMode := 0
        UdpApiGui.LvContextRules := 0
        UdpApiGui.LbBlocked := 0
        UdpApiGui.EdBlockedNew := 0
        UdpApiGui.BtnBlockedAdd := 0
        UdpApiGui.BtnBlockedDel := 0
        UdpApiGui.BlockedKeysList := []
        UdpApiGui.FormDirty := false
        UdpApiGui._LoadingForm := false
        UdpApiGui._SuppressReload := false
        UdpApiGui.FilterText := ""
        UdpApiGui.EdFilterName := 0
        UdpApiGui.RowMap := []
        UdpApiGui.BtnExportClient := 0
        UdpApiGui.BtnImportClient := 0
        UdpApiGui.BtnViewLogs := 0
        try g.Destroy()
    }

    ; true, если сервер разблокирован; иначе показывает сообщение и возвращает false.
    static _RequireUnlocked() {
        if UdpApi.IsUnlocked()
            return true
        MsgBox("Сервер заблокирован. Сначала разблокируйте мастер-ключом.", "Ошибка", 48)
        return false
    }

    static _SafeInt(text, fallback) {
        text := Trim(text)
        if (!IsInteger(text))
            return fallback
        return Integer(text)
    }

    static _SafeNum(text, fallback) {
        text := Trim(text)
        if !RegExMatch(text, "^-?\d+(\.\d+)?$")
            return fallback
        return Number(text)
    }

    ; ========================================================================
    ;  Настройки сервера
    ; ========================================================================
    static ShowServerSettings() {
        if UdpApiGui.SrvActive
            return
        UdpApiGui.SrvActive := true
        UdpApiGui.SrvCtrls := Map()
        g := Gui("+AlwaysOnTop +ToolWindow", "Настройки UDP-сервера")
        g.SetFont("s10", "Segoe UI")
        tab := g.Add("Tab3", "x10 y10 w560 h300", ["Очередь и сеть", "Безопасность"])

        tab.UseTab(1)
        UdpApiGui._AddSrvNum(g, "QueueMax", "Макс. очередь макросов", 40)
        UdpApiGui._AddSrvNum(g, "QueueDelayMs", "Задержка очереди мс", 70)
        UdpApiGui._AddSrvNum(g, "QueueTimeoutMs", "Тайм-аут очереди мс", 100)
        UdpApiGui._AddSrvNum(g, "MacroTimeoutMs", "Тайм-аут макроса мс", 130)
        UdpApiGui._AddSrvNum(g, "UserIdleMs", "Порог ввода пользователя мс", 160)
        UdpApiGui._AddSrvNum(g, "MaxPacketSize", "Макс. пакет байт", 190)
        UdpApiGui._AddSrvNum(g, "MaxMmfSize", "Макс. размер MMF", 220)
        UdpApiGui._AddSrvNum(g, "AuthRateLimitPerMin", "Лимит AUTH в минуту", 250)

        tab.UseTab(2)
        UdpApiGui._AddSrvNum(g, "KeyIterations", "Итерации мастер-ключа", 40)
        UdpApiGui._AddSrvNum(g, "AutoLockMinutes", "Автоблокировка минут (0=выкл)", 70)
        UdpApiGui._AddSrvNum(g, "SecurityLogMaxMb", "Макс. размер security-лога МБ", 100)
        UdpApiGui._AddSrvNum(g, "MaxHoldMs", "Макс. удержание клавиш мс (0=без лимита)", 130)
        UdpApiGui._AddSrvNum(g, "TraceLevel", "Отчёт @trace по макросу (0 нет, 1 кратко, 2 по шагам)", 160)
        UdpApiGui._AddSrvNum(g, "ScreenshotCursor", "Рисовать курсор мыши на скриншотах (1 да, 0 нет)", 160)

        tab.UseTab()
        btnSave := g.Add("Button", "x10 y325 w120 h30", "Сохранить")
        btnCancel := g.Add("Button", "x140 y325 w120 h30", "Отмена")
        btnSave.OnEvent("Click", (*) => UdpApiGui._SaveServerSettings(g))
        btnCancel.OnEvent("Click", (*) => UdpApiGui._CloseServerSettings(g))
        g.OnEvent("Close", (*) => UdpApiGui._CloseServerSettings(g))
        g.Show("w590 h375")
    }

    static _AddSrvNum(g, key, label, y) {
        g.Add("Text", "x20 y" y+2 " w260", label)
        ed := g.Add("Edit", "x290 y" y " w120", String(UdpApiServerSettings.Get(key, "")))
        UdpApiGui.SrvCtrls[key] := ed
    }

    static _SaveServerSettings(g) {
        intKeys := [
            "QueueMax", "QueueDelayMs", "QueueTimeoutMs", "MacroTimeoutMs",
            "UserIdleMs", "MaxPacketSize", "MaxMmfSize", "AuthRateLimitPerMin",
            "KeyIterations", "AutoLockMinutes", "SecurityLogMaxMb", "MaxHoldMs", "TraceLevel", "ScreenshotCursor"
        ]
        for key in intKeys {
            if UdpApiGui.SrvCtrls.Has(key) {
                val := Trim(UdpApiGui.SrvCtrls[key].Value)
                if IsInteger(val)
                    UdpApiServerSettings.Set(key, Integer(val))
            }
        }
        UdpApiServerSettings.Save()
        UdpApi.ApplySettings()
        MsgBox("Настройки сервера сохранены.", "Сохранено", 64)
        UdpApiGui._CloseServerSettings(g)
    }

    static _CloseServerSettings(g) {
        UdpApiGui.SrvActive := false
        UdpApiGui.SrvCtrls := Map()
        try g.Destroy()
    }

    static _OnPermCatChange(ctrlObj, *) {
        sel := 1
        try {
            v := ctrlObj.Value
            if IsInteger(v) && (v > 0)
                sel := v
        }
        try {
            txt := ctrlObj.Text
            if (txt != "") {
                for i, cat in UdpApiGui.PermCatNames {
                    if (cat == txt) {
                        sel := i
                        break
                    }
                }
            }
        }
        if (sel < 1)
            sel := 1
        for idx, ctrls in UdpApiGui.PermCatCtrls {
            show := (idx == sel)
            for chk in ctrls {
                try chk.Visible := show
            }
        }
    }

    ; ========================================================================
    ;  Новое: предупреждение о несохранённых изменениях
    ; ========================================================================
    static _MarkDirty() {
        if (UdpApiGui._LoadingForm)
            return
        UdpApiGui.FormDirty := true
        UdpApiGui._UpdateDirtyIndicator()
    }

    static _UpdateDirtyIndicator() {
        try {
            if (UdpApiGui.FormDirty)
                UdpApiGui.BtnClientSave.Text := "Сохранить *"
            else
                UdpApiGui.BtnClientSave.Text := "Сохранить"
        }
    }

    static _WireDirtyTracking() {
        editCtrls := [
            UdpApiGui.EdName, UdpApiGui.EdToken, UdpApiGui.EdPort, UdpApiGui.EdPriority,
            UdpApiGui.EdQuota, UdpApiGui.EdRateLimit, UdpApiGui.EdRateBurst, UdpApiGui.EdTimeout,
            UdpApiGui.EdCacheScreens, UdpApiGui.EdDir, UdpApiGui.EdDirCache, UdpApiGui.EdDirLog,
            UdpApiGui.EdScrWidth, UdpApiGui.EdScrHeight,
            UdpApiGui.DdlScrWidthUnit, UdpApiGui.DdlScrHeightUnit, UdpApiGui.DdlContextMode
        ]
        for ctrl in editCtrls {
            if IsObject(ctrl)
                try ctrl.OnEvent("Change", (*) => UdpApiGui._MarkDirty())
        }
        if IsObject(UdpApiGui.ChkOverride)
            try UdpApiGui.ChkOverride.OnEvent("Click", (*) => UdpApiGui._MarkDirty())
        for perm, chk in UdpApiGui.ChkPerms {
            if IsObject(chk)
                try chk.OnEvent("Click", (*) => UdpApiGui._MarkDirty())
        }
    }

    ; ========================================================================
    ;  Новое: заморозка формы клиента, когда выбрана группа или ничего не выбрано
    ; ========================================================================
    static _SetFormEnabled(enabled) {
        for ctrl in UdpApiGui.FormCtrls {
            if IsObject(ctrl)
                try ctrl.Enabled := enabled
        }
    }

    static _ClearFormFields() {
        UdpApiGui._LoadingForm := true
        try {
            edCtrls := [
                UdpApiGui.EdName, UdpApiGui.EdToken, UdpApiGui.EdPort, UdpApiGui.EdPriority,
                UdpApiGui.EdQuota, UdpApiGui.EdRateLimit, UdpApiGui.EdRateBurst, UdpApiGui.EdTimeout,
                UdpApiGui.EdCacheScreens, UdpApiGui.EdDir, UdpApiGui.EdDirCache, UdpApiGui.EdDirLog,
                UdpApiGui.EdScrWidth, UdpApiGui.EdScrHeight, UdpApiGui.EdBlockedNew
            ]
            for ctrl in edCtrls {
                if IsObject(ctrl)
                    try ctrl.Value := ""
            }
            try UdpApiGui.ChkOverride.Value := 0
            try UdpApiGui.DdlScrWidthUnit.Choose(0)
            try UdpApiGui.DdlScrHeightUnit.Choose(0)
            try UdpApiGui.DdlContextMode.Choose(0)
            try UdpApiGui.LbBlocked.Delete()
            try UdpApiGui.LvContextRules.Delete()
            for perm, chk in UdpApiGui.ChkPerms {
                if IsObject(chk)
                    try chk.Value := 0
            }
            UdpApiGui.BlockedKeysList := []
        } catch {
        } finally {
            UdpApiGui._LoadingForm := false
            UdpApiGui.FormDirty := false
            try UdpApiGui._UpdateDirtyIndicator()
        }
    }

    ; ========================================================================
    ;  Новое: массовые операции (правый клик по списку клиентов)
    ; ========================================================================
    static _OnListContextMenu(ctrl, item, isRightClick, x, y) {
        if !isRightClick
            return
        lv := UdpApiGui.LvObj
        selectedIdxs := []
        row := 0
        Loop {
            row := lv.GetNext(row)
            if !row
                break
            info := UdpApiGui._RowInfo(row)
            if IsObject(info) && (info.kind == "client")
                selectedIdxs.Push(info.idx)
        }
        if (selectedIdxs.Length == 0)
            return
        menu := Menu()
        if (selectedIdxs.Length == 1)
            menu.Add("Удалить клиента", (*) => UdpApiGui._BulkDeleteClients(selectedIdxs))
        else
            menu.Add("Удалить выбранных (" selectedIdxs.Length ")", (*) => UdpApiGui._BulkDeleteClients(selectedIdxs))
        menu.Add("Применить пресет к выбранным...", (*) => UdpApiGui._BulkApplyPreset(selectedIdxs))
        menu.Show()
    }

    static _SortDescInts(arr) {
        n := arr.Length
        i := 2
        while (i <= n) {
            j := i
            while (j > 1 && arr[j-1] < arr[j]) {
                tmp := arr[j-1]
                arr[j-1] := arr[j]
                arr[j] := tmp
                j--
            }
            i++
        }
        return arr
    }

    static _BulkDeleteClients(idxs) {
        if !UdpApiGui._RequireUnlocked()
            return
        names := []
        for i in idxs
            names.Push(UdpApiClients.Clients[i].name)
        namesText := StrJoin(names, ", ")
        res := MsgBox("Удалить " idxs.Length " клиент(ов)?`n" namesText, "Подтверждение", "YesNo Icon?")
        if (res == "No")
            return
        sorted := idxs.Clone()
        UdpApiGui._SortDescInts(sorted)
        for i in sorted {
            client := UdpApiClients.Clients[i]
            UdpApiClients.Clients.RemoveAt(i)
            try {
                if !UdpApiClients.PortInUse(client.port)
                    UdpApi._CloseSocket(client.port)
                UdpApi._RemoveSessionsForClient(client.name)
                UdpApiPermissions.InvalidateCache(client.name)
            }
        }
        if !UdpApiClients.SaveClients()
            MsgBox("Не удалось сохранить клиентов после удаления.", "Ошибка", 48)
        UdpApiGui.SelectedIdx := 0
        UdpApiGui._ClearFormFields()
        UdpApiGui._SetFormEnabled(false)
        UdpApiGui._RefreshAll()
    }

    static _BulkApplyPreset(idxs) {
        if !UdpApiGui._RequireUnlocked()
            return
        presetNames := []
        for name, _ in UdpApiGui.Presets
            presetNames.Push(UdpApiGui._PresetDisplayName(name))
        if (presetNames.Length == 0) {
            MsgBox("Нет доступных пресетов.", "Ошибка", 48)
            return
        }
        chosen := UdpApiGui._PromptChoosePreset(presetNames)
        if (chosen == "")
            return
        presetName := UdpApiGui._PresetNameFromDisplay(chosen)
        if !UdpApiGui.Presets.Has(presetName)
            return
        preset := UdpApiGui.Presets[presetName]
        res := MsgBox("Применить пресет «" presetName "» к " idxs.Length " клиент(ам)?`nБудут заменены права, приоритет, квота и «работа поверх пользователя».", "Подтверждение", "YesNo Icon?")
        if (res == "No")
            return
        for i in idxs {
            client := UdpApiClients.Clients[i]
            client.permissions := []
            for p in preset.permissions
                client.permissions.Push(p)
            client.priority := preset.priority
            client.priority_quota := preset.priority_quota
            client.allow_override_user := preset.allow_override_user
            UdpApiPermissions.InvalidateCache(client.name)
        }
        if !UdpApiClients.SaveClients()
            MsgBox("Не удалось сохранить клиентов.", "Ошибка", 48)
        UdpApiGui._RefreshAll()
        if (UdpApiGui.SelectedIdx > 0)
            UdpApiGui._LoadClientToForm(UdpApiGui.SelectedIdx)
    }

    static _PromptChoosePreset(names) {
        UdpApiGui._PresetPickResult := ""
        g := Gui("+AlwaysOnTop +ToolWindow", "Выбор пресета")
        g.SetFont("s10", "Segoe UI")
        g.Add("Text", "x10 y10 w280", "Выберите пресет для применения:")
        ddl := g.Add("DropDownList", "x10 y36 w280", names)
        try ddl.Choose(1)
        btnOk := g.Add("Button", "x10 y72 w100 h28", "OK")
        btnCancel := g.Add("Button", "x120 y72 w100 h28", "Отмена")
        btnOk.OnEvent("Click", (*) => UdpApiGui._PresetPickOk(ddl, g))
        btnCancel.OnEvent("Click", (*) => g.Destroy())
        g.OnEvent("Close", (*) => g.Destroy())
        hwnd := g.Hwnd
        g.Show("w300 h112")
        while WinExist("ahk_id " hwnd)
            Sleep(50)
        return UdpApiGui._PresetPickResult
    }

    static _PresetPickOk(ddl, g) {
        txt := ""
        try txt := ddl.Text
        UdpApiGui._PresetPickResult := txt
        g.Destroy()
    }

    ; ========================================================================
    ;  Новое: массовое изменение параметров группы
    ; ========================================================================
    ; ========================================================================
    ;  Новое: просмотр логов из админки
    ; ========================================================================
    static ShowLogViewer() {
        startDir := A_ScriptDir "\Logs"
        try {
            settDir := UdpApiServerSettings.Get("LogDir", "")
            if (settDir != "")
                startDir := settDir
        }
        if !DirExist(startDir) {
            try {
                if (UdpApiGui.SelectedIdx >= 1 && UdpApiGui.SelectedIdx <= UdpApiClients.Clients.Length) {
                    cLog := UdpApiClients.Clients[UdpApiGui.SelectedIdx].log_dir
                    if (cLog != "" && DirExist(cLog))
                        startDir := cLog
                }
            }
        }
        if !DirExist(startDir)
            startDir := A_ScriptDir

        g := Gui("+AlwaysOnTop +ToolWindow", "Просмотр логов")
        g.SetFont("s10", "Segoe UI")
        g.Add("Text", "x10 y10 w70", "Папка:")
        edDir := g.Add("Edit", "x85 y10 w430 h24", startDir)
        btnBrowse := g.Add("Button", "x520 y10 w34 h24", "...")
        g.Add("Text", "x10 y42 w200", "Файлы логов (*.log, *.txt):")
        fileLv := g.Add("ListView", "x10 y64 w250 h380", ["Файл", "Изменён"])
        fileLv.ModifyCol(1, 160)
        fileLv.ModifyCol(2, 80)
        edView := g.Add("Edit", "x270 y64 w284 h380 ReadOnly VScroll HScroll Multi")
        try edView.SetFont("s9", "Consolas")
        g.SetFont("s10", "Segoe UI")
        btnRefreshFiles := g.Add("Button", "x10 y450 w120 h28", "Обновить список")
        btnRefreshContent := g.Add("Button", "x136 y450 w120 h28", "Обновить текст")
        btnOpenFolder := g.Add("Button", "x270 y450 w150 h28", "Открыть папку")
        btnClose := g.Add("Button", "x430 y450 w120 h28", "Закрыть")

        btnBrowse.OnEvent("Click", (*) => UdpApiGui._LogViewerBrowse(edDir, fileLv))
        btnRefreshFiles.OnEvent("Click", (*) => UdpApiGui._LogViewerScan(Trim(edDir.Value), fileLv))
        fileLv.OnEvent("ItemSelect", (ctrl, row, isSel) => UdpApiGui._LogViewerLoad(fileLv, edView, row, isSel))
        fileLv.OnEvent("DoubleClick", (ctrl, row) => UdpApiGui._LogViewerLoad(fileLv, edView, row, 1))
        btnRefreshContent.OnEvent("Click", (*) => UdpApiGui._LogViewerReload(edView))
        btnOpenFolder.OnEvent("Click", (*) => UdpApiGui._LogViewerOpenFolder(Trim(edDir.Value)))
        btnClose.OnEvent("Click", (*) => g.Destroy())
        g.OnEvent("Close", (*) => g.Destroy())

        UdpApiGui._LogViewerScan(startDir, fileLv)
        g.Show("w570 h490")
    }

    static _LogViewerBrowse(edDir, fileLv) {
        chosen := DirSelect(edDir.Value, , "Выберите папку с логами")
        if (chosen == "")
            return
        edDir.Value := chosen
        UdpApiGui._LogViewerScan(chosen, fileLv)
    }

    static _LogViewerScan(dir, fileLv) {
        try fileLv.Delete()
        UdpApiGui._LogViewerFiles := []
        if !DirExist(dir)
            return
        files := []
        try {
            Loop Files, dir "\*.log"
                files.Push({name: A_LoopFileName, time: A_LoopFileTimeModified, full: A_LoopFileFullPath})
            Loop Files, dir "\*.txt"
                files.Push({name: A_LoopFileName, time: A_LoopFileTimeModified, full: A_LoopFileFullPath})
        }
        n := files.Length
        i := 2
        while (i <= n) {
            j := i
            while (j > 1 && files[j-1].time < files[j].time) {
                tmp := files[j-1]
                files[j-1] := files[j]
                files[j] := tmp
                j--
            }
            i++
        }
        for f in files
            try fileLv.Add("", f.name, f.time)
        UdpApiGui._LogViewerFiles := files
    }

    static _LogViewerLoad(fileLv, edView, row, isSel := 1) {
        if (row == 0 || !isSel)
            return
        files := UdpApiGui._LogViewerFiles
        if !IsObject(files) || (row < 1) || (row > files.Length)
            return
        path := files[row].full
        UdpApiGui._LogViewerCurrentPath := path
        UdpApiGui._LogViewerReadTail(path, edView)
    }

    static _LogViewerReload(edView) {
        path := UdpApiGui._LogViewerCurrentPath
        if (path == "")
            return
        UdpApiGui._LogViewerReadTail(path, edView)
    }

    static _LogViewerReadTail(path, edView) {
        maxBytes := 300000
        try {
            f := FileOpen(path, "r", "UTF-8")
            if !IsObject(f) {
                edView.Value := "(не удалось открыть файл)"
                return
            }
            sz := f.Length
            if (sz > maxBytes)
                f.Seek(sz - maxBytes, 0)
            text := f.Read()
            f.Close()
            if (sz > maxBytes)
                text := "... (показан конец файла) ...`r`n" text
            edView.Value := text
        } catch as e {
            try edView.Value := "Ошибка чтения файла: " e.Message
        }
    }

    static _LogViewerOpenFolder(dir) {
        if DirExist(dir) {
            try Run("explorer.exe `"" dir "`"")
        } else {
            MsgBox("Папка не найдена: " dir, "Ошибка", 48)
        }
    }

    ; ========================================================================
    ;  Новое: экспорт / импорт конфигурации клиента (JSON)
    ; ========================================================================
    static _ExportClientConfig() {
        idx := UdpApiGui.SelectedIdx
        if (idx < 1 || idx > UdpApiClients.Clients.Length) {
            MsgBox("Выберите клиента для экспорта", "Ошибка", 48)
            return
        }
        client := UdpApiClients.Clients[idx]
        data := Map()
        data["export_format"] := "UdpApiClient/2"
        data["name"] := client.name
        data["token"] := client.token
        data["port"] := client.port
        data["priority"] := client.priority
        data["priority_quota"] := client.priority_quota
        data["rate_limit"] := client.rate_limit
        data["rate_burst"] := client.rate_burst
        data["session_timeout"] := client.session_timeout
        data["cache_screens"] := client.cache_screens
        data["allow_override_user"] := client.allow_override_user ? 1 : 0
        data["screenshot_cursor_max_width"] := client.screenshot_cursor_max_width
        data["screenshot_cursor_max_height"] := client.screenshot_cursor_max_height
        data["screenshot_cursor_width_unit"] := client.screenshot_cursor_width_unit
        data["screenshot_cursor_height_unit"] := client.screenshot_cursor_height_unit
        data["context_mode"] := client.context_mode

        permsArr := []
        for p in client.permissions
            permsArr.Push(p)
        data["permissions"] := permsArr

        blockedArr := []
        for k in client.blocked_keys
            blockedArr.Push(k)
        data["blocked_keys"] := blockedArr

        rulesArr := []
        try {
            for rule in client.context_rules {
                ruleMap := Map()
                ruleMap["context"] := rule.context
                ruleMap["enabled"] := rule.enabled ? 1 : 0
                rulesArr.Push(ruleMap)
            }
        }
        data["context_rules"] := rulesArr

        ; Примечание: пути (dir/dir_cache_screen/log_dir) сознательно не
        ; экспортируются как "переносимые" — при импорте они создаются заново,
        ; уникальные для нового клиента.

        json := UdpApiJson.Encode(data)
        defaultName := "client_" client.name "_export.json"
        savePath := FileSelect("S", A_ScriptDir "\" defaultName, "Экспорт конфигурации клиента", "JSON (*.json)")
        if (savePath == "")
            return
        try {
            if FileExist(savePath)
                FileDelete(savePath)
            FileAppend(json, savePath, "UTF-8")
            MsgBox("Конфигурация клиента экспортирована в файл:`n" savePath, "Экспорт завершён", 64)
        } catch as e {
            MsgBox("Не удалось сохранить файл экспорта.`n" e.Message, "Ошибка", 48)
        }
    }

    static _ImportClientConfig() {
        if !UdpApiGui._RequireUnlocked()
            return
        path := FileSelect(, A_ScriptDir, "Импорт конфигурации клиента", "JSON (*.json)")
        if (path == "")
            return
        content := ""
        try {
            content := FileRead(path, "UTF-8")
        } catch as e {
            MsgBox("Не удалось прочитать файл.`n" e.Message, "Ошибка", 48)
            return
        }
        data := UdpApiJson.Parse(content)
        if !IsObject(data) || (Type(data) != "Map") || !data.Has("name") {
            MsgBox("Файл повреждён или не является экспортом конфигурации клиента.", "Ошибка", 48)
            return
        }

        importedName := data.Has("name") ? data["name"] : "ImportedClient"
        finalName := importedName
        n := 1
        while (UdpApiClients.FindByName(finalName) != "") {
            n++
            finalName := importedName "_" n
        }
        suggestedPort := 0
        if data.Has("port")
            suggestedPort := UdpApiGui._SafeInt(data["port"], 0)
        finalPort := suggestedPort
        if (finalPort <= 0 || UdpApiClients.PortInUse(finalPort))
            finalPort := UdpApiClients.GetFreePort()

        res := MsgBox(
            "Импортировать клиента как «" finalName "» на порту " finalPort "?`n"
            . "Токен и папки клиента будут созданы заново — уникальные для нового клиента.",
            "Импорт клиента", "YesNo Icon?"
        )
        if (res == "No")
            return

        token := UdpApi._CryptRandomHex(32)
        client := UdpApiClients._DefaultClient(finalName, token, finalPort)

        if data.Has("priority")
            client.priority := UdpApiGui._SafeInt(data["priority"], client.priority)
        if data.Has("priority_quota")
            client.priority_quota := UdpApiGui._SafeInt(data["priority_quota"], client.priority_quota)
        if data.Has("rate_limit")
            client.rate_limit := UdpApiGui._SafeNum(data["rate_limit"], client.rate_limit)
        if data.Has("rate_burst")
            client.rate_burst := UdpApiGui._SafeInt(data["rate_burst"], client.rate_burst)
        if data.Has("session_timeout")
            client.session_timeout := UdpApiGui._SafeInt(data["session_timeout"], client.session_timeout)
        if data.Has("cache_screens")
            client.cache_screens := UdpApiGui._SafeInt(data["cache_screens"], client.cache_screens)
        if data.Has("allow_override_user")
            client.allow_override_user := (UdpApiGui._SafeInt(data["allow_override_user"], 0) != 0)
        if data.Has("screenshot_cursor_max_width")
            client.screenshot_cursor_max_width := UdpApiGui._SafeInt(data["screenshot_cursor_max_width"], client.screenshot_cursor_max_width)
        if data.Has("screenshot_cursor_max_height")
            client.screenshot_cursor_max_height := UdpApiGui._SafeInt(data["screenshot_cursor_max_height"], client.screenshot_cursor_max_height)
        if data.Has("screenshot_cursor_width_unit")
            client.screenshot_cursor_width_unit := String(data["screenshot_cursor_width_unit"])
        if data.Has("screenshot_cursor_height_unit")
            client.screenshot_cursor_height_unit := String(data["screenshot_cursor_height_unit"])
        if data.Has("context_mode")
            client.context_mode := String(data["context_mode"])

        if data.Has("permissions") && IsObject(data["permissions"]) {
            client.permissions := []
            for p in data["permissions"]
                client.permissions.Push(String(p))
        }
        if data.Has("blocked_keys") && IsObject(data["blocked_keys"]) {
            client.blocked_keys := []
            for k in data["blocked_keys"]
                client.blocked_keys.Push(String(k))
        }
        if data.Has("context_rules") && IsObject(data["context_rules"]) {
            client.context_rules := []
            for rawRule in data["context_rules"] {
                if !IsObject(rawRule)
                    continue
                client.context_rules.Push({
                    context: rawRule.Has("context") ? String(rawRule["context"]) : "",
                    enabled: rawRule.Has("enabled") ? (UdpApiGui._SafeInt(rawRule["enabled"], 1) != 0) : true
                })
            }
        }

        UdpApiClients.Clients.Push(client)
        UdpApiClients.EnsureClientDirs(client)
        UdpApiClients.SaveClients()
        UdpApi._OpenSocket(finalPort)
        UdpApiPermissions.InvalidateCache(finalName)

        UdpApiGui._SelectNewClient()
        MsgBox("Клиент «" finalName "» импортирован.", "Импорт завершён", 64)
    }
}
