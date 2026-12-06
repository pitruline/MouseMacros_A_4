# MAP_CORE — карта ядра MouseMacros (ВСЁ ОСТАЁТСЯ)

Составлено по присланным файлам. Главного скрипта (с Config.Load и т.д.) и библиотеки UIA_Browser у меня нет.

## Порядок загрузки (логический)
Constants -> ConfigCore -> Profiles -> Context -> ActionCycler -> Actions -> MouseActions -> ConditionalMacros -> Gestures -> GestureTrace -> GestureSafety -> CursorAnimation -> InputRouting -> OverlayBridge -> UIAndDiagnostics

## Файлы и классы

### Constants.ahk
- `Timing` — все тайминги; `LoadOverrides()` читает [Settings] (WheelReleaseMs, ClickHoldMs, KeyBounceMs, KeyUpGuard, Gesture*Ms).
- `Mode` — строковые режимы: Click, Hold, Macro, TypeText, FileRun, MouseClick, ConditionalMacro.

### ConfigCore.ahk
- `IniFile` — свой парсер settings.ini: `Load`, `GetLines(section)`, `GetSectionNames`, `GetValue(section,key,def)`.
- `Config` — `Settings` (Map), `InputKeys`, `InputDebounces`, `ProgramPaths`, `ContextRules` (url | udp:порт), `FileRunSet`; `Load()` и `_Load*`; `_ReadBool/_ReadInt/_ReadNumber`.
- `PathSpec.Parse` — разбор `user:`/`admin:`/`,0|1`.
- `MacroTexts` — хранилище текстов в кавычках (`__TXT_n__`), `ExtractFromLine`.

### Profiles.ahk
- `ProfileStore` — `Profiles`, `SubProfiles` (секции `[exe : контекст]`), `Options` (NoDefaultProfiles, NoGestureDefaultProfiles, TextCtrl_v, KeyUpGuard); `Load`, `_ParseSectionBody` (склейка строк через `\`), `GetEffectiveOptions`, `IsPolicyDisabledForSuffix`, предупреждения о дублях и сиротах.
- `KeyCombo` — `Normalize`, `Parse`, `ToAhkHotkeySyntax`, `SpecialKeyName`.
- `Layers` — слои `_la`, `_lb2`...; `ActivateOrLevelUp`, `ConsumeLevel`, таймауты.

### Context.ahk
- `UdpContext` — ВНИМАНИЕ: это ядровая штука (внешняя программа шлёт строку контекста на UDP-порт из [ContextRules] `udp:порт`), НЕ серверное API. Сообщение 0x8001. Оставляем.
- `UrlContext` — URL браузера через UIA_Browser.
- `ContextResolver` — `FindMatchingSubProfileEntry(ies)`, `GetCurrentOptions`, `GetEffectiveKeyUpGuard`, `_GetContextString`.
- `TargetResolver` — `Resolve(кнопка)` (слои, подпрофили, default, ActionCycler), `ParseSpec(raw)` определяет Mode, `BuildHeldModifierPrefix`.

### ActionCycler.ahk
- `Resolve`, `_SplitTopLevel` (разделители `|арг|`), `_ShouldReset`, `ResetAll`.

### Actions.ahk
- `KeySender` — отправка клавиш, модификаторы, маска меню (`SendMenuMask`), сторож залипших модификаторов (`ModWatchdog*`), `SetupUpGuards`.
- `AppLauncher` — `TryActivate`, `Launch`, `RunWithMode`.
- `FileRunner` — `TryRun(path, runMode, trustPolicy)`; политики interactive | allow_untrusted | trusted_only. `FileHasher`, `TrustStore` (DPAPI, trust.bin), `FileRunConfirm`.
- `MacroEngine` — `ParseLine`, `SplitString`, `ParseStep`, `Execute`, `ExecuteAndRelease` (+OverlayBridge), `RunSpec`, маркеры циклов `[Nx..]`, `(клавиша)down/up`, `ReleaseAllMacroHeld`.
- `ActionDispatcher.Dispatch` — выбор исполнения по Mode.

### InputRouting.ahk
- `MouseRouter` — кнопки мыши без жестов (states, debounce, release timer).
- `InputRouter` — импульсные клавиши (F13...), «реальные» клавиши, колесо, слои-триггеры, `StopAllRunningMacros`, `HardResetMouse`, `AddActiveProfile/SubProfile`, `_ExecuteSpecialCommandIfAny`.

### MouseActions.ahk
- `MouseClickSpec` (парсер `Mouse(...)`, картинки, `Anim=`), `MouseImageSearch` (ImageSearch, GDI+ размеры), `MouseClickAction` (`ExecuteSpec`, `_GetAreaRect`), `MousePosTool` (подсказка позиции, копирование координат, область), `CopyMenu`.

### ConditionalMacros.ahk
- `ConditionalMacros` (папка .mmf, OCR-настройки), `ConditionalMacroSpec/Parser/Action/Executor/Conditions/Image/Ocr/Vars/Math`.
- `ConditionalMacroScreen.Capture(x,y,w,h,path)` — ЗАХВАТ ЭКРАНА (GDI+). Сервер использует его для скриншотов. ВАЖНО: оставить.

### Gestures.ahk
- `Json` (ядровой парсер JSON для .anim, не путать с UdpApiJson), `PatternConstructor`, `GestureMath`, `GestureStore`, `GestureKey`, `GestureResolver`, `GestureActions`, `GestureEngine`.

### GestureSafety.ahk / GestureTrace.ahk
- `GestureSafety` — сброс залипаний при смене окна. `GestureTrace` — прозрачное окно следа жеста и кисти анимации.

### CursorAnimation.ahk (анимация курсора, v7)
- `CursorAnimator`: `Load/ReloadOne`, `Animate(from,to,ms,name,st,button)`, `_ComputePosition`, кривые (`_EvaluateCurve`, arc-length), профиль скорости (`_BuildVelocityTable`), «Поступь» (`_BuildProgressTable`), модификаторы (noise/jerk/tremor/overshoot/drift/hesitation/stride/inertia), кисть и зажатие кнопки по сегментам.
- Зависит: `Json.Parse`, `Config.Settings` (AnimFolder, AnimDefaultMs, AnimFps), `GestureTrace`. Вызывается из `MouseClickAction._ExecuteOne` и `MacroEngine._RunStepsWithMarkers` (pendingAnimDuration).

### UIAndDiagnostics.ahk
- `UI` (подсказки, трей), `Logger` (Lib\log\mousemacros.log), `ConfigValidator`.

### OverlayBridge.ahk
- UDP-мост ядро -> оверлей (34599). `Route/Rel/MacroStart/MacroEnd/StepOf/Layer/Gest/Stop/Safe`, `StateTick`. Отдельная от сервера вещь.

### InputOverlay.ahk + .ini
- Автономный оверлей, с ядром не связан кодом. Трогать не надо.

## Связки ядро <-> сервер (важно при резке)
- Ядро знает о сервере только так: `OverlayBridge._BuildState` читает `UdpApi.Queue/QueueRunning` под `IsSet` (безопасно); `st.fileRunPolicy` в `MacroEngine._RunFileRun`; `UdpApiEnabled` в settings.ini.
- Сервер использует ядро: `Logger`, `IniFile`, `Config`, `MacroEngine` (SplitString, ExecuteAndRelease, ReleaseAllMacroHeld), `MacroTexts`, `TargetResolver.Resolve`, `ContextResolver`, `ProfileStore`, `FileHasher`, `TrustStore`, `ConditionalMacroScreen.Capture`, `MouseImageSearch`.
- `StrJoin()` определена в конце UdpApiCore.ahk. Ядро её, судя по присланному, не использует, но при резке её надо сохранить, если останется что-то из сервера.

## Замеченное по ходу (не правил)
- Скриншоты сохраняются как `.jpg`, но в `ConditionalMacroScreen.Capture` стоит CLSID `557CF406-...` — это энкодер PNG. Файлы по факту PNG с расширением jpg. Кандидат на правку.

## Добавлено после рефакторинга
- InputRouting: `[Settings] ScopedRealKeys` (1 по умолчанию, 0 = как раньше). `InputRouter.BuildRealKeyScope/ShouldCaptureRealKey` + `HotIf` для «настоящих» клавиш: перехват только в окнах, где у клавиши есть привязка (или в [default], или активен слой, или клавиша уже зажата).
- Logger: создаёт папку лога, при ошибке пишет в %TEMP%, ротация >1 МБ, `Info`, `Once`, `Startup()` (сводка среды + GestureTrace.SelfTest). Выключатель: `[Settings] StartupDiag=0`.
- GestureTrace: ошибки UpdatePoint больше не глотаются молча (в лог один раз), `SelfTest()`.

## UiKit.ahk (единый стиль окон, как InputOverlay)
Подключается из UIAndDiagnostics.ahk: `#Include *i %A_LineFile%\..\UiKit.ahk`.
- `UiTheme` — палитра (Bg 1A1A2E, Border 444466, Core 5BC8FF, Ok 5ADB8A, Warn FF5555, Mix FFE000).
- `UiGdip`, `UiPanel` — GDI+ и layered-окно.
- `Toast` — плавные подсказки: `Show(text,id,ms,x,y,kind)`, `Menu(...)`, `Rich(...)`, `Hide(id)`. id = слот (как индекс ToolTip). Выключатель `[Settings] UiTips=0` (вернуть штатные ToolTip). При любой ошибке — откат на ToolTip.
- `UiDialog` — тёмные диалоги: `MsgBox(text,title,опции)` (замена MsgBox), `Show({...})` (FileRun-подтверждение с чекбоксом). При ошибке — штатный MsgBox.
Заменены: все ToolTip/MsgBox в ядре, меню копирования координат (CopyMenu), плашка позиции курсора, диалог FileRunConfirm.
Не тронуто: окно админки UdpApiGui (нативные ListView/Tab), меню трея, прямоугольник выделения области, MsgBox внутри InputOverlay.ahk (отдельный процесс).

## CursorAnimation: исправления модификаторов
- hesitation теперь с окном у концов; u(0)=0 и u(1)=1 закреплены (старт строго в A, финиш строго в B).
- Сид модификатора = его позиция в файле (`m.idx`), не зависит от фильтра path/speed и наличия stride.
- Кадры привязаны к QPC: общая длительность равна заданной (раньше росла на время MouseMove и Sleep).
- tremor: частота ограничена ~0.4 периода на кадр (иначе алиасинг -> «рваная» дрожь на коротких анимациях).
- inertia: пролёт зависит от скорости подхода (на входе в окно), а не от затухшей скорости у точки B.

## Пути и запуск (блок J/K)
- `PathUtil` (ConfigCore.ahk): `Resolve(p, base)` — относительные пути от `A_ScriptDir` (`scripts\a.exe`, `..\x`, `\x` = от корня диска скрипта, `/`, `%VAR%`, UNC и `C:\` без изменений; пусто = папка скрипта); `ResolveProgram(p)` — для запуска (голое имя берётся из папки скрипта, если файл там есть, иначе как есть для PATH); `IsAbsolute/IsPathLike/IsInside/RelativeToScript/Canon`.
- `Launcher` (Actions.ahk): единый запуск `Run(program,args,mode,cwd)` -> `{ok,reason}`. mode ""/"user"/"admin". «user» при админ-скрипте — через `Shell.Application` рабочего стола (аргументы и cwd передаются штатно, Проводник больше не открывается вместо программы); если не вышло — `AskElevatedFallback` (окно UiDialog: «Остановить» по умолчанию / «Продолжить от админа»). `AppLauncher.RunWithMode` и `FileRunner._RunTarget` делегируют ему.
- Относительные пути: FileRun (`'filerun.exe'`, `'scripts\filerun.exe'`), `[ProgramPaths]`, `EditorPath`, `F13 = scripts\tool.exe` (ahk_exe по полному пути; не описанный в ProgramPaths путь к существующему файлу запускается), OCR external, папки анимаций/жестов/макросов/картинок/UDP-клиентов.
- Суффикс запуска: `'путь' 0|1` и `'путь', 0|1` (F-клавиша); в макросах (шаги через запятую) только `'путь' 0|1`; `,0|,1` и `user:/admin:` — в `EditorPath` и `[ProgramPaths]`.
- Доверие (`TrustStore`): файлы внутри папки скрипта хранятся по ключу `@\относительный\путь` (строчными) — смена буквы флешки не сбрасывает доверие; прочие — по полному пути; старые записи с полным путём продолжают читаться. `trust.bin` по-прежнему DPAPI (привязан к пользователю/ПК).
- Тесты (запускать на Windows): `Test_PathUtil.ahk`, `Test_RunAsUser.ahk`.

## Secrets (необязательный модуль, `Modules/Secrets.ahk`)
- Подключается из `ConfigCore.ahk` через `#Include *i`; `IniFile.Load` вызывает `Secrets.Merge(content)`. Нет модуля или `secrets.bin` — поведение прежнее.
- Файл `secrets.bin` рядом со скриптом: текст в формате `settings.ini` (только профильные секции; `[Settings]`, `[Input]`, `[ProgramPaths]`, `[ContextRules]` пропускаются, см. `Secrets.Reserved`). Шифрование: мастер-пароль → PBKDF2-SHA256 (200 000 итераций) → AES-256-CBC → DPAPI пользователя; HMAC-SHA256 для целостности. Расшифрованное — только в памяти.
- Склейка (`_Glue`): строки встают сразу под заголовком одноимённой секции `settings.ini` (порядок секций не меняется, у парсера побеждает последний дубль, т.е. `settings.ini`); секции, которых нет, — в конец. Секретная строка, перекрытая `settings.ini`, отбрасывается (иначе её показало бы окно «Дубликаты»). Строки запоминаются в `Secrets.SecretLines`; `Secrets.IsSecretLine(line)` используется в `UdpApiCommands._ExtractBindingsFromLines`, чтобы не отдавать их по UDP.
- Пароль спрашивается при запуске. Для «Перезапустить» ключ передаётся через переменную среды `MM_SECRETS_SESSION` (DPAPI + энтропия); выключатель `[Settings] SecretsRememberOnReload = 0`.
- Редактор: пункт трея «Секреты…» (`Secrets.OpenEditor`, ставится `_InstallTray` после `UI.SetupTray`), при открытии всегда запрашивает пароль; кнопки «Сохранить», «Сохранить и перезапустить», «Сменить пароль». Новое содержимое применяется после перезапуска.
- `*.bin` в `.gitignore`: `secrets.bin` и `trust.bin` не попадают в git.
