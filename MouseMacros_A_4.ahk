#Warn All, OutputDebug
; ============================================================================
;  MouseMacros_A_4.ahk — точка входа
; ============================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
#MaxThreadsPerHotkey 3
A_MaxHotkeysPerInterval := 500
A_MenuMaskKey := "vk07" 
ProcessSetPriority("High")

#Include *i %A_ScriptDir%\Lib\UIA.ahk
#Include *i %A_ScriptDir%\Lib\UIA_Browser.ahk

#Include %A_ScriptDir%\Modules\Constants.ahk
#Include %A_ScriptDir%\Modules\ConfigCore.ahk
#Include %A_ScriptDir%\Modules\Profiles.ahk
#Include %A_ScriptDir%\Modules\ActionCycler.ahk
#Include %A_ScriptDir%\Modules\Context.ahk
#Include %A_ScriptDir%\Modules\Actions.ahk
#Include %A_ScriptDir%\Modules\MouseActions.ahk
#Include %A_ScriptDir%\Modules\InputRouting.ahk
#Include %A_ScriptDir%\Modules\UIAndDiagnostics.ahk
#Include %A_ScriptDir%\Modules\OverlayBridge.ahk
#Include %A_ScriptDir%\Modules\GestureTrace.ahk
#Include %A_ScriptDir%\Modules\Gestures.ahk
#Include %A_ScriptDir%\Modules\GestureSafety.ahk
#Include %A_ScriptDir%\Modules\ConditionalMacros.ahk
#Include *i %A_ScriptDir%\Modules\CursorAnimation.ahk

; UDP API: Core подключает базовые модули.
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiCore.ahk

; Расширение: делегирование, реестр, планировщик, брандмауэр,
; открытие папок, Secure Approval Gate, мастер-ключ.
#Include *i %A_ScriptDir%\Modules\UDP_pp\UdpApiExtensions.ahk

Config.Load()
Timing.LoadOverrides()
Logger.Init()
OverlayBridge.Start()
ConditionalMacros.Init()
ProfileStore.Load()
ProfileStore.WarnDuplicatesIfConfigured()
ProfileStore.WarnOrphanSubProfiles()
ConfigValidator.RunAndReport(false)
Layers.SetupFromSettings()
UI.SetupTray()
GestureEngine.Discover()
InputRouter.Setup()
GestureEngine.Setup()
KeySender.SetupUpGuards()
GestureSafety.Start()

if IsSet(CursorAnimator)
    CursorAnimator.Load()

if IsSet(UdpApi) {
    if UdpApi.IsEnabled()
        UdpApi.Startup()
}

Bootstrap_StartContextProviders()
OverlayBridge.Ready()

OnExit((*) => UdpContext.Shutdown())
OnExit((*) => UdpApiSecurityShutdown())

Bootstrap_StartContextProviders() {
    needsUIA := false

    for exeKey, rule in Config.ContextRules {
        if (rule.type == "udp")
            UdpContext.Start(rule.port)
        else if (rule.type == "url")
            needsUIA := true
    }

    if needsUIA {
        try {
            dummy := UIA_Browser
        } catch {
            MsgBox(
                "В settings.ini настроен контекст 'url' (подпрофили по домену браузера),`n"
                . "но библиотека UIA-v2 не найдена в папке Lib.`n`n"
                . "Скачайте 2 файла и положите рядом со скриптом в подпапку Lib:`n"
                . "https://github.com/Descolada/UIA-v2/blob/main/Lib/UIA.ahk`n"
                . "https://github.com/Descolada/UIA-v2/blob/main/Lib/UIA_Browser.ahk`n`n"
                . "Без них подпрофили по домену браузера работать не будут —`n"
                . "остальной скрипт при этом работает как обычно.",
                "MouseMacros",
                "Iconx"
            )
        }
    }
}

UdpApiSecurityShutdown() {
    if IsSet(UdpApiCrypto)
        UdpApiCrypto.ClearCachedKey()
}