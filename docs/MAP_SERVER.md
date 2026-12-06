# MAP_SERVER — карта UDP API ПОСЛЕ урезания

Состояние: порезано (13 224 → 8 207 строк по Udp*.ahk). Оригиналы: `_backup_original/`.

## Что осталось
1. Всё ядро (не тронуто).
2. Скриншоты (full/window/client/area/cursor) с правами и контекст-whitelist.
3. Права клиентов.
4. Семантические ключи: `set_binding`, `exec_key_client`, `exec_key_main`, `set_macro`, `exec_mmf`, `macro`.
5. WinAPI и SystemInfo (по решению владельца — целиком).
6. `clients.bin` под мастер-ключом (PBKDF2 + AES + DPAPI + диалог).

## Файлы
| Файл | Состояние |
|---|---|
| UdpApiCore.ahk | сокеты (bind **127.0.0.1**), `AUTH`/`SESS`, сессии, rate limit, дедуп, очередь, `StrJoin`. Нет AUTH2/ENC, подписок, Ext, гостей, UAC-настроек |
| UdpApiCommands.ahk | роуты: macro, exec_key_client, exec_key_main, exec_mmf, set_macro, set_binding, screenshot, save_area, stop, queue_status, get, ping, winapi. GET: context, cursor_pos, permissions, folders, mmf, mmf_list, logs, stats, api_version, capabilities (урезан), lock_state, server_info, animations, client_bindings, main_bindings, clients, processes, services, system_info. FileRun только для доверенных (`trusted_only`). Скрины пишутся как `.png` |
| UdpApiClients.ahk | клиент: name, token, port, priority(+quota), rate_limit/burst, session_timeout, cache_screens, allow_override_user, dir/cache/log, permissions, blocked_keys, context_mode + context_rules{context,enabled}, screenshot_cursor_*. Старые поля при загрузке игнорируются; `allowed_contexts` конвертируется в whitelist-правила |
| UdpApiPermissions.ahk | `HasPermission` (+ алиас `CheckEffectivePermission`), `CheckWinApi`, `CheckUserConflict`, контекст (`GetActiveContext`, `CheckEffectiveContext`), `CheckScreenshotMode/ContextRestriction`, `CheckMousePermission`, `ValidateMacro`, проверки админ-окон. Нет расписаний, оверрайдов, UAC, событий |
| UdpApiServerSettings.ahk | Defaults: Queue*, MacroTimeoutMs, UserIdleMs, MaxPacketSize, AuthRateLimitPerMin, MaxMmfSize, KeyIterations, AutoLockMinutes, SecurityLogMaxMb, LogDir, DesktopWindowClasses, ScreenshotCursor*, Gui* (позиция окна и «поверх» теперь реально сохраняются) |
| UdpApiCrypto.ahk | только мастер-ключ/файл (сетевое шифрование удалено) |
| UdpApiLogs.ahk | без `LogAdmin` |
| UdpApiGui.ahk | 4169 → ~2400 строк. Вкладки: Общее, Лимиты, Права, Пути, Контексты. Без групп, расписаний, оверрайдов. Пресеты, экспорт/импорт (формат `UdpApiClient/2`), логи, массовое удаление/пресет, настройки сервера (2 вкладки) |
| Без изменений | Json, Path, Net, KeyDialog, SystemInfo, WinApi |
| Удалены | Subscriptions, Messaging, FileSystem, Crud (Ext отсутствовал) |

## Поток скриншота
`_HandleScreenshot` -> `_CheckPreConditions` (контекст) -> `CheckScreenshotMode` -> границы из SystemInfo -> `_FitRectToSpace`/`_CalcAnchorPos` -> `_CaptureScreenshotFile` (`.png`) -> `ConditionalMacroScreen.Capture` (ядро) -> `_CleanCache` -> `OK|id|путь`.

## Поток семантических ключей
- Запись: `set_binding|секция|ключ|значение` -> `_WriteToClientSettings` -> `Clients\<имя>\settings.ini`.
- Вызов: `exec_key_client|ключ|арг...` -> `_FindKeyInClientSettings` -> `_HandleMacro`; `exec_key_main` -> `TargetResolver.Resolve`.
- Далее: `ValidateMacro` -> `EnqueueMacro` -> `ExecuteMacroItem` -> `MacroEngine.ExecuteAndRelease`.

## Не проверялось (нет AutoHotkey в среде)
Код не запускался. Проверено статически: нет висячих ссылок на удалённые классы/методы/поля, нет дублей методов, баланс скобок равен оригиналу.

## Замечено
- `exec_key_main` через `TargetResolver.Resolve` продвигает ActionCycler — побочный эффект.
- В `Actions.ahk:553` комментарий упоминает `filerun_untrusted` (ядро не трогали).
- Права `list_clients`, `read_logs`, `read_security_logs` оставлены (GET clients/logs).

## Рефакторинг (безопасный)
- Права: единая таблица `UdpApiPermissions.Table` -> категории, порядок, риск, описания.
- Commands: `_Require(client, perm, ...)` вместо 17 копий проверки.
- GUI: общий JSON-кодек (`UdpApiJson`), `_RequireUnlocked()`, `_CtxFocused()` для правил контекста.
- Context.ahk: `FindMatchingSubProfileEntry` = первый из `...Entries`.
- Косметика: убраны «Этап N»/«Фикс:», табы -> 4 пробела (содержимое не менялось, проверено diff без учёта отступов).
- Откат: `_backup_before_refactor/`.

## Секреты и UDP
- Привязки из `secrets.bin` не отдаются клиентам: `UdpApiCommands._ExtractBindingsFromLines` пропускает строки, для которых `Secrets.IsSecretLine(rawLine)` истинно (см. `MAP_CORE.md`, раздел Secrets).
