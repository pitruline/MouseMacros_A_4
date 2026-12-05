# -*- coding: utf-8 -*-
"""Утилиты: математика, шум, цвета, переводы, стили."""
import math
from typing import Dict


# ---------- математика ----------
def clamp(v, lo, hi):
    return max(lo, min(hi, v))


def clamp01(v):
    return clamp(v, 0.0, 1.0)


def lerp(a, b, t):
    return a + (b - a) * clamp01(t)


def smoothstep(t):
    return t * t * (3 - 2 * t)


def cubic_bezier(p0, c1, c2, p1, t):
    u = 1 - t
    u2 = u * u
    t2 = t * t
    return (u2 * u * p0[0] + 3 * u2 * t * c1[0] + 3 * u * t2 * c2[0] + t2 * t * p1[0],
            u2 * u * p0[1] + 3 * u2 * t * c1[1] + 3 * u * t2 * c2[1] + t2 * t * p1[1])


def hash01(seed: int, k: int) -> float:
    n = (int(seed) * 1103515245 + int(k) * 12345 + 7) & 0xFFFFFFFF
    n = (n ^ (n >> 13)) & 0xFFFFFFFF
    n = (n * 0x5BD1E995) & 0xFFFFFFFF
    n = (n ^ (n >> 15)) & 0xFFFFFFFF
    return (n / 0xFFFFFFFF) * 2.0 - 1.0


def value_noise(seed: int, x: float, smooth: float = 1.0) -> float:
    i = math.floor(x)
    f = x - i
    a = hash01(seed, i)
    b = hash01(seed, i + 1)
    u = lerp(f, smoothstep(f), clamp01(smooth))
    return a + (b - a) * u


def endpoint_window(p: float, edge: float = 0.10) -> float:
    p = clamp01(p)
    if edge <= 0:
        return 1.0
    if p < edge:
        return smoothstep(p / edge)
    if p > 1 - edge:
        return smoothstep((1 - p) / edge)
    return 1.0


# ---------- цвета ----------
def parse_hex_color(s: str):
    s = (s or "").strip().lstrip("#")
    if len(s) == 3:
        s = "".join(ch * 2 for ch in s)
    if len(s) < 6:
        s = (s + "000000")[:6]
    try:
        r = int(s[0:2], 16)
        g = int(s[2:4], 16)
        b = int(s[4:6], 16)
    except Exception:
        r, g, b = 255, 255, 255
    return r, g, b


def rgb_to_hex(r, g, b):
    r = int(clamp(r, 0, 255))
    g = int(clamp(g, 0, 255))
    b = int(clamp(b, 0, 255))
    return "#%02x%02x%02x" % (r, g, b)


def lerp_color_hex(c1: str, c2: str, t: float) -> str:
    r1, g1, b1 = parse_hex_color(c1)
    r2, g2, b2 = parse_hex_color(c2)
    t = clamp01(t)
    return rgb_to_hex(r1 + (r2 - r1) * t, g1 + (g2 - g1) * t, b1 + (b2 - b1) * t)


def sample_gradient(colors, f: float) -> str:
    if not colors:
        return "#ffffff"
    if len(colors) == 1:
        return colors[0]
    f = clamp01(f)
    pos = f * (len(colors) - 1)
    i = int(math.floor(pos))
    if i >= len(colors) - 1:
        return colors[-1]
    t = pos - i
    return lerp_color_hex(colors[i], colors[i + 1], t)


# ---------- амплитуда ----------
AMP_MAX = 10.0
AMP_LOG_K = 5.0


def amp_to_slider(amp: float) -> int:
    norm_lin = clamp(amp / AMP_MAX, 0.0, 1.0)
    denom = math.exp(AMP_LOG_K) - 1
    norm_log = math.log(norm_lin * denom + 1) / AMP_LOG_K
    return int(round(norm_log * 1000))


def slider_to_amp(val: int) -> float:
    norm_log = clamp(val / 1000.0, 0.0, 1.0)
    denom = math.exp(AMP_LOG_K) - 1
    norm_lin = (math.exp(norm_log * AMP_LOG_K) - 1) / denom
    return norm_lin * AMP_MAX


# ---------- переводы ----------
STR: Dict[str, Dict[str, str]] = {
    "ru": {
        "app_title": "Редактор анимаций курсора",
        "file_new": "Новый", "file_save": "Сохранить", "file_save_as": "Сохранить как…",
        "file_reload": "Обновить", "file_duplicate": "Дублировать анимацию",
        "file": "Файл", "view": "Вид", "edit": "Правка",
        "lang": "Язык", "lang_ru": "Русский", "lang_en": "English",
        "dpi_scale": "Масштаб", "apply": "Применить",
        "show_path_curve": "Путь", "show_speed_curve": "Скорость",
        "smoothing": "Сглаживание",
        "modifiers": "Модификаторы", "add_modifier": "Добавить",
        "remove_modifier": "Удалить", "duplicate_modifier": "Дублировать",
        "mod_noise": "Шум", "mod_jerk": "Рывок", "mod_tremor": "Тремор",
        "mod_overshoot": "Проскок", "mod_drift": "Дрейф", "mod_hesitation": "Задержка",
        "mod_stride": "Поступь", "mod_inertia": "Инерция",
        "mod_stride_hint": "Выравнивает итоговую кривую прогресса: курсор идёт только вперёд или стоит, откат назад срезается. Режим «Всё» — действует на всю кривую и срезает выход за пределы 0…1; «Только модификаторы» — основная кривая сохраняется, правится лишь вклад модификаторов.",
        "mod_inertia_hint": "Инерционный перескок точки назначения: чем выше скорость курсора, тем дальше он пролетает мимо точки B вдоль пути. Отклонение — в процентах от диагонали экрана (минимум на нулевой скорости, максимум на пиковой).",
        "mod_coupling": "↔ скорость",
        "mod_coupling_hint": "Зависимость параметра от скорости курсора: −100 — сильнее на медленном движении, 0 — зависимости нет, +100 — сильнее на быстром.",
        "mod_amp_along": "Амплитуда вдоль",
        "mod_amp_along_hint": "Дополнительная составляющая по другой оси: для путевых модификаторов — вдоль пути (для «Проскока» — поперёк).",
        "mod_strength": "Сила",
        "mod_mode": "Режим",
        "mod_mode_all": "Всё (срезать за пределами)",
        "mod_mode_mods": "Только модификаторы",
        "mod_pct_min": "Откл. мин, % экрана",
        "mod_pct_max": "Откл. макс, % экрана",
        "mod_wrong_target": "⚠ Этот тип не действует на выбранной кривой — проигрыватель его игнорирует. Удалите его или создайте на другой кривой.",
        "mod_overshoot_path_hint": "На пути «Амплитуда» — выброс за точку B вдоль пути, «Амплитуда вдоль» — смещение поперёк.",
        "mod_scale": "Масштаб", "mod_amplitude": "Амплитуда", "mod_seed": "Seed",
        "mod_seed_fixed": "Фиксир.", "mod_seed_time": "Дата/Время",
        "mod_enabled": "Включён", "mod_name": "Название", "mod_smooth": "Сглаживание",
        "files": "Файлы анимаций", "name": "Имя", "label": "Подпись",
        "point_corner": "Угловая (ломаная)", "point_smooth": "Гладкая (Безье)",
        "point_broken": "Ломаная Безье", "point_delete": "Удалить точку",
        "point_add": "Добавить точку", "point_mode": "Режим",
        "point_locked": "Крайняя точка: позиция зафиксирована",
        "grid": "Сетка", "grid_step": "Шаг сетки", "snap_grid": "Привязка",
        "range_axes": "Диапазон осей",
        "x_min": "X мин", "x_max": "X макс", "y_min": "Y мин", "y_max": "Y макс",
        "zoom_fit": "Вписать",
        "saved": "Сохранено", "loaded": "Загружено", "duplicated": "Дублировано",
        "no_anim_folder": "Папка анимаций не найдена. Будет создана при сохранении.",
        "status_ready": "Готово", "status_editing": "Редактирование",
        "animation": "Анимация", "curve_settings": "Настройки кривых",
        "new_folder": "Новая папка", "open_folder": "Открыть папку",
        "undo": "Отменить", "redo": "Повторить",
        "point_editor": "Выделенная точка",
        "handle_in": "Манип. вход", "handle_out": "Манип. выход",
        "play": "Играть", "pause": "Пауза", "stop": "Стоп",
        "loop": "Цикл", "duration": "Длительность, мс", "reroll_seed": "Новый seed",
        "loop_delay": "Задержка цикла, мс",
        "duration_short": "Длит.", "loop_delay_short": "Пауза", "unit_ms": " мс",
        "udp_group": "UDP экспорт (AHK)", "udp_host": "Хост", "udp_port": "Порт",
        "udp_hotkey": "Хоткей", "udp_send": "Отправить по UDP",
        "udp_sent": "UDP: отправлено на ", "udp_error": "UDP: ошибка отправки",
        "udp_hint": "Отправляет служебную информацию и сырой макрос (точка A, задержка, точка B с Anim=имя). Анимация предварительно сохраняется во временный файл в папке анимаций.",
        "active_curve": "Кривая", "curve_path": "Путь", "curve_speed": "Скорость",
        "hover": "Курсор", "sel_point": "Точка",
        "files_panel": "Панель файлов", "range_panel": "Панель сетки",
        "no_anim": "Нет анимации для воспроизведения",
        "axis_path_x": "Прогресс вдоль A→B (X)", "axis_path_y": "Отклонение (Y)",
        "axis_speed_x": "Время (X: 0 → 1)", "axis_speed_y": "Прогресс (Y)",
        "mods_for": "Модификаторы кривой",
        "deviation": "Отклонение", "hybrid_weight_perp": "Гибрид поперёк (0=пропорц. 1=фикс.)",
        "fixed_deviation_perp": "Фикс. поперёк, px",
        "hybrid_weight_along": "Гибрид вдоль (0=пропорц. 1=фикс.)",
        "fixed_deviation_along": "Фикс. вдоль, px",
        "thumb_size": "Размер миниатюр", "visibility": "Видимость",
        "sorting": "Сортировка",
        "sort_name": "По имени", "sort_date": "По дате", "sort_size": "По размеру",
        "ack_waiting": "ожидание ACK…", "ack_ok": "✓ доставлено",
        "ack_fail": "✗ нет ACK (таймаут)", "invalid_hotkey": "Неверный хоткей",
        "ctx_open": "Открыть", "ctx_delete": "Удалить", "ctx_show_folder": "Показать в папке",
        "ctx_rename": "Переименовать", "ctx_duplicate": "Дублировать",
        "confirm_delete": "Удалить файл?",
        "anim_folder": "Папка анимаций", "choose_anim_folder": "Выбрать папку анимаций",
        "name_exists": "Имя уже существует", "name_empty": "Имя не может быть пустым",
        "name_invalid": "Недопустимые символы в имени",
        "brush_mode": "Режим кисти", "point_jitter": "Дрожание точек",
        "jitter_amp": "Амплитуда дрожи", "jitter_seed": "Seed дрожи",
        "curve_preset": "Фигура", "preset_none": "—", "preset_arc": "Дуга",
        "preset_sine": "Синусоида", "preset_zigzag": "Зигзаг",
        "preset_spiral": "Спираль", "preset_figure8": "Восьмёрка",
        "apply_preset": "Применить фигуру",
        "unsaved_changes": "Есть несохранённые изменения. Сохранить перед продолжением?",
        "all_saved": "Все изменения сохранены",
        # --- ключи кисти ---
        "brush_section": "Кисть",
        "brush_master": "Режим кисти (мастер)",
        "brush_unified": "Единая кисть на весь путь",
        "brush_end_fade": "Затухание после конца, мс",
        "brush_global_label": "Кисть всего пути",
        "brush_segment_label": "Кисть сегмента",
        "brush_select_hint": "Кликни по линии пути, чтобы выделить сегмент",
        "brush_enabled": "Включить кисть",
        "brush_colors": "Цвета (градиент)",
        "brush_opacity": "Прозрачность",
        "brush_width": "Толщина, px",
        "brush_growth": "Эффект роста",
        "brush_step_ms": "Мин. время, мс",
        "brush_min_dist": "Мин. дистанция, px",
        "brush_fade_life": "Время жизни следа, мс",
        "brush_width_fade": "Затухание толщины, мс",
        "brush_persist": "След остаётся при переходе",
        "brush_end_fade_override": "Затухание после конца (−1 = общее)",
        "brush_rainbow": "Радуга",
        "brush_add_color": "Добавить цвет",
        "brush_remove_color": "Убрать цвет",
        "blend_in": "Смешивание слева, %",
        "blend_out": "Смешивание справа, %",
        "preview_path": "Траектория",
        "preview_brush": "Кисть",
        "brush_color_repeat": "Повтор цвета, % ширины экрана",
        "brush_color_repeat_hint": "0 = выкл. Иначе период цветового паттерна = ширина монитора × % / 100 (в пикселях), не зависит от длины траектории.",
        "preset_apply": "Применить",
        "preset_save": "Сохранить как…",
        "preset_rename": "Переименовать",
        "preset_dup": "Дублировать",
        "preset_del": "Удалить",
        "preset_choose_folder": "Папка пресетов кисти",
        "preset_name_prompt": "Имя пресета:",
        "brush_afterlife": "Время жизни после конца, мс",
        "brush_afterlife_hint": "Сколько след остаётся полностью видимым после конца анимации, прежде чем начнёт гаснуть.",
        "brush_hold": "Зажать кнопку мыши",
        "brush_hold_hint": "На этом сегменте кнопка мыши удерживается нажатой — для мазков и перетаскивания.",
    },
    "en": {
        "app_title": "Cursor Animation Editor",
        "file_new": "New", "file_save": "Save", "file_save_as": "Save As…",
        "file_reload": "Refresh", "file_duplicate": "Duplicate Animation",
        "file": "File", "view": "View", "edit": "Edit",
        "lang": "Language", "lang_ru": "Русский", "lang_en": "English",
        "dpi_scale": "UI Scale", "apply": "Apply",
        "show_path_curve": "Path", "show_speed_curve": "Speed",
        "smoothing": "Smoothing",
        "modifiers": "Modifiers", "add_modifier": "Add",
        "remove_modifier": "Remove", "duplicate_modifier": "Duplicate",
        "mod_noise": "Noise", "mod_jerk": "Jerk", "mod_tremor": "Tremor",
        "mod_overshoot": "Overshoot", "mod_drift": "Drift", "mod_hesitation": "Hesitation",
        "mod_stride": "Stride", "mod_inertia": "Inertia",
        "mod_stride_hint": "Flattens the resulting progress curve: the cursor only moves forward or holds, backward motion is cut. Mode \"All\" applies to the whole curve and clips beyond 0…1; \"Modifiers only\" preserves the base curve and fixes only the modifiers' contribution.",
        "mod_inertia_hint": "Inertial overshoot of the destination: the faster the cursor moves, the further it flies past point B along the path. Deviation is a percentage of the screen diagonal (min at zero speed, max at peak speed).",
        "mod_coupling": "↔ speed",
        "mod_coupling_hint": "Parameter dependence on cursor speed: −100 — stronger on slow motion, 0 — no dependence, +100 — stronger at speed.",
        "mod_amp_along": "Along amplitude",
        "mod_amp_along_hint": "Extra component on the other axis: for path modifiers — along the path (for Overshoot — perpendicular).",
        "mod_strength": "Strength",
        "mod_mode": "Mode",
        "mod_mode_all": "All (clip beyond limits)",
        "mod_mode_mods": "Modifiers only",
        "mod_pct_min": "Dev min, % of screen",
        "mod_pct_max": "Dev max, % of screen",
        "mod_wrong_target": "⚠ This type has no effect on the selected curve — the player ignores it. Remove it or create it on the other curve.",
        "mod_overshoot_path_hint": "On the path, \"Amplitude\" is the overshoot past point B along the path, \"Along amplitude\" is the perpendicular offset.",
        "mod_scale": "Scale", "mod_amplitude": "Amplitude", "mod_seed": "Seed",
        "mod_seed_fixed": "Fixed", "mod_seed_time": "Date/Time",
        "mod_enabled": "Enabled", "mod_name": "Name", "mod_smooth": "Smoothing",
        "files": "Animation Files", "name": "Name", "label": "Label",
        "point_corner": "Corner (polyline)", "point_smooth": "Smooth (Bezier)",
        "point_broken": "Broken Bezier", "point_delete": "Delete point",
        "point_add": "Add point", "point_mode": "Mode",
        "point_locked": "Endpoint: position is locked",
        "grid": "Grid", "grid_step": "Grid Step", "snap_grid": "Snap",
        "range_axes": "Axis Range",
        "x_min": "X min", "x_max": "X max", "y_min": "Y min", "y_max": "Y max",
        "zoom_fit": "Fit",
        "saved": "Saved", "loaded": "Loaded", "duplicated": "Duplicated",
        "no_anim_folder": "Animations folder not found. Will be created on save.",
        "status_ready": "Ready", "status_editing": "Editing",
        "animation": "Animation", "curve_settings": "Curve Settings",
        "new_folder": "New Folder", "open_folder": "Open Folder",
        "undo": "Undo", "redo": "Redo",
        "point_editor": "Selected Point",
        "handle_in": "Handle In", "handle_out": "Handle Out",
        "play": "Play", "pause": "Pause", "stop": "Stop",
        "loop": "Loop", "duration": "Duration, ms", "reroll_seed": "Reroll seed",
        "loop_delay": "Loop delay, ms",
        "duration_short": "Dur.", "loop_delay_short": "Delay", "unit_ms": " ms",
        "udp_group": "UDP Export (AHK)", "udp_host": "Host", "udp_port": "Port",
        "udp_hotkey": "Hotkey", "udp_send": "Send via UDP",
        "udp_sent": "UDP: sent to ", "udp_error": "UDP: send error",
        "udp_hint": "Sends service info and raw macro (point A, delay, point B with Anim=name). Animation is saved to a temp file in the animations folder first.",
        "active_curve": "Curve", "curve_path": "Path", "curve_speed": "Speed",
        "hover": "Cursor", "sel_point": "Point",
        "files_panel": "Files Panel", "range_panel": "Grid Panel",
        "no_anim": "No animation to play",
        "axis_path_x": "Progress along A→B (X)", "axis_path_y": "Displacement (Y)",
        "axis_speed_x": "Time (X: 0 → 1)", "axis_speed_y": "Progress (Y)",
        "mods_for": "Curve modifiers",
        "deviation": "Deviation", "hybrid_weight_perp": "Hybrid perp. (0=prop. 1=fixed)",
        "fixed_deviation_perp": "Fixed perp., px",
        "hybrid_weight_along": "Hybrid along (0=prop. 1=fixed)",
        "fixed_deviation_along": "Fixed along, px",
        "thumb_size": "Thumbnail size", "visibility": "Visibility",
        "sorting": "Sort",
        "sort_name": "By name", "sort_date": "By date", "sort_size": "By size",
        "ack_waiting": "waiting ACK…", "ack_ok": "✓ delivered",
        "ack_fail": "✗ no ACK (timeout)", "invalid_hotkey": "Invalid hotkey",
        "ctx_open": "Open", "ctx_delete": "Delete", "ctx_show_folder": "Show in Folder",
        "ctx_rename": "Rename", "ctx_duplicate": "Duplicate",
        "confirm_delete": "Delete file?",
        "anim_folder": "Animations folder", "choose_anim_folder": "Choose animations folder",
        "name_exists": "Name already exists", "name_empty": "Name cannot be empty",
        "name_invalid": "Invalid characters in name",
        "brush_mode": "Brush mode", "point_jitter": "Point jitter",
        "jitter_amp": "Jitter amplitude", "jitter_seed": "Jitter seed",
        "curve_preset": "Shape", "preset_none": "—", "preset_arc": "Arc",
        "preset_sine": "Sine", "preset_zigzag": "Zigzag",
        "preset_spiral": "Spiral", "preset_figure8": "Figure 8",
        "apply_preset": "Apply shape",
        "unsaved_changes": "There are unsaved changes. Save before continuing?",
        "all_saved": "All changes saved",
        # --- new brush keys ---
        "brush_section": "Brush",
        "brush_master": "Brush mode (master)",
        "brush_unified": "Single brush for whole path",
        "brush_end_fade": "End fade, ms",
        "brush_global_label": "Whole-path brush",
        "brush_segment_label": "Segment brush",
        "brush_select_hint": "Click the path line to select a segment",
        "brush_enabled": "Enable brush",
        "brush_colors": "Colors (gradient)",
        "brush_opacity": "Opacity",
        "brush_width": "Width, px",
        "brush_growth": "Growth effect",
        "brush_step_ms": "Min step, ms",
        "brush_min_dist": "Min distance, px",
        "brush_fade_life": "Trace lifetime, ms",
        "brush_width_fade": "Width fade, ms",
        "brush_persist": "Trace persists on transition",
        "brush_end_fade_override": "End fade override (−1 = global)",
        "brush_rainbow": "Rainbow",
        "brush_add_color": "Add color",
        "brush_remove_color": "Remove color",
        "blend_in": "Blend left, %",
        "blend_out": "Blend right, %",
        "preview_path": "Trajectory",
        "preview_brush": "Brush",
        "brush_color_repeat": "Color repeat, % of screen width",
        "brush_color_repeat_hint": "0 = off. Otherwise the color pattern period = monitor width × % / 100 (in pixels), independent of trajectory length.",
        "preset_apply": "Apply",
        "preset_save": "Save As…",
        "preset_rename": "Rename",
        "preset_dup": "Duplicate",
        "preset_del": "Delete",
        "preset_choose_folder": "Brush presets folder",
        "preset_name_prompt": "Preset name:",
        "brush_afterlife": "Afterlife, ms",
        "brush_afterlife_hint": "How long the trace stays fully visible after the animation ends before fading out.",
        "brush_hold": "Hold mouse button",
        "brush_hold_hint": "The mouse button is held down on this segment — for strokes and drags.",
    },
}

CURRENT_LANG = "ru"


def tr(key: str) -> str:
    return STR.get(CURRENT_LANG, STR["ru"]).get(key, key)


def set_lang(lang: str):
    global CURRENT_LANG
    CURRENT_LANG = lang


# ---------- стили ----------
def _check_icon_path() -> str:
    """PNG с галочкой для чекбоксов (QSS сам галочку нарисовать не умеет)."""
    try:
        import os
        import tempfile
        from PyQt6.QtGui import QGuiApplication, QPixmap, QPainter, QPen, QColor, QPolygonF
        from PyQt6.QtCore import Qt, QPointF
        if QGuiApplication.instance() is None:
            return ""
        d = os.path.join(tempfile.gettempdir(), "animation_editor_ui")
        os.makedirs(d, exist_ok=True)
        path = os.path.join(d, "check_v2.png")
        if not os.path.exists(path):
            pm = QPixmap(32, 32)
            pm.fill(Qt.GlobalColor.transparent)
            qp = QPainter(pm)
            qp.setRenderHint(QPainter.RenderHint.Antialiasing)
            pen = QPen(QColor("#FFFFFF"), 4.4)
            pen.setCapStyle(Qt.PenCapStyle.RoundCap)
            pen.setJoinStyle(Qt.PenJoinStyle.RoundJoin)
            qp.setPen(pen)
            qp.drawPolyline(QPolygonF([QPointF(8, 17), QPointF(14, 23), QPointF(24, 10)]))
            qp.end()
            pm.save(path)
        return path.replace("\\", "/")
    except Exception:
        return ""


def _arrow_icon_paths():
    """PNG-стрелки вверх/вниз для спинбоксов и комбобоксов."""
    try:
        import os
        import tempfile
        from PyQt6.QtGui import QGuiApplication, QPixmap, QPainter, QColor, QPolygonF, QBrush
        from PyQt6.QtCore import Qt, QPointF
        if QGuiApplication.instance() is None:
            return "", ""
        d = os.path.join(tempfile.gettempdir(), "animation_editor_ui")
        os.makedirs(d, exist_ok=True)
        out = []
        for name, pts in (("arrow_up_v2.png", [(8, 20), (16, 11), (24, 20)]),
                          ("arrow_down_v2.png", [(8, 12), (16, 21), (24, 12)])):
            path = os.path.join(d, name)
            if not os.path.exists(path):
                pm = QPixmap(32, 32)
                pm.fill(Qt.GlobalColor.transparent)
                qp = QPainter(pm)
                qp.setRenderHint(QPainter.RenderHint.Antialiasing)
                qp.setPen(Qt.PenStyle.NoPen)
                qp.setBrush(QBrush(QColor("#9AA0A6")))
                qp.drawPolygon(QPolygonF([QPointF(x, y) for x, y in pts]))
                qp.end()
                pm.save(path)
            out.append(path.replace("\\", "/"))
        return out[0], out[1]
    except Exception:
        return "", ""


def build_style(scale: float = 1.0) -> str:
    fs_main = max(8, round(12 * scale))
    fs_sec = max(9, round(13 * scale))
    fs_hint = max(7, round(10 * scale))
    chk = _check_icon_path()
    chk_img = f"image: url({chk});" if chk else ""
    up_ic, down_ic = _arrow_icon_paths()
    up_img = f"image: url({up_ic});" if up_ic else ""
    down_img = f"image: url({down_ic});" if down_ic else ""
    return f"""
QMainWindow, QWidget {{ background: #202124; color: #DADCE0; font-size: {fs_main}px; }}
QLabel, QCheckBox, QRadioButton {{ background: transparent; }}
QToolTip {{ background: #2A2B2E; color: #DADCE0; border: 1px solid #5F6368; padding: 3px 5px; }}
QToolBar {{ background: #2A2B2E; border: none; border-bottom: 1px solid #3A3B3E; spacing: 4px; padding: 3px 6px; }}
QToolBar QToolButton, QToolBar QPushButton {{ background: #35363A; border: 1px solid #4A4B4F; border-radius: 4px; padding: 4px 10px; color: #DADCE0; }}
QToolBar QToolButton:hover, QToolBar QPushButton:hover {{ background: #424347; }}
QToolBar QToolButton:disabled {{ color: #6B7075; background: #2C2D30; }}
QMenuBar {{ background: #2A2B2E; color: #DADCE0; border-bottom: 1px solid #3A3B3E; }}
QMenuBar::item {{ padding: 4px 10px; background: transparent; }}
QMenuBar::item:selected {{ background: #3C4043; }}
QMenu {{ background: #2A2B2E; color: #DADCE0; border: 1px solid #555; padding: 3px; }}
QMenu::item {{ padding: 5px 22px; }}
QMenu::item:selected {{ background: #3C4043; }}
QMenu::item:disabled {{ color: #6B7075; }}
QMenu::separator {{ height: 1px; background: #444; margin: 4px 6px; }}
QStatusBar {{ background: #2A2B2E; color: #9AA0A6; border-top: 1px solid #3A3B3E; }}
QStatusBar::item {{ border: none; }}
QSplitter::handle {{ background: #2C2D30; }}
QSplitter::handle:hover {{ background: #1A73E8; }}
QSplitter::handle:horizontal {{ width: 5px; }}
QSplitter::handle:vertical {{ height: 5px; }}
QFrame#Bar {{ background: #26272A; border: 1px solid #3F4044; border-radius: 6px; }}
QFrame#VSep {{ background: #3F4044; border: none; }}
QListWidget {{ background: #1B1C1E; border: 1px solid #3A3B3E; border-radius: 4px; outline: none; }}
QListWidget::item {{ padding: 2px; border-radius: 4px; }}
QListWidget::item:hover {{ background: #2A2B2E; }}
QListWidget::item:selected {{ background: #2E4A62; color: #FFF; }}
QScrollArea {{ border: none; background: transparent; }}
QGroupBox, QFrame#SectionFrame {{ background: #26272A; border: 1px solid #4A4B4F; border-radius: 6px; margin-top: 4px; }}
QLineEdit, QSpinBox, QDoubleSpinBox, QComboBox {{ background: #1B1C1E; border: 1px solid #4A4B4F; border-radius: 3px; padding: 3px 5px; color: #FFF; selection-background-color: #3C4043; min-height: 18px; }}
QSpinBox, QDoubleSpinBox {{ padding-right: 22px; }}
QSpinBox::up-button, QDoubleSpinBox::up-button {{ subcontrol-origin: border; subcontrol-position: top right; width: 18px; border-left: 1px solid #3F4044; border-top-right-radius: 3px; background: #2A2B2E; }}
QSpinBox::down-button, QDoubleSpinBox::down-button {{ subcontrol-origin: border; subcontrol-position: bottom right; width: 18px; border-left: 1px solid #3F4044; border-bottom-right-radius: 3px; background: #2A2B2E; }}
QSpinBox::up-button:hover, QDoubleSpinBox::up-button:hover, QSpinBox::down-button:hover, QDoubleSpinBox::down-button:hover {{ background: #3C4043; }}
QSpinBox::up-arrow, QDoubleSpinBox::up-arrow {{ {up_img} width: 9px; height: 9px; }}
QSpinBox::down-arrow, QDoubleSpinBox::down-arrow {{ {down_img} width: 9px; height: 9px; }}
QComboBox {{ padding-right: 22px; }}
QComboBox::drop-down {{ subcontrol-origin: padding; subcontrol-position: top right; width: 20px; border-left: 1px solid #3F4044; border-top-right-radius: 3px; border-bottom-right-radius: 3px; }}
QComboBox::down-arrow {{ {down_img} width: 9px; height: 9px; }}
QLineEdit:focus, QSpinBox:focus, QDoubleSpinBox:focus, QComboBox:focus {{ border: 1px solid #6B9BD1; }}
QLineEdit:disabled, QSpinBox:disabled, QDoubleSpinBox:disabled, QComboBox:disabled {{ color: #6B7075; background: #232427; }}
QComboBox QAbstractItemView {{ background: #1B1C1E; border: 1px solid #4A4B4F; selection-background-color: #2E4A62; outline: none; }}
QCheckBox {{ spacing: 6px; color: #DADCE0; }}
QCheckBox:disabled {{ color: #6B7075; }}
QCheckBox::indicator {{ width: 16px; height: 16px; border: 1px solid #5F6368; border-radius: 3px; background: #1B1C1E; }}
QCheckBox::indicator:hover {{ border-color: #8AB4F8; }}
QCheckBox::indicator:checked {{ background: #1A73E8; border-color: #1A73E8; {chk_img} }}
QCheckBox::indicator:disabled {{ background: #2A2B2E; border-color: #3F4044; }}
QSlider::groove:horizontal {{ background: #3A3B3E; height: 4px; border-radius: 2px; }}
QSlider::sub-page:horizontal {{ background: #4C78B8; border-radius: 2px; }}
QSlider::handle:horizontal {{ background: #8AB4F8; width: 14px; margin: -5px 0; border-radius: 7px; }}
QSlider::handle:horizontal:hover {{ background: #BBD3FB; }}
QSlider:disabled {{ }}
QLabel#SectionTitle {{ color: #8AB4F8; font-weight: bold; font-size: {fs_sec}px; }}
QLabel#FieldLabel {{ color: #9AA0A6; }}
QLabel#ValueLabel {{ color: #FFF; font-weight: bold; }}
QLabel#HintLabel {{ color: #6B7075; font-size: {fs_hint}px; }}
QPushButton {{ background: #35363A; border: 1px solid #4A4B4F; border-radius: 4px; padding: 5px 10px; color: #DADCE0; }}
QPushButton:hover {{ background: #424347; }}
QPushButton:pressed {{ background: #2A2B2E; }}
QPushButton:disabled {{ color: #6B7075; background: #2C2D30; }}
QPushButton#PrimaryBtn {{ background: #1A73E8; border: none; color: #FFF; padding: 7px 10px; font-weight: bold; }}
QPushButton#PrimaryBtn:hover {{ background: #2B7DE9; }}
QToolButton {{ background: #35363A; border: 1px solid #4A4B4F; border-radius: 4px; padding: 3px 8px; color: #DADCE0; }}
QToolButton:hover {{ background: #424347; }}
QToolButton:pressed {{ background: #2A2B2E; }}
QToolButton#SectionHeader {{ background: #2E2F33; border: 1px solid #4A4B4F; border-radius: 4px; color: #8AB4F8; font-weight: bold; text-align: left; padding-left: 6px; }}
QToolButton#SectionHeader:hover {{ background: #35363A; }}
QToolButton#CurveNameBtn {{ background: transparent; border: none; color: #DADCE0; font-weight: bold; text-align: left; padding: 4px 8px; }}
QToolButton#CurveNameBtn:hover {{ background: #3C4043; border-radius: 3px; }}
QToolButton#CurveNameBtn:checked {{ color: #8AB4F8; background: #2E4A62; border-radius: 3px; }}
QScrollBar:vertical {{ background: #1B1C1E; width: 12px; margin: 0; }}
QScrollBar::handle:vertical {{ background: #4A4B4F; min-height: 30px; border-radius: 5px; margin: 1px; }}
QScrollBar::handle:vertical:hover {{ background: #6B9BD1; }}
QScrollBar::add-line:vertical, QScrollBar::sub-line:vertical {{ height: 0; }}
QScrollBar:horizontal {{ background: #1B1C1E; height: 12px; margin: 0; }}
QScrollBar::handle:horizontal {{ background: #4A4B4F; min-width: 30px; border-radius: 5px; margin: 1px; }}
QScrollBar::handle:horizontal:hover {{ background: #6B9BD1; }}
QScrollBar::add-line:horizontal, QScrollBar::sub-line:horizontal {{ width: 0; }}
"""
