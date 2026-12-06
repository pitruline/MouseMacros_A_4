# MouseMacros

**Переназначение кнопок мыши и клавиатуры в Windows: одна строка в текстовом файле — одно действие.**

Вставить текст, открыть папку, переключить вкладку, выполнить цепочку из десяти нажатий, нарисовать мышью жест. И всё это может быть разным в разных программах. Написано на [AutoHotkey v2](https://www.autohotkey.com/), настраивается одним файлом `settings.ini`, программировать не нужно.

> **EN:** A Windows key/mouse remapper and macro engine in AutoHotkey v2, driven by a single plain-text `settings.ini`. Per-application profiles (and per-mode sub-profiles for Blender / 3ds Max / browsers via small bridges), mouse gestures, key layers, macros with loops, image/OCR-based conditional macros, cursor animation, a localhost UDP API and a live input-diagnostics overlay. Windows only. The user guide is available in English (`docs/MouseMacros_guide_en.html`) and Russian (`docs/MouseMacros_guide.html`); comments in the code and in `settings.example.ini` are in Russian. Use at your own risk.

## Что умеет

```ini
[default]
Ctrl+Alt+M = "my.email@example.com"                     ; текст одной кнопкой
Ctrl+Alt+D = Win+r, 150, "shell:downloads", Enter       ; открыть папку «Загрузки»
Ctrl+Alt+V = Win+Up |3000| Win+Down                     ; два действия по очереди
RButton+GestureLineL = Alt+Left                         ; жест: правая кнопка + линия влево
XButton1_la = Ctrl+z                                    ; на слое: боковая кнопка = «отменить»

[chrome.exe]
RButton+GestureLineR = Ctrl+Tab                         ; в браузере тот же жест листает вкладки
```

- **Профили по программам** и **подпрофили по режимам** внутри программы (Blender, 3ds Max, сайты в браузере) через небольшие «мосты».
- **Жесты мышью** со следом за курсором.
- **Слои**: временный режим, в котором те же кнопки делают другое.
- **Макросы**: цепочки, паузы, повторы `[N]`, удержание, ввод текста, клики по координатам и по картинке на экране.
- **Условные макросы** (`.mmf`): «если на экране есть картинка/текст/число — сделай так».
- **Анимация курсора** и редактор траекторий на Python + PyQt6.
- **Пути относительно папки скрипта**: можно запускать с флешки.
- **Запуск программ и файлов** от пользователя или администратора, с политикой доверия.
- **Выравнивание «импульсных» кнопок**: макро-кнопки игровых мышей и клавиатур (в том числе F13–F24, если драйвер их эмулирует) становятся нормальными кнопками с удержанием. Для обычной клавиатуры и мыши это не нужно.
- **Пароли и секреты**: привязки с паролями можно хранить в зашифрованном `secrets.bin` (мастер-пароль + защита Windows), а не открытым текстом в `settings.ini`. Редактор: правый щелчок по значку в трее → «Секреты…». Подробнее: раздел «Пароли и секреты» в руководстве.
- **UDP API** (только `127.0.0.1`) для ИИ-агентов. В `settings.example.ini` выключен (`UdpApiEnabled = 0`).
- **InputOverlay**: отладочный оверлей, который показывает каждое нажатие и что с ним стало.

## Быстрый старт

1. Установите [AutoHotkey v2](https://www.autohotkey.com/) (именно v2).
2. Скопируйте `settings.example.ini` в `settings.ini` рядом с главным скриптом.
3. Запустите главный скрипт `MouseMacros_A_4.ahk` (двойной щелчок). Значок появится в трее.
4. Откройте `docs/MouseMacros_guide.html` в браузере (English: `docs/MouseMacros_guide_en.html`) и пройдите раздел «Первая настройка за 2 минуты».

В демо-настройках всё работает на любой клавиатуре и мыши: сочетания `Ctrl+Alt+…`, боковые кнопки мыши, колёсико и жесты правой кнопкой. После правки `settings.ini` нажмите `Ctrl+Alt+R`.

## Требования

- Windows 10 / 11
- AutoHotkey v2.0
- Для режима `url` в `[ContextRules]` (адрес сайта как контекст): библиотеки `UIA.ahk` и `UIA_Browser.ahk` из [UIA-v2](https://github.com/Descolada/UIA-v2), в репозиторий не входят
- Для редактора анимаций: Python 3 и `pip install PyQt6`

## Структура

| Путь | Назначение |
|---|---|
| `Modules/` | ядро: `Constants`, `ConfigCore`, `Profiles`, `Context`, `Actions`, `InputRouting`, `MouseActions`, `ConditionalMacros`, `Gestures*`, `CursorAnimation`, `UdpApi*`, `UiKit`, `UIAndDiagnostics`, `OverlayBridge`, `Secrets` (необязательный, `secrets.bin`) |
| `Lib/FileRun/` | отдельные скрипты: `InputOverlay.ahk` (оверлей), `TrayHide.ahk` (спрятать окно в трей) |
| `AnimEditor/` | редактор анимаций курсора (Python + PyQt6): `python AnimEditor/AnimationEditor.py` |
| `Tests/` | проверки, которые запускаются двойным щелчком (`Test_PathUtil.ahk`, `Test_RunAsUser.ahk`) |
| `docs/` | руководство пользователя (`MouseMacros_guide.html`, English: `MouseMacros_guide_en.html`) и карты модулей (`MAP_CORE.md`, `MAP_SERVER.md`) |
| `settings.example.ini` | демо-настройки |

## Безопасность

Инструмент с широкими полномочиями, поэтому:

- **InputOverlay в репозитории — безопасная версия**: видит нажатия (в том числе пароли), пока он показан на экране, но ничего не пишет на диск (ни журнала, ни дампов, ни снимков в буфер), а при скрытии (`Ctrl+F12`) забывает всё и перестаёт их обрабатывать. Расширенная отладочная версия с записью в файл в репозиторий не входит.
- **UDP API** слушает только `127.0.0.1`, но выдаёт клиентам право на макросы, скриншоты и запуск файлов. Если ключ `UdpApiEnabled` не задан, API включён, поэтому в примере он выключен явно. Выдавайте минимум прав и храните мастер-пароль отдельно.
- Запуск файлов привязками требует явного разрешения типов в `FileRun` и подтверждения доверия к файлу.
- **Пароли не храните открытым текстом в `settings.ini`**: для них есть `secrets.bin` (AES-256 + DPAPI). Файл открывается только под той же учётной записью Windows на том же компьютере; забытый мастер-пароль восстановить нельзя. Привязки из секретов не отдаются по UDP API.
- Файлы `settings.ini`, `InputOverlay.ini`, `Clients/`, `trust.bin`, `secrets.bin`, логи и дампы содержат личные данные и исключены через `.gitignore`.
- Антивирусы и античиты могут считать такие скрипты подозрительными. В играх с античитом не используйте.

Проект поставляется «как есть», без гарантий.

## Лицензия

[MIT](LICENSE)
