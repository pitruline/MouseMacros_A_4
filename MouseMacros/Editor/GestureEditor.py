# -*- coding: utf-8 -*-

import sys
import json
import math
import re
from pathlib import Path
from dataclasses import dataclass, field
from typing import List, Optional

from PyQt6.QtWidgets import*
from PyQt6.QtGui import*
from PyQt6.QtCore import*


APP_TITLE = "Gesture Editor"

# ============================================================================
# Настройки внешнего вида
# ============================================================================

# Размер картинки миниатюры. Можно увеличить ещё, например до 256.
THUMBNAIL_SIZE = 192

# Размер иконки в списке жестов.
LIST_ICON_SIZE = 150

# Цвет жеста в миниатюрах — светлее, чем раньше.
THUMBNAIL_COLOR = QColor("#8ED0CB")

# Цвет жеста в большом предпросмотре и при рисовании.
PREVIEW_COLOR = QColor("#00AAA0")

# Широкая стрелка: чем короче length и больше width, тем шире угол.
ARROW_LENGTH = 9.0
ARROW_WIDTH = 16.0


# ============================================================================
# Модель жеста
# ============================================================================

@dataclass
class Gesture:
    name: str
    label: str = ""
    pattern: list = field(default_factory=list)
    file_path: Optional[Path] = None


# ============================================================================
# Математика Gesturefy
# ============================================================================

def vector_direction_difference(v1x, v1y, v2x, v2y):
    angle_difference = math.atan2(v1x, v1y) - math.atan2(v2x, v2y)

    if angle_difference > math.pi:
        angle_difference -= 2 * math.pi
    elif angle_difference <= -math.pi:
        angle_difference += 2 * math.pi

    return angle_difference / math.pi


class PatternConstructor:
    def __init__(self, difference_threshold=0.12, distance_threshold=10):
        self.difference_threshold = difference_threshold
        self.distance_threshold = distance_threshold
        self.clear()

    def clear(self):
        self._extracted_vectors = []

        self._last_extracted_x = None
        self._last_extracted_y = None

        self._previous_x = None
        self._previous_y = None

        self._last_x = None
        self._last_y = None

        self._previous_vx = None
        self._previous_vy = None

    def add_point(self, x, y):
        change_indicator = 0

        if self._previous_x is None or self._previous_y is None:
            self._last_extracted_x = x
            self._last_extracted_y = y
            self._previous_x = x
            self._previous_y = y
        else:
            new_vx = x - self._previous_x
            new_vy = y - self._previous_y
            vector_distance = math.hypot(new_vx, new_vy)

            if vector_distance > self.distance_threshold:
                if self._previous_vx is None or self._previous_vy is None:
                    self._previous_vx = new_vx
                    self._previous_vy = new_vy
                else:
                    vector_difference = vector_direction_difference(
                        self._previous_vx,
                        self._previous_vy,
                        new_vx,
                        new_vy
                    )

                    if abs(vector_difference) > self.difference_threshold:
                        self._extracted_vectors.append([
                            self._previous_x - self._last_extracted_x,
                            self._previous_y - self._last_extracted_y
                        ])

                        self._previous_vx = new_vx
                        self._previous_vy = new_vy

                        self._last_extracted_x = self._previous_x
                        self._last_extracted_y = self._previous_y

                        change_indicator += 1

                self._previous_x = x
                self._previous_y = y
                change_indicator += 1

        self._last_x = x
        self._last_y = y

        return change_indicator

    def get_pattern(self):
        if (
            self._last_x is None or
            self._last_y is None or
            self._last_extracted_x is None or
            self._last_extracted_y is None
        ):
            return []

        last_vector = [
            self._last_x - self._last_extracted_x,
            self._last_y - self._last_extracted_y
        ]

        pattern = [v[:] for v in self._extracted_vectors]

        if last_vector[0] != 0 or last_vector[1] != 0:
            pattern.append(last_vector)

        return pattern


def normalize_pattern(pattern):
    result = []

    if not isinstance(pattern, list):
        return result

    for vector in pattern:
        if not isinstance(vector, (list, tuple)) or len(vector) < 2:
            continue

        try:
            x = float(vector[0])
            y = float(vector[1])
        except Exception:
            continue

        if x == 0 and y == 0:
            continue

        if x.is_integer() and y.is_integer():
            result.append([int(x), int(y)])
        else:
            result.append([x, y])

    return result


# ============================================================================
# Геометрия и отрисовка
# ============================================================================

def points_from_pattern(pattern):
    points = [QPointF(0.0, 0.0)]

    x = 0.0
    y = 0.0

    for vector in pattern:
        if len(vector) < 2:
            continue

        x += float(vector[0])
        y += float(vector[1])
        points.append(QPointF(x, y))

    return points


def fit_points(points, width, height, margin=24):
    if len(points) < 2:
        return points

    xs = [p.x() for p in points]
    ys = [p.y() for p in points]

    min_x = min(xs)
    max_x = max(xs)
    min_y = min(ys)
    max_y = max(ys)

    bounding_w = max(1.0, max_x - min_x)
    bounding_h = max(1.0, max_y - min_y)

    available_w = max(1, width - margin * 2)
    available_h = max(1, height - margin * 2)

    scale = min(available_w / bounding_w, available_h / bounding_h)

    offset_x = margin + (available_w - bounding_w * scale) / 2 - min_x * scale
    offset_y = margin + (available_h - bounding_h * scale) / 2 - min_y * scale

    fitted = []

    for p in points:
        fitted.append(
            QPointF(
                p.x() * scale + offset_x,
                p.y() * scale + offset_y
            )
        )

    return fitted


def catmull_rom_path(points):
    path = QPainterPath()

    if not points:
        return path

    path.moveTo(points[0])

    if len(points) == 2:
        path.lineTo(points[1])
        return path

    size = len(points) - 1

    for i in range(size):
        p0 = points[0] if i == 0 else points[i - 1]
        p1 = points[i]
        p2 = points[i + 1]
        p3 = p2 if i == size - 1 else points[i + 2]

        c1 = QPointF(
            p1.x() + (p2.x() - p0.x()) / 6.0,
            p1.y() + (p2.y() - p0.y()) / 6.0
        )

        c2 = QPointF(
            p2.x() - (p3.x() - p1.x()) / 6.0,
            p2.y() - (p3.y() - p1.y()) / 6.0
        )

        path.cubicTo(c1, c2, p2)

    return path


def arrow_polygon(end_point, previous_point):
    dx = end_point.x() - previous_point.x()
    dy = end_point.y() - previous_point.y()

    length = math.hypot(dx, dy)

    if length < 0.001:
        return QPolygonF()

    ux = dx / length
    uy = dy / length

    px = -uy
    py = ux

    base_x = end_point.x() - ux * ARROW_LENGTH
    base_y = end_point.y() - uy * ARROW_LENGTH

    polygon = QPolygonF()
    polygon.append(QPointF(end_point.x(), end_point.y()))
    polygon.append(
        QPointF(
            base_x + px * ARROW_WIDTH / 2.0,
            base_y + py * ARROW_WIDTH / 2.0
        )
    )
    polygon.append(
        QPointF(
            base_x - px * ARROW_WIDTH / 2.0,
            base_y - py * ARROW_WIDTH / 2.0
        )
    )

    return polygon


def draw_pattern_on_painter(
    painter,
    pattern,
    width,
    height,
    color,
    pen_width=7,
    draw_arrow=True
):
    if not pattern:
        return

    if width <= 0 or height <= 0:
        return

    raw_points = points_from_pattern(pattern)
    fitted_points = fit_points(raw_points, width, height)

    if len(fitted_points) < 2:
        return

    painter.setRenderHint(QPainter.RenderHint.Antialiasing)

    path = catmull_rom_path(fitted_points)

    pen = QPen(color, pen_width)
    pen.setCapStyle(Qt.PenCapStyle.RoundCap)
    pen.setJoinStyle(Qt.PenJoinStyle.RoundJoin)

    painter.setPen(pen)
    painter.drawPath(path)

    if draw_arrow and len(fitted_points) >= 2:
        painter.setPen(Qt.PenStyle.NoPen)
        painter.setBrush(color)
        painter.drawPolygon(
            arrow_polygon(fitted_points[-1], fitted_points[-2])
        )


def create_thumbnail(pattern):
    pixmap = QPixmap(THUMBNAIL_SIZE, THUMBNAIL_SIZE)
    pixmap.fill(Qt.GlobalColor.transparent)

    painter = QPainter(pixmap)

    draw_pattern_on_painter(
        painter,
        pattern,
        THUMBNAIL_SIZE,
        THUMBNAIL_SIZE,
        THUMBNAIL_COLOR,
        pen_width=8,
        draw_arrow=True
    )

    painter.end()

    return QIcon(pixmap)


# ============================================================================
# Файлы
# ============================================================================

def load_gestures(folder: Path) -> List[Gesture]:
    gestures = []

    if not folder.exists():
        return gestures

    paths = sorted(folder.glob("Gesture*.gst"), key=lambda p: p.name.lower())

    for path in paths:
        try:
            text = path.read_text(encoding="utf-8")
            data = json.loads(text)
        except Exception:
            continue

        label = ""
        pattern = []

        if isinstance(data, dict):
            label = str(data.get("label", ""))
            pattern = data.get("pattern", [])
        elif isinstance(data, list):
            pattern = data

        pattern = normalize_pattern(pattern)

        if not pattern:
            continue

        gestures.append(
            Gesture(
                name=path.stem,
                label=label,
                pattern=pattern,
                file_path=path
            )
        )

    return gestures


def normalize_gesture_name(text):
    text = text.strip()

    # Недопустимые символы для имени файла.
    text = re.sub(r'[\\/:*?"<>|]', "", text)

    # Убираем пробелы.
    text = re.sub(r"\s+", "", text)

    if not text:
        return ""

    # Имя жеста для AHK должно начинаться с Gesture.
    if text.lower().startswith("gesture"):
        return "Gesture" + text[7:]

    return "Gesture" + text


def get_default_gesture_folder():
    script_dir = Path(__file__).resolve().parent

    local = script_dir / "Gestures"
    parent = script_dir.parent / "Gestures"

    if local.exists():
        return local

    if parent.exists():
        return parent

    return local


# ============================================================================
# Канва для рисования жеста
# ============================================================================

class GestureCanvas(QWidget):
    gesture_recorded = pyqtSignal(list)

    def __init__(self):
        super().__init__()

        self.drawing = False
        self.raw_points = []
        self.constructor = None

        self.setMinimumHeight(320)

    def mousePressEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton:
            self.drawing = True
            self.raw_points = [event.position()]

            self.constructor = PatternConstructor()
            self.constructor.add_point(
                int(event.position().x()),
                int(event.position().y())
            )

            self.update()

    def mouseMoveEvent(self, event):
        if self.drawing:
            point = event.position()

            self.raw_points.append(point)
            self.constructor.add_point(int(point.x()), int(point.y()))

            self.update()

    def mouseReleaseEvent(self, event):
        if self.drawing and event.button() == Qt.MouseButton.LeftButton:
            self.drawing = False

            pattern = []

            if self.constructor is not None:
                pattern = self.constructor.get_pattern()

            self.raw_points = []
            self.constructor = None

            self.update()

            self.gesture_recorded.emit(pattern)

    def paintEvent(self, event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)

        painter.fillRect(self.rect(), QColor("#ffffff"))

        border_pen = QPen(QColor("#bbbbbb"), 1, Qt.PenStyle.DashLine)
        painter.setPen(border_pen)
        painter.drawRect(self.rect().adjusted(1, 1, -1, -1))

        if self.raw_points:
            path = QPainterPath()
            path.moveTo(self.raw_points[0])

            for point in self.raw_points[1:]:
                path.lineTo(point)

            pen = QPen(PREVIEW_COLOR, 5)
            pen.setCapStyle(Qt.PenCapStyle.RoundCap)
            pen.setJoinStyle(Qt.PenJoinStyle.RoundJoin)

            painter.setPen(pen)
            painter.drawPath(path)
        else:
            painter.setPen(QColor("#999999"))
            painter.drawText(
                self.rect(),
                Qt.AlignmentFlag.AlignCenter,
                "Нарисуйте жест левой кнопкой мыши"
            )

        painter.end()


# ============================================================================
# Превью жеста
# ============================================================================

class PatternPreview(QWidget):
    def __init__(self):
        super().__init__()

        self.pattern = []
        self.setMinimumHeight(200)

    def set_pattern(self, pattern):
        self.pattern = pattern
        self.update()

    def paintEvent(self, event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)

        painter.fillRect(self.rect(), QColor("#fbfbfb"))

        border_pen = QPen(QColor("#dddddd"), 1)
        painter.setPen(border_pen)
        painter.drawRect(self.rect().adjusted(0, 0, -1, -1))

        if self.pattern:
            draw_pattern_on_painter(
                painter,
                self.pattern,
                self.width(),
                self.height(),
                PREVIEW_COLOR,
                pen_width=7,
                draw_arrow=True
            )
        else:
            painter.setPen(QColor("#999999"))
            painter.drawText(
                self.rect(),
                Qt.AlignmentFlag.AlignCenter,
                "Предпросмотр жеста"
            )

        painter.end()


# ============================================================================
# Главное окно
# ============================================================================

class GestureEditorWindow(QMainWindow):
    def __init__(self, folder: Path):
        super().__init__()

        self.folder = Path(folder)
        self.gestures = []
        self.current = None

        self.resize(1200, 760)

        central = QWidget()
        self.setCentralWidget(central)

        main_layout = QVBoxLayout(central)

        # Верхние кнопки.
        top_layout = QHBoxLayout()

        self.btn_new = QPushButton("Новый жест")
        self.btn_save = QPushButton("Сохранить")
        self.btn_delete = QPushButton("Удалить")
        self.btn_reload = QPushButton("Обновить")
        self.btn_folder = QPushButton("Папка жестов...")

        self.btn_new.clicked.connect(self.on_new)
        self.btn_save.clicked.connect(self.on_save)
        self.btn_delete.clicked.connect(self.on_delete)
        self.btn_reload.clicked.connect(self.reload_gestures)
        self.btn_folder.clicked.connect(self.on_open_folder)

        top_layout.addWidget(self.btn_new)
        top_layout.addWidget(self.btn_save)
        top_layout.addWidget(self.btn_delete)
        top_layout.addWidget(self.btn_reload)
        top_layout.addWidget(self.btn_folder)
        top_layout.addStretch(1)

        main_layout.addLayout(top_layout)

        # Основная область.
        splitter = QSplitter(Qt.Orientation.Horizontal)

        self.list = QListWidget()

        # Крупные миниатюры.
        self.list.setViewMode(QListWidget.ViewMode.IconMode)
        self.list.setIconSize(QSize(LIST_ICON_SIZE, LIST_ICON_SIZE))
        self.list.setGridSize(QSize(LIST_ICON_SIZE + 42, LIST_ICON_SIZE + 62))
        self.list.setResizeMode(QListWidget.ResizeMode.Adjust)
        self.list.setWordWrap(True)
        self.list.setSpacing(8)
        self.list.setMinimumWidth(400)
        self.list.setSelectionRectVisible(True)

        self.list.currentItemChanged.connect(self.on_list_selection_changed)

        splitter.addWidget(self.list)

        right_widget = QWidget()
        right_layout = QVBoxLayout(right_widget)

        self.canvas = GestureCanvas()
        self.canvas.gesture_recorded.connect(self.on_gesture_recorded)

        self.preview = PatternPreview()

        form_widget = QWidget()
        form_layout = QGridLayout(form_widget)

        form_layout.addWidget(QLabel("Имя жеста:"), 0, 0)
        self.name_edit = QLineEdit()
        self.name_edit.setPlaceholderText("GestureLineR")
        form_layout.addWidget(self.name_edit, 0, 1)

        form_layout.addWidget(QLabel("Подпись:"), 1, 0)
        self.label_edit = QLineEdit()
        self.label_edit.setPlaceholderText("Например: R-взмах")
        form_layout.addWidget(self.label_edit, 1, 1)

        self.status_label = QLabel("Готово.")
        self.status_label.setStyleSheet("color: #555;")

        right_layout.addWidget(self.canvas, 3)
        right_layout.addWidget(self.preview, 1)
        right_layout.addWidget(form_widget)
        right_layout.addWidget(self.status_label)

        splitter.addWidget(right_widget)
        splitter.setSizes([430, 760])

        main_layout.addWidget(splitter)

        self.reload_gestures()

    # ------------------------------------------------------------------
    # Загрузка
    # ------------------------------------------------------------------

    def reload_gestures(self):
        self.setWindowTitle(f"{APP_TITLE} — {self.folder}")

        self.list.blockSignals(True)
        self.list.clear()

        self.gestures = load_gestures(self.folder)

        for gesture in self.gestures:
            item = QListWidgetItem(
                create_thumbnail(gesture.pattern),
                gesture.name
            )

            item.setData(Qt.ItemDataRole.UserRole, gesture)
            item.setToolTip(gesture.label or gesture.name)

            self.list.addItem(item)

        self.list.blockSignals(False)

        self.set_current(None)

        if not self.folder.exists():
            self.set_status(
                f"Папка не найдена: {self.folder}. Она будет создана при сохранении."
            )
        else:
            self.set_status(f"Загружено жестов: {len(self.gestures)}")

    def select_by_name(self, name):
        for i in range(self.list.count()):
            item = self.list.item(i)
            gesture = item.data(Qt.ItemDataRole.UserRole)

            if gesture.name.lower() == name.lower():
                self.list.setCurrentItem(item)
                return

    # ------------------------------------------------------------------
    # Текущий жест
    # ------------------------------------------------------------------

    def set_current(self, gesture):
        self.current = gesture

        if gesture is None:
            self.name_edit.clear()
            self.label_edit.clear()
            self.preview.set_pattern([])
            return

        self.name_edit.setText(gesture.name)
        self.label_edit.setText(gesture.label)
        self.preview.set_pattern(gesture.pattern)

    def on_list_selection_changed(self, current_item, previous_item):
        if current_item is None:
            self.set_current(None)
            return

        gesture = current_item.data(Qt.ItemDataRole.UserRole)
        self.set_current(gesture)

    def update_current_list_item(self):
        if self.current is None or self.current.file_path is None:
            return

        for i in range(self.list.count()):
            item = self.list.item(i)
            gesture = item.data(Qt.ItemDataRole.UserRole)

            if gesture.file_path == self.current.file_path:
                item.setIcon(create_thumbnail(self.current.pattern))
                item.setText(self.current.name)
                item.setToolTip(self.current.label or self.current.name)
                break

    # ------------------------------------------------------------------
    # Новый жест
    # ------------------------------------------------------------------

    def on_new(self):
        self.list.clearSelection()

        self.current = Gesture(
            name=self.next_name(),
            label="",
            pattern=[],
            file_path=None
        )

        self.name_edit.setText(self.current.name)
        self.label_edit.clear()
        self.preview.set_pattern([])

        self.set_status("Новый жест создан. Нарисуйте его левой кнопкой мыши.")

    def next_name(self):
        max_number = 0

        regex_file = re.compile(r"^gesture0*(\d+)\.gst$", re.IGNORECASE)
        regex_name = re.compile(r"^Gesture0*(\d+)$", re.IGNORECASE)

        if self.folder.exists():
            for path in self.folder.glob("Gesture*.gst"):
                match = regex_file.match(path.name)

                if match:
                    max_number = max(max_number, int(match.group(1)))

        for gesture in self.gestures:
            match = regex_name.match(gesture.name)

            if match:
                max_number = max(max_number, int(match.group(1)))

        next_number = max_number + 1

        while True:
            if next_number < 100:
                name = f"Gesture{next_number:02d}"
            else:
                name = f"Gesture{next_number}"

            path = self.folder / f"{name}.gst"

            already_in_list = any(
                gesture.name.lower() == name.lower()
                for gesture in self.gestures
            )

            if not path.exists() and not already_in_list:
                return name

            next_number += 1

    # ------------------------------------------------------------------
    # Рисование
    # ------------------------------------------------------------------

    def on_gesture_recorded(self, pattern):
        if not pattern:
            self.set_status("Жест не получился: слишком короткое движение.")
            return

        if self.current is None:
            self.current = Gesture(
                name=self.next_name(),
                label="",
                pattern=[],
                file_path=None
            )

            self.name_edit.setText(self.current.name)

        self.current.pattern = pattern

        self.preview.set_pattern(pattern)
        self.update_current_list_item()

        self.set_status("Жест записан. Не забудьте сохранить.")

    # ------------------------------------------------------------------
    # Сохранение
    # ------------------------------------------------------------------

    def on_save(self):
        if self.current is None:
            QMessageBox.warning(self, APP_TITLE, "Нет жеста для сохранения.")
            return

        if not self.current.pattern:
            QMessageBox.warning(self, APP_TITLE, "Сначала нарисуйте жест.")
            return

        name = normalize_gesture_name(self.name_edit.text())

        if not name:
            name = self.next_name()

        self.current.name = name
        self.current.label = self.label_edit.text().strip()

        target_path = self.folder / f"{name}.gst"

        conflict = False

        for gesture in self.gestures:
            if gesture.name.lower() == name.lower():
                if self.current.file_path is None:
                    conflict = True
                    break

                try:
                    if gesture.file_path.resolve() != self.current.file_path.resolve():
                        conflict = True
                        break
                except Exception:
                    if gesture.file_path != self.current.file_path:
                        conflict = True
                        break

        if target_path.exists():
            try:
                if self.current.file_path is None:
                    conflict = True
                elif target_path.resolve() != self.current.file_path.resolve():
                    conflict = True
            except Exception:
                if self.current.file_path is None or target_path != self.current.file_path:
                    conflict = True

        if conflict:
            answer = QMessageBox.question(
                self,
                APP_TITLE,
                f"Жест или файл '{name}' уже существует.\n\nПерезаписать?",
                QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.No
            )

            if answer != QMessageBox.StandardButton.Yes:
                return

        try:
            self.folder.mkdir(parents=True, exist_ok=True)

            obj = {
                "name": self.current.name,
                "label": self.current.label,
                "pattern": self.current.pattern
            }

            target_path.write_text(
                json.dumps(obj, ensure_ascii=False, indent=2),
                encoding="utf-8"
            )

            old_path = self.current.file_path
            self.current.file_path = target_path

            if old_path is not None and old_path.exists():
                try:
                    if old_path.resolve() != target_path.resolve():
                        old_path.unlink()
                except Exception:
                    pass

            self.reload_gestures()
            self.select_by_name(name)

            self.set_status(f"Сохранено: {target_path.name}")

        except Exception as e:
            QMessageBox.critical(self, APP_TITLE, f"Ошибка сохранения:\n\n{e}")

    # ------------------------------------------------------------------
    # Удаление
    # ------------------------------------------------------------------

    def on_delete(self):
        if self.current is None or self.current.file_path is None:
            QMessageBox.warning(
                self,
                APP_TITLE,
                "Выберите сохранённый жест для удаления."
            )
            return

        answer = QMessageBox.question(
            self,
            APP_TITLE,
            f"Удалить файл?\n\n{self.current.file_path}",
            QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.No
        )

        if answer != QMessageBox.StandardButton.Yes:
            return

        try:
            self.current.file_path.unlink()
        except Exception as e:
            QMessageBox.critical(self, APP_TITLE, f"Ошибка удаления:\n\n{e}")
            return

        self.reload_gestures()
        self.set_status("Жест удалён.")

    # ------------------------------------------------------------------
    # Папка
    # ------------------------------------------------------------------

    def on_open_folder(self):
        start_dir = str(self.folder) if self.folder.exists() else str(Path.home())

        selected = QFileDialog.getExistingDirectory(
            self,
            "Выберите папку Gestures",
            start_dir
        )

        if selected:
            self.folder = Path(selected)
            self.reload_gestures()

    # ------------------------------------------------------------------
    # Статус
    # ------------------------------------------------------------------

    def set_status(self, text):
        self.status_label.setText(text)


# ============================================================================
# Запуск
# ============================================================================

def main():
    if len(sys.argv) > 1:
        folder = Path(sys.argv[1])
    else:
        folder = get_default_gesture_folder()

    app = QApplication(sys.argv)
    window = GestureEditorWindow(folder)
    window.show()
    sys.exit(app.exec())


if __name__ == "__main__":
    main()