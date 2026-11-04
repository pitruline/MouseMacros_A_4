# -*- coding: utf-8 -*-
"""Виджеты: модификаторы, редактор точки, редактор кисти, пресеты кисти, панель свойств."""
import copy
import json
import shutil
from pathlib import Path
from typing import Optional, List

from PyQt6.QtWidgets import (QWidget, QGridLayout, QFrame, QLineEdit, QCheckBox,
                             QLabel, QDoubleSpinBox, QSlider, QComboBox, QSpinBox, QPushButton,
                             QHBoxLayout, QVBoxLayout, QFormLayout, QScrollArea, QListWidget,
                             QListWidgetItem, QColorDialog, QAbstractItemView, QInputDialog,
                             QFileDialog, QMessageBox, QSizePolicy)
from PyQt6.QtGui import QColor, QIcon, QPixmap
from PyQt6.QtCore import Qt, pyqtSignal, QTimer, QSize

from .utils import tr, clamp, clamp01, amp_to_slider, slider_to_amp
from .models import (AnimationFile, Modifier, MODIFIER_TYPES, modifier_types_for,
                     BrushSegment, RAINBOW)
from .panels import CollapsibleSection, CurveVisibilityRow


def tune_form(form: QFormLayout):
    """Формы не должны обрезаться: длинные подписи переносят поле на новую строку,
    поля растягиваются на всю ширину, подписи выровнены по левому краю."""
    form.setFieldGrowthPolicy(QFormLayout.FieldGrowthPolicy.AllNonFixedFieldsGrow)
    form.setRowWrapPolicy(QFormLayout.RowWrapPolicy.WrapLongRows)
    form.setLabelAlignment(Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignVCenter)
    form.setFormAlignment(Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignTop)
    form.setHorizontalSpacing(10)
    form.setVerticalSpacing(6)


# ============================================================================
#  редактор списка цветов
# ============================================================================
class ColorListEditor(QWidget):
    changed = pyqtSignal()

    def __init__(self, parent=None):
        super().__init__(parent)
        lay = QVBoxLayout(self)
        lay.setContentsMargins(0, 0, 0, 0)
        lay.setSpacing(2)
        self.list = QListWidget()
        self.list.setViewMode(QListWidget.ViewMode.ListMode)
        self.list.setIconSize(QSize(20, 20))
        self.list.setFixedHeight(84)
        self.list.setSelectionMode(QAbstractItemView.SelectionMode.SingleSelection)
        self.list.itemDoubleClicked.connect(self._edit)
        lay.addWidget(self.list)
        row = QHBoxLayout()
        self.btn_add = QPushButton("+")
        self.btn_add.setFixedWidth(28)
        self.btn_add.setToolTip(tr("brush_add_color"))
        self.btn_add.clicked.connect(self._add)
        self.btn_rem = QPushButton("−")
        self.btn_rem.setFixedWidth(28)
        self.btn_rem.setToolTip(tr("brush_remove_color"))
        self.btn_rem.clicked.connect(self._remove)
        self.btn_up = QPushButton("↑")
        self.btn_up.setFixedWidth(28)
        self.btn_up.clicked.connect(lambda: self._move(-1))
        self.btn_dn = QPushButton("↓")
        self.btn_dn.setFixedWidth(28)
        self.btn_dn.clicked.connect(lambda: self._move(1))
        self.btn_rainbow = QPushButton("🌈")
        self.btn_rainbow.setToolTip(tr("brush_rainbow"))
        self.btn_rainbow.clicked.connect(self._rainbow)
        for b in (self.btn_add, self.btn_rem, self.btn_up, self.btn_dn):
            row.addWidget(b)
        row.addStretch(1)
        row.addWidget(self.btn_rainbow)
        lay.addLayout(row)

    def _mk_item(self, hex_color: str):
        pm = QPixmap(20, 20)
        pm.fill(QColor(hex_color))
        it = QListWidgetItem(QIcon(pm), hex_color)
        it.setData(Qt.ItemDataRole.UserRole, hex_color)
        return it

    def set_colors(self, colors: List[str]):
        self.list.blockSignals(True)
        self.list.clear()
        for c in colors:
            self.list.addItem(self._mk_item(c))
        self.list.blockSignals(False)

    def get_colors(self) -> List[str]:
        out = []
        for i in range(self.list.count()):
            out.append(self.list.item(i).data(Qt.ItemDataRole.UserRole))
        return out or ["#ff6600"]

    def _add(self):
        cur = self.list.currentItem()
        start = cur.data(Qt.ItemDataRole.UserRole) if cur else "#ff6600"
        col = QColorDialog.getColor(QColor(start), self, tr("brush_add_color"))
        if col.isValid():
            self.list.addItem(self._mk_item(col.name()))
            self.changed.emit()

    def _edit(self, item):
        cur = item.data(Qt.ItemDataRole.UserRole) or "#ff6600"
        col = QColorDialog.getColor(QColor(cur), self, tr("brush_colors"))
        if col.isValid():
            item.setData(Qt.ItemDataRole.UserRole, col.name())
            item.setText(col.name())
            pm = QPixmap(20, 20)
            pm.fill(col)
            item.setIcon(QIcon(pm))
            self.changed.emit()

    def _remove(self):
        r = self.list.currentRow()
        if r >= 0 and self.list.count() > 1:
            self.list.takeItem(r)
            self.changed.emit()

    def _move(self, d):
        r = self.list.currentRow()
        if r < 0:
            return
        nr = r + d
        if 0 <= nr < self.list.count():
            it = self.list.takeItem(r)
            self.list.insertItem(nr, it)
            self.list.setCurrentRow(nr)
            self.changed.emit()

    def _rainbow(self):
        self.list.clear()
        for c in RAINBOW:
            self.list.addItem(self._mk_item(c))
        self.changed.emit()

    def retranslate(self):
        self.btn_add.setToolTip(tr("brush_add_color"))
        self.btn_rem.setToolTip(tr("brush_remove_color"))
        self.btn_rainbow.setToolTip(tr("brush_rainbow"))


# ============================================================================
#  редактор кисти (универсальный: глобальная или сегмент)
# ============================================================================
class BrushEditorWidget(QWidget):
    """Редактор визуальных настроек кисти (без зажатия кнопки — оно вынесено отдельно)."""
    changed = pyqtSignal()
    request_undo_push = pyqtSignal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self.target: Optional[BrushSegment] = None
        self._building = False
        self._undo_pushed = False
        form = QFormLayout(self)
        form.setContentsMargins(0, 0, 0, 0)
        tune_form(form)
        self.chk_enabled = QCheckBox(tr("brush_enabled"))
        self.chk_enabled.toggled.connect(self._on_change)
        form.addRow(self.chk_enabled)
        self.lbl_colors = QLabel(tr("brush_colors"))
        self.lbl_colors.setObjectName("FieldLabel")
        self.colors = ColorListEditor()
        self.colors.changed.connect(self._on_change)
        form.addRow(self.lbl_colors, self.colors)
        self.lbl_opacity = QLabel(tr("brush_opacity"))
        self.lbl_opacity.setObjectName("FieldLabel")
        self.spn_opacity = QSpinBox()
        self.spn_opacity.setRange(0, 255)
        self.spn_opacity.setValue(200)
        self.spn_opacity.valueChanged.connect(self._on_change)
        form.addRow(self.lbl_opacity, self.spn_opacity)
        self.lbl_width = QLabel(tr("brush_width"))
        self.lbl_width.setObjectName("FieldLabel")
        self.spn_width = QDoubleSpinBox()
        self.spn_width.setRange(1, 200)
        self.spn_width.setSingleStep(1)
        self.spn_width.setValue(18)
        self.spn_width.valueChanged.connect(self._on_change)
        form.addRow(self.lbl_width, self.spn_width)
        self.chk_growth = QCheckBox(tr("brush_growth"))
        self.chk_growth.toggled.connect(self._on_change)
        form.addRow(self.chk_growth)
        self.lbl_step = QLabel(tr("brush_step_ms"))
        self.lbl_step.setObjectName("FieldLabel")
        self.spn_step = QSpinBox()
        self.spn_step.setRange(0, 1000)
        self.spn_step.setValue(0)
        self.spn_step.valueChanged.connect(self._on_change)
        form.addRow(self.lbl_step, self.spn_step)
        self.lbl_mindist = QLabel(tr("brush_min_dist"))
        self.lbl_mindist.setObjectName("FieldLabel")
        self.spn_mindist = QDoubleSpinBox()
        self.spn_mindist.setRange(0, 500)
        self.spn_mindist.setValue(0)
        self.spn_mindist.valueChanged.connect(self._on_change)
        form.addRow(self.lbl_mindist, self.spn_mindist)
        self.lbl_fade = QLabel(tr("brush_fade_life"))
        self.lbl_fade.setObjectName("FieldLabel")
        self.spn_fade = QSpinBox()
        self.spn_fade.setRange(0, 60000)
        self.spn_fade.setSingleStep(50)
        self.spn_fade.setValue(0)
        self.spn_fade.valueChanged.connect(self._on_change)
        form.addRow(self.lbl_fade, self.spn_fade)
        self.lbl_wfade = QLabel(tr("brush_width_fade"))
        self.lbl_wfade.setObjectName("FieldLabel")
        self.spn_wfade = QSpinBox()
        self.spn_wfade.setRange(0, 60000)
        self.spn_wfade.setSingleStep(50)
        self.spn_wfade.setValue(0)
        self.spn_wfade.valueChanged.connect(self._on_change)
        form.addRow(self.lbl_wfade, self.spn_wfade)
        self.chk_persist = QCheckBox(tr("brush_persist"))
        self.chk_persist.toggled.connect(self._on_change)
        form.addRow(self.chk_persist)
        self.lbl_endfade = QLabel(tr("brush_end_fade_override"))
        self.lbl_endfade.setObjectName("FieldLabel")
        self.spn_endfade = QSpinBox()
        self.spn_endfade.setRange(-1, 60000)
        self.spn_endfade.setSingleStep(50)
        self.spn_endfade.setValue(-1)
        self.spn_endfade.valueChanged.connect(self._on_change)
        form.addRow(self.lbl_endfade, self.spn_endfade)
        # повтор цвета (детерминированный период в % ширины экрана)
        self.lbl_repeat = QLabel(tr("brush_color_repeat"))
        self.lbl_repeat.setObjectName("FieldLabel")
        self.spn_repeat = QDoubleSpinBox()
        self.spn_repeat.setRange(0, 100)
        self.spn_repeat.setSingleStep(1)
        self.spn_repeat.setDecimals(0)
        self.spn_repeat.setValue(0)
        self.spn_repeat.setSuffix(" %")
        self.spn_repeat.setToolTip(tr("brush_color_repeat_hint"))
        self.spn_repeat.valueChanged.connect(self._on_change)
        form.addRow(self.lbl_repeat, self.spn_repeat)

    def set_target(self, bs: Optional[BrushSegment]):
        self.target = bs
        self._building = True
        self._undo_pushed = False
        if bs is None:
            self.setEnabled(False)
        else:
            self.setEnabled(True)
            self.chk_enabled.setChecked(bs.enabled)
            self.colors.set_colors(bs.colors)
            self.spn_opacity.setValue(int(bs.opacity))
            self.spn_width.setValue(float(bs.width))
            self.chk_growth.setChecked(bs.growth)
            self.spn_step.setValue(int(bs.step_ms))
            self.spn_mindist.setValue(float(bs.min_distance))
            self.spn_fade.setValue(int(bs.fade_lifetime))
            self.spn_wfade.setValue(int(bs.width_fade_time))
            self.chk_persist.setChecked(bs.persist)
            self.spn_endfade.setValue(int(bs.end_fade_ms))
            self.spn_repeat.setValue(float(bs.color_repeat_pct))
        self._building = False

    def _on_change(self, *a):
        if self._building or self.target is None:
            return
        if not self._undo_pushed:
            self._undo_pushed = True
            self.request_undo_push.emit()
        t = self.target
        t.enabled = self.chk_enabled.isChecked()
        t.colors = self.colors.get_colors()
        t.opacity = int(self.spn_opacity.value())
        t.width = float(self.spn_width.value())
        t.growth = self.chk_growth.isChecked()
        t.step_ms = int(self.spn_step.value())
        t.min_distance = float(self.spn_mindist.value())
        t.fade_lifetime = int(self.spn_fade.value())
        t.width_fade_time = int(self.spn_wfade.value())
        t.persist = self.chk_persist.isChecked()
        t.end_fade_ms = int(self.spn_endfade.value())
        t.color_repeat_pct = float(self.spn_repeat.value())
        self.changed.emit()

    def retranslate(self):
        self.chk_enabled.setText(tr("brush_enabled"))
        self.lbl_colors.setText(tr("brush_colors"))
        self.lbl_opacity.setText(tr("brush_opacity"))
        self.lbl_width.setText(tr("brush_width"))
        self.chk_growth.setText(tr("brush_growth"))
        self.lbl_step.setText(tr("brush_step_ms"))
        self.lbl_mindist.setText(tr("brush_min_dist"))
        self.lbl_fade.setText(tr("brush_fade_life"))
        self.lbl_wfade.setText(tr("brush_width_fade"))
        self.chk_persist.setText(tr("brush_persist"))
        self.lbl_endfade.setText(tr("brush_end_fade_override"))
        self.lbl_repeat.setText(tr("brush_color_repeat"))
        self.spn_repeat.setToolTip(tr("brush_color_repeat_hint"))
        self.colors.retranslate()


# ============================================================================
#  менеджер пресетов кисти (.vtp)
# ============================================================================
class BrushPresetManager(QWidget):
    applied = pyqtSignal()

    def __init__(self, prefs=None, parent=None):
        super().__init__(parent)
        self.prefs = prefs
        self.get_target = None
        self.on_applied = None
        self.before_apply = None
        lay = QVBoxLayout(self)
        lay.setContentsMargins(0, 0, 0, 0)
        lay.setSpacing(3)
        # список пресетов
        self.cmb = QComboBox()
        self.cmb.setSizeAdjustPolicy(QComboBox.SizeAdjustPolicy.AdjustToMinimumContentsLengthWithIcon)
        lay.addWidget(self.cmb)
        # кнопки действий
        row = QHBoxLayout()
        self.btn_apply = QPushButton(tr("preset_apply"))
        self.btn_save = QPushButton(tr("preset_save"))
        self.btn_rename = QPushButton(tr("preset_rename"))
        self.btn_dup = QPushButton(tr("preset_dup"))
        self.btn_del = QPushButton(tr("preset_del"))
        grid = QGridLayout()
        grid.setContentsMargins(0, 0, 0, 0)
        grid.setHorizontalSpacing(4)
        grid.setVerticalSpacing(4)
        grid.addWidget(self.btn_apply, 0, 0)
        grid.addWidget(self.btn_save, 0, 1)
        grid.addWidget(self.btn_rename, 1, 0)
        grid.addWidget(self.btn_dup, 1, 1)
        grid.addWidget(self.btn_del, 2, 0, 1, 2)
        grid.setColumnStretch(0, 1)
        grid.setColumnStretch(1, 1)
        for b in (self.btn_apply, self.btn_save, self.btn_rename, self.btn_dup, self.btn_del):
            b.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        lay.addLayout(grid)
        # папка пресетов
        frow = QHBoxLayout()
        self.lbl_folder = QLabel("")
        self.lbl_folder.setObjectName("HintLabel")
        self.btn_folder = QPushButton("…")
        self.btn_folder.setFixedWidth(28)
        self.btn_folder.setToolTip(tr("preset_choose_folder"))
        frow.addWidget(self.lbl_folder, 1)
        frow.addWidget(self.btn_folder)
        lay.addLayout(frow)
        # связи
        self.btn_apply.clicked.connect(self._apply)
        self.btn_save.clicked.connect(self._save_as)
        self.btn_rename.clicked.connect(self._rename)
        self.btn_dup.clicked.connect(self._duplicate)
        self.btn_del.clicked.connect(self._delete)
        self.btn_folder.clicked.connect(self._choose_folder)
        self._update_folder_label()
        self.refresh_list()

    def set_callbacks(self, get_target, on_applied, before_apply=None):
        self.get_target = get_target
        self.on_applied = on_applied
        self.before_apply = before_apply

    def _folder(self) -> Path:
        p = ""
        if self.prefs is not None:
            p = self.prefs.get("brush_preset_folder", "")
        if not p:
            p = str(Path(__file__).resolve().parent / "BrushPresets")
        return Path(p)

    def _set_folder(self, path: Path):
        if self.prefs is not None:
            self.prefs.set("brush_preset_folder", str(path))
            self.prefs.save()
        self._update_folder_label()
        self.refresh_list()

    def _update_folder_label(self):
        f = str(self._folder())
        fm = self.lbl_folder.fontMetrics()
        self.lbl_folder.setText(fm.elidedText(f, Qt.TextElideMode.ElideMiddle, 260))
        self.lbl_folder.setToolTip(f)

    def _choose_folder(self):
        start = str(self._folder())
        d = QFileDialog.getExistingDirectory(self, tr("preset_choose_folder"), start)
        if d:
            self._set_folder(Path(d))

    def _presets(self):
        f = self._folder()
        if not f.exists():
            return []
        return sorted(f.glob("*.vtp"), key=lambda p: p.stem.lower())

    def refresh_list(self):
        current = self.cmb.currentText()
        self.cmb.blockSignals(True)
        self.cmb.clear()
        for p in self._presets():
            self.cmb.addItem(p.stem)
        if current:
            idx = self.cmb.findText(current)
            if idx >= 0:
                self.cmb.setCurrentIndex(idx)
        self.cmb.blockSignals(False)

    def _selected_path(self):
        name = self.cmb.currentText()
        if not name:
            return None
        return self._folder() / f"{name}.vtp"

    def _apply(self):
        path = self._selected_path()
        if path is None or not path.exists():
            return
        seg = self.get_target() if self.get_target else None
        if seg is None:
            return
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except Exception:
            return
        if self.before_apply:
            self.before_apply()
        seg.apply_dict(data)
        if self.on_applied:
            self.on_applied()
        self.applied.emit()

    def _save_as(self):
        seg = self.get_target() if self.get_target else None
        if seg is None:
            return
        name, ok = QInputDialog.getText(self, tr("preset_save"), tr("preset_name_prompt"))
        if not ok or not name.strip():
            return
        name = self._sanitize(name.strip())
        folder = self._folder()
        try:
            folder.mkdir(parents=True, exist_ok=True)
        except Exception:
            return
        base = name
        path = folder / f"{name}.vtp"
        counter = 2
        while path.exists():
            name = f"{base}_{counter}"
            counter += 1
            path = folder / f"{name}.vtp"
        try:
            path.write_text(json.dumps(seg.to_dict(), ensure_ascii=False, indent=2), encoding="utf-8")
        except Exception:
            return
        self.refresh_list()
        idx = self.cmb.findText(path.stem)
        if idx >= 0:
            self.cmb.setCurrentIndex(idx)

    def _rename(self):
        path = self._selected_path()
        if path is None or not path.exists():
            return
        old = path.stem
        name, ok = QInputDialog.getText(self, tr("preset_rename"), tr("preset_name_prompt"), text=old)
        if not ok or not name.strip() or name.strip() == old:
            return
        name = self._sanitize(name.strip())
        base = name
        new_path = path.parent / f"{name}.vtp"
        counter = 2
        while new_path.exists():
            name = f"{base}_{counter}"
            counter += 1
            new_path = path.parent / f"{name}.vtp"
        try:
            path.rename(new_path)
        except Exception:
            return
        self.refresh_list()
        idx = self.cmb.findText(new_path.stem)
        if idx >= 0:
            self.cmb.setCurrentIndex(idx)

    def _duplicate(self):
        path = self._selected_path()
        if path is None or not path.exists():
            return
        base = path.stem + "_copy"
        name = base
        new_path = path.parent / f"{name}.vtp"
        counter = 2
        while new_path.exists():
            name = f"{base}_{counter}"
            counter += 1
            new_path = path.parent / f"{name}.vtp"
        try:
            shutil.copyfile(path, new_path)
        except Exception:
            return
        self.refresh_list()
        idx = self.cmb.findText(new_path.stem)
        if idx >= 0:
            self.cmb.setCurrentIndex(idx)

    def _delete(self):
        path = self._selected_path()
        if path is None or not path.exists():
            return
        ans = QMessageBox.question(
            self, tr("app_title"), f"{tr('confirm_delete')}\n\n{path.name}",
            QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.No)
        if ans != QMessageBox.StandardButton.Yes:
            return
        try:
            path.unlink()
        except Exception:
            return
        self.refresh_list()

    def _sanitize(self, name):
        invalid = set('\\/:*?"<>|')
        return "".join(c for c in name if c not in invalid).strip() or "preset"

    def retranslate(self):
        self.btn_apply.setText(tr("preset_apply"))
        self.btn_save.setText(tr("preset_save"))
        self.btn_rename.setText(tr("preset_rename"))
        self.btn_dup.setText(tr("preset_dup"))
        self.btn_del.setText(tr("preset_del"))
        self.btn_folder.setToolTip(tr("preset_choose_folder"))


# ============================================================================
#  модификатор (адаптивный по типу)
# ============================================================================
class ModifierWidget(QWidget):
    changed = pyqtSignal()
    remove_requested = pyqtSignal(int)
    duplicate_requested = pyqtSignal(int)
    request_undo_push = pyqtSignal()

    def __init__(self, mod: Modifier, index: int, parent=None):
        super().__init__(parent)
        self.mod = mod
        self.index = index
        self._undo_armed = True
        self._undo_timer = QTimer(self)
        self._undo_timer.setSingleShot(True)
        self._undo_timer.setInterval(400)
        self._undo_timer.timeout.connect(self._rearm_undo)

        self.is_stride = (mod.type == "stride")
        self.is_inertia = (mod.type == "inertia")
        self.is_path = (mod.target == "path")
        # «Масштаб» не влияет на Дрейф и Задержку (ни в редакторе, ни в AHK)
        self.uses_scale = not (self.is_stride or mod.type in ("drift", "hesitation"))

        # все условные контролы — инициализируем None
        self.lbl_hint = None
        self.lbl_scale = self.spn_scale = self.coup_scale = None
        self.lbl_amp = self.spn_amp = self.slider_amp = self.coup_amp = None
        self.lbl_along = self.spn_along = self.coup_along = None
        self.lbl_strength = self.spn_strength = self.slider_strength = self.coup_strength = None
        self.lbl_mode = self.cmb_mode = None
        self.lbl_pmin = self.spn_pct_min = None
        self.lbl_pmax = self.spn_pct_max = None
        self.lbl_smooth = self.slider_smooth = self.coup_smooth = None
        self.lbl_seed = self.cmb_seed = self.spn_seed_val = None

        layout = QGridLayout(self)
        layout.setContentsMargins(2, 2, 2, 2)
        frame = QFrame(self)
        frame.setObjectName("SectionFrame")
        frame.setFrameShape(QFrame.Shape.StyledPanel)
        layout.addWidget(frame)
        gl = QGridLayout(frame)
        gl.setContentsMargins(8, 8, 8, 8)
        gl.setHorizontalSpacing(8)
        gl.setVerticalSpacing(5)
        gl.setColumnStretch(1, 1)
        gl.setColumnStretch(2, 1)

        r = 0
        self.txt_name = QLineEdit(mod.name)
        self.txt_name.setPlaceholderText(tr("mod_name"))
        self.txt_name.textChanged.connect(self._on_change)
        gl.addWidget(self.txt_name, r, 0, 1, 4)
        r += 1

        self.chk_enabled = QCheckBox(tr("mod_enabled"))
        self.chk_enabled.setChecked(mod.enabled)
        self.chk_enabled.toggled.connect(self._on_change)
        gl.addWidget(self.chk_enabled, r, 0, 1, 2)
        self.lbl_type = QLabel(f"[{tr('mod_' + mod.type)}]")
        self.lbl_type.setStyleSheet("color:#8AB4F8; font-weight:bold;")
        gl.addWidget(self.lbl_type, r, 2, 1, 2)
        r += 1

        # предупреждение: тип не действует на этой кривой (напр. «Задержка» на пути)
        self.lbl_warn = None
        if mod.type not in modifier_types_for(mod.target):
            self.lbl_warn = QLabel(tr("mod_wrong_target"))
            self.lbl_warn.setObjectName("HintLabel")
            self.lbl_warn.setStyleSheet("color:#FF8A65;")
            self.lbl_warn.setWordWrap(True)
            gl.addWidget(self.lbl_warn, r, 0, 1, 4)
            r += 1
        # «Проскок» на пути: оси амплитуд поменяны местами — поясняем
        self.lbl_ov_hint = None
        if self.is_path and mod.type == "overshoot":
            self.lbl_ov_hint = QLabel(tr("mod_overshoot_path_hint"))
            self.lbl_ov_hint.setObjectName("HintLabel")
            self.lbl_ov_hint.setWordWrap(True)
            gl.addWidget(self.lbl_ov_hint, r, 0, 1, 4)
            r += 1

        # подсказка для новых типов
        if self.is_stride or self.is_inertia:
            self.lbl_hint = QLabel(tr("mod_" + mod.type + "_hint"))
            self.lbl_hint.setObjectName("HintLabel")
            self.lbl_hint.setWordWrap(True)
            gl.addWidget(self.lbl_hint, r, 0, 1, 4)
            r += 1

        # заголовок колонки связи со скоростью
        self.lbl_coup_head = QLabel(tr("mod_coupling"))
        self.lbl_coup_head.setObjectName("HintLabel")
        self.lbl_coup_head.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.lbl_coup_head.setToolTip(tr("mod_coupling_hint"))
        gl.addWidget(self.lbl_coup_head, r, 3)
        r += 1

        # --- масштаб ---
        if self.uses_scale:
            self.lbl_scale = QLabel(tr("mod_scale"))
            self.lbl_scale.setObjectName("FieldLabel")
            self.spn_scale = QDoubleSpinBox()
            self.spn_scale.setRange(0.01, 10.0)
            self.spn_scale.setSingleStep(0.1)
            self.spn_scale.setValue(mod.scale)
            self.spn_scale.valueChanged.connect(self._on_change)
            self.coup_scale = self._mk_coupling(mod.scale_coupling)
            gl.addWidget(self.lbl_scale, r, 0)
            gl.addWidget(self.spn_scale, r, 1, 1, 2)
            gl.addWidget(self.coup_scale, r, 3)
            r += 1

        # --- амплитуда (поперёк) ---
        if not self.is_stride and not self.is_inertia:
            self.lbl_amp = QLabel(tr("mod_amplitude"))
            self.lbl_amp.setObjectName("FieldLabel")
            self.spn_amp = QDoubleSpinBox()
            self.spn_amp.setRange(0.0, 10.0)
            self.spn_amp.setSingleStep(0.01)
            self.spn_amp.setDecimals(3)
            self.spn_amp.setValue(mod.amplitude)
            self.spn_amp.valueChanged.connect(self._on_amp_spin)
            self.coup_amp = self._mk_coupling(mod.amp_coupling)
            gl.addWidget(self.lbl_amp, r, 0)
            gl.addWidget(self.spn_amp, r, 1, 1, 2)
            gl.addWidget(self.coup_amp, r, 3)
            r += 1
            self.slider_amp = QSlider(Qt.Orientation.Horizontal)
            self.slider_amp.setRange(0, 1000)
            self.slider_amp.setValue(amp_to_slider(mod.amplitude))
            self.slider_amp.sliderPressed.connect(self._on_slider_pressed)
            self.slider_amp.valueChanged.connect(self._on_amp_slider)
            gl.addWidget(self.slider_amp, r, 0, 1, 4)
            r += 1

        # --- амплитуда вдоль (путевые, кроме Инерции) ---
        if self.is_path and not self.is_inertia:
            self.lbl_along = QLabel(tr("mod_amp_along"))
            self.lbl_along.setObjectName("FieldLabel")
            self.lbl_along.setToolTip(tr("mod_amp_along_hint"))
            self.spn_along = QDoubleSpinBox()
            self.spn_along.setRange(0.0, 10.0)
            self.spn_along.setSingleStep(0.01)
            self.spn_along.setDecimals(3)
            self.spn_along.setValue(mod.amplitude_along)
            self.spn_along.setToolTip(tr("mod_amp_along_hint"))
            self.spn_along.valueChanged.connect(self._on_change)
            self.coup_along = self._mk_coupling(mod.along_coupling)
            gl.addWidget(self.lbl_along, r, 0)
            gl.addWidget(self.spn_along, r, 1, 1, 2)
            gl.addWidget(self.coup_along, r, 3)
            r += 1

        # --- Поступь: сила + режим ---
        if self.is_stride:
            self.lbl_strength = QLabel(tr("mod_strength"))
            self.lbl_strength.setObjectName("FieldLabel")
            self.spn_strength = QDoubleSpinBox()
            self.spn_strength.setRange(0.0, 1.0)
            self.spn_strength.setSingleStep(0.05)
            self.spn_strength.setDecimals(2)
            self.spn_strength.setValue(clamp01(mod.amplitude))
            self.spn_strength.valueChanged.connect(self._on_strength_spin)
            self.coup_strength = self._mk_coupling(mod.amp_coupling)
            gl.addWidget(self.lbl_strength, r, 0)
            gl.addWidget(self.spn_strength, r, 1, 1, 2)
            gl.addWidget(self.coup_strength, r, 3)
            r += 1
            self.slider_strength = QSlider(Qt.Orientation.Horizontal)
            self.slider_strength.setRange(0, 1000)
            self.slider_strength.setValue(int(clamp01(mod.amplitude) * 1000))
            self.slider_strength.sliderPressed.connect(self._on_slider_pressed)
            self.slider_strength.valueChanged.connect(self._on_strength_slider)
            gl.addWidget(self.slider_strength, r, 0, 1, 4)
            r += 1
            self.lbl_mode = QLabel(tr("mod_mode"))
            self.lbl_mode.setObjectName("FieldLabel")
            self.cmb_mode = QComboBox()
            self.cmb_mode.addItem(tr("mod_mode_all"), "all")
            self.cmb_mode.addItem(tr("mod_mode_mods"), "mods_only")
            self.cmb_mode.setCurrentIndex(1 if mod.mode == "mods_only" else 0)
            self.cmb_mode.currentIndexChanged.connect(self._on_change)
            gl.addWidget(self.lbl_mode, r, 0)
            gl.addWidget(self.cmb_mode, r, 1, 1, 3)
            r += 1

        # --- Инерция: min/max % экрана ---
        if self.is_inertia:
            self.lbl_pmin = QLabel(tr("mod_pct_min"))
            self.lbl_pmin.setObjectName("FieldLabel")
            self.spn_pct_min = QDoubleSpinBox()
            self.spn_pct_min.setRange(0.0, 50.0)
            self.spn_pct_min.setSingleStep(0.1)
            self.spn_pct_min.setDecimals(2)
            self.spn_pct_min.setSuffix(" %")
            self.spn_pct_min.setValue(mod.pct_min)
            self.spn_pct_min.valueChanged.connect(self._on_change)
            gl.addWidget(self.lbl_pmin, r, 0)
            gl.addWidget(self.spn_pct_min, r, 1, 1, 3)
            r += 1
            self.lbl_pmax = QLabel(tr("mod_pct_max"))
            self.lbl_pmax.setObjectName("FieldLabel")
            self.spn_pct_max = QDoubleSpinBox()
            self.spn_pct_max.setRange(0.0, 50.0)
            self.spn_pct_max.setSingleStep(0.1)
            self.spn_pct_max.setDecimals(2)
            self.spn_pct_max.setSuffix(" %")
            self.spn_pct_max.setValue(mod.pct_max)
            self.spn_pct_max.valueChanged.connect(self._on_change)
            gl.addWidget(self.lbl_pmax, r, 0)
            gl.addWidget(self.spn_pct_max, r, 1, 1, 3)
            r += 1

        # --- сглаживание ---
        if not self.is_stride:
            self.lbl_smooth = QLabel(tr("mod_smooth"))
            self.lbl_smooth.setObjectName("FieldLabel")
            self.slider_smooth = QSlider(Qt.Orientation.Horizontal)
            self.slider_smooth.setRange(0, 100)
            self.slider_smooth.setValue(int(clamp01(mod.smoothness) * 100))
            self.slider_smooth.sliderPressed.connect(self._on_slider_pressed)
            self.slider_smooth.valueChanged.connect(self._on_change)
            self.coup_smooth = self._mk_coupling(mod.smooth_coupling)
            gl.addWidget(self.lbl_smooth, r, 0)
            gl.addWidget(self.slider_smooth, r, 1, 1, 2)
            gl.addWidget(self.coup_smooth, r, 3)
            r += 1

        # --- seed ---
        if not self.is_stride and not self.is_inertia:
            self.lbl_seed = QLabel(tr("mod_seed"))
            self.lbl_seed.setObjectName("FieldLabel")
            self.cmb_seed = QComboBox()
            self.cmb_seed.addItem(tr("mod_seed_fixed"), "fixed")
            self.cmb_seed.addItem(tr("mod_seed_time"), "time")
            self.cmb_seed.setCurrentIndex(0 if mod.seed_mode == "fixed" else 1)
            self.cmb_seed.currentIndexChanged.connect(self._on_change)
            gl.addWidget(self.lbl_seed, r, 0)
            gl.addWidget(self.cmb_seed, r, 1)
            self.spn_seed_val = QSpinBox()
            self.spn_seed_val.setRange(0, 999999999)
            self.spn_seed_val.setValue(mod.seed_value)
            self.spn_seed_val.setVisible(mod.seed_mode == "fixed")
            self.spn_seed_val.valueChanged.connect(self._on_change)
            gl.addWidget(self.spn_seed_val, r, 2, 1, 2)
            r += 1

        # --- кнопки ---
        btn_box = QHBoxLayout()
        self.btn_dup = QPushButton(tr("duplicate_modifier"))
        self.btn_dup.clicked.connect(lambda: self.duplicate_requested.emit(self.index))
        self.btn_del = QPushButton(tr("remove_modifier"))
        self.btn_del.clicked.connect(lambda: self.remove_requested.emit(self.index))
        btn_box.addWidget(self.btn_dup)
        btn_box.addWidget(self.btn_del)
        gl.addLayout(btn_box, r, 0, 1, 4)

    # ---------- вспомогательное ----------
    def _mk_coupling(self, value: float) -> QSlider:
        s = QSlider(Qt.Orientation.Horizontal)
        s.setRange(-100, 100)
        s.setValue(int(round(clamp(value, -1.0, 1.0) * 100)))
        s.setMinimumWidth(56)
        s.setMaximumWidth(110)
        s.setToolTip(tr("mod_coupling_hint"))
        s.sliderPressed.connect(self._on_slider_pressed)
        s.valueChanged.connect(self._on_change)
        return s

    def _rearm_undo(self):
        self._undo_armed = True

    def _on_slider_pressed(self):
        self._maybe_push_undo()

    def _maybe_push_undo(self):
        if self._undo_armed:
            self._undo_armed = False
            self.request_undo_push.emit()
            self._undo_timer.start()

    def _on_amp_spin(self, val):
        self.slider_amp.blockSignals(True)
        self.slider_amp.setValue(amp_to_slider(val))
        self.slider_amp.blockSignals(False)
        self._maybe_push_undo()
        self._apply_mod()

    def _on_amp_slider(self, val):
        amp = slider_to_amp(val)
        self.spn_amp.blockSignals(True)
        self.spn_amp.setValue(amp)
        self.spn_amp.blockSignals(False)
        self._maybe_push_undo()
        self._apply_mod()

    def _on_strength_spin(self, val):
        self.slider_strength.blockSignals(True)
        self.slider_strength.setValue(int(clamp01(val) * 1000))
        self.slider_strength.blockSignals(False)
        self._maybe_push_undo()
        self._apply_mod()

    def _on_strength_slider(self, val):
        self.spn_strength.blockSignals(True)
        self.spn_strength.setValue(val / 1000.0)
        self.spn_strength.blockSignals(False)
        self._maybe_push_undo()
        self._apply_mod()

    def _on_change(self, *a):
        self._maybe_push_undo()
        self._apply_mod()

    def _apply_mod(self):
        m = self.mod
        m.name = self.txt_name.text()
        m.enabled = self.chk_enabled.isChecked()
        if self.spn_scale is not None:
            m.scale = self.spn_scale.value()
        if self.spn_amp is not None:
            m.amplitude = self.spn_amp.value()
        if self.spn_along is not None:
            m.amplitude_along = self.spn_along.value()
        if self.slider_smooth is not None:
            m.smoothness = self.slider_smooth.value() / 100.0
        if self.cmb_seed is not None:
            m.seed_mode = self.cmb_seed.currentData()
            m.seed_value = self.spn_seed_val.value()
            self.spn_seed_val.setVisible(m.seed_mode == "fixed")
        if self.is_stride:
            m.amplitude = clamp01(self.spn_strength.value())
            m.mode = self.cmb_mode.currentData() or "all"
            m.amp_coupling = self.coup_strength.value() / 100.0
        if self.is_inertia:
            m.pct_min = self.spn_pct_min.value()
            m.pct_max = self.spn_pct_max.value()
        if self.coup_scale is not None:
            m.scale_coupling = self.coup_scale.value() / 100.0
        if self.coup_amp is not None:
            m.amp_coupling = self.coup_amp.value() / 100.0
        if self.coup_along is not None:
            m.along_coupling = self.coup_along.value() / 100.0
        if self.coup_smooth is not None:
            m.smooth_coupling = self.coup_smooth.value() / 100.0
        self.changed.emit()

    def retranslate(self):
        self.chk_enabled.setText(tr("mod_enabled"))
        if self.lbl_hint is not None:
            self.lbl_hint.setText(tr("mod_" + self.mod.type + "_hint"))
        if self.lbl_warn is not None:
            self.lbl_warn.setText(tr("mod_wrong_target"))
        if self.lbl_ov_hint is not None:
            self.lbl_ov_hint.setText(tr("mod_overshoot_path_hint"))
        self.lbl_coup_head.setText(tr("mod_coupling"))
        self.lbl_coup_head.setToolTip(tr("mod_coupling_hint"))
        if self.lbl_scale is not None:
            self.lbl_scale.setText(tr("mod_scale"))
        if self.lbl_amp is not None:
            self.lbl_amp.setText(tr("mod_amplitude"))
        if self.lbl_along is not None:
            self.lbl_along.setText(tr("mod_amp_along"))
            self.lbl_along.setToolTip(tr("mod_amp_along_hint"))
            self.spn_along.setToolTip(tr("mod_amp_along_hint"))
        if self.lbl_strength is not None:
            self.lbl_strength.setText(tr("mod_strength"))
        if self.cmb_mode is not None:
            self.lbl_mode.setText(tr("mod_mode"))
            self.cmb_mode.setItemText(0, tr("mod_mode_all"))
            self.cmb_mode.setItemText(1, tr("mod_mode_mods"))
        if self.lbl_pmin is not None:
            self.lbl_pmin.setText(tr("mod_pct_min"))
        if self.lbl_pmax is not None:
            self.lbl_pmax.setText(tr("mod_pct_max"))
        if self.lbl_smooth is not None:
            self.lbl_smooth.setText(tr("mod_smooth"))
        if self.lbl_seed is not None:
            self.lbl_seed.setText(tr("mod_seed"))
            self.cmb_seed.setItemText(0, tr("mod_seed_fixed"))
            self.cmb_seed.setItemText(1, tr("mod_seed_time"))
        for s in (self.coup_scale, self.coup_amp, self.coup_along,
                  self.coup_strength, self.coup_smooth):
            if s is not None:
                s.setToolTip(tr("mod_coupling_hint"))
        self.btn_dup.setText(tr("duplicate_modifier"))
        self.btn_del.setText(tr("remove_modifier"))
        self.lbl_type.setText(f"[{tr('mod_' + self.mod.type)}]")


# ============================================================================
#  редактор точки
# ============================================================================
class PointEditorWidget(QWidget):
    point_changed = pyqtSignal()
    request_undo_push = pyqtSignal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self.anim = None
        self.curve_idx = None
        self.point_idx = None
        self._building = False
        self._undo_pushed = False
        layout = QFormLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        tune_form(layout)
        self.lbl_locked = QLabel(tr("point_locked"))
        self.lbl_locked.setObjectName("HintLabel")
        self.lbl_locked.setVisible(False)
        layout.addRow(self.lbl_locked)
        self.spn_x = QDoubleSpinBox()
        self.spn_x.setRange(-2, 3)
        self.spn_x.setDecimals(4)
        self.spn_x.setSingleStep(0.01)
        self.spn_x.valueChanged.connect(self._on_change)
        self.lbl_x = QLabel("X")
        self.lbl_x.setObjectName("FieldLabel")
        layout.addRow(self.lbl_x, self.spn_x)
        self.spn_y = QDoubleSpinBox()
        self.spn_y.setRange(-2, 3)
        self.spn_y.setDecimals(4)
        self.spn_y.setSingleStep(0.01)
        self.spn_y.valueChanged.connect(self._on_change)
        self.lbl_y = QLabel("Y")
        self.lbl_y.setObjectName("FieldLabel")
        layout.addRow(self.lbl_y, self.spn_y)
        self.cmb_mode = QComboBox()
        self.cmb_mode.addItem(tr("point_corner"), "corner")
        self.cmb_mode.addItem(tr("point_smooth"), "smooth")
        self.cmb_mode.addItem(tr("point_broken"), "broken")
        self.cmb_mode.currentIndexChanged.connect(self._on_change)
        self.lbl_pt_mode = QLabel(tr("point_mode"))
        self.lbl_pt_mode.setObjectName("FieldLabel")
        layout.addRow(self.lbl_pt_mode, self.cmb_mode)
        self.lbl_hix = QLabel("In X")
        self.lbl_hix.setObjectName("FieldLabel")
        self.spn_hix = QDoubleSpinBox()
        self.spn_hix.setRange(-2, 2)
        self.spn_hix.setDecimals(4)
        self.spn_hix.setSingleStep(0.01)
        self.spn_hix.valueChanged.connect(self._on_change)
        layout.addRow(self.lbl_hix, self.spn_hix)
        self.lbl_hiy = QLabel("In Y")
        self.lbl_hiy.setObjectName("FieldLabel")
        self.spn_hiy = QDoubleSpinBox()
        self.spn_hiy.setRange(-2, 2)
        self.spn_hiy.setDecimals(4)
        self.spn_hiy.setSingleStep(0.01)
        self.spn_hiy.valueChanged.connect(self._on_change)
        layout.addRow(self.lbl_hiy, self.spn_hiy)
        self.lbl_hox = QLabel("Out X")
        self.lbl_hox.setObjectName("FieldLabel")
        self.spn_hox = QDoubleSpinBox()
        self.spn_hox.setRange(-2, 2)
        self.spn_hox.setDecimals(4)
        self.spn_hox.setSingleStep(0.01)
        self.spn_hox.valueChanged.connect(self._on_change)
        layout.addRow(self.lbl_hox, self.spn_hox)
        self.lbl_hoy = QLabel("Out Y")
        self.lbl_hoy.setObjectName("FieldLabel")
        self.spn_hoy = QDoubleSpinBox()
        self.spn_hoy.setRange(-2, 2)
        self.spn_hoy.setDecimals(4)
        self.spn_hoy.setSingleStep(0.01)
        self.spn_hoy.valueChanged.connect(self._on_change)
        layout.addRow(self.lbl_hoy, self.spn_hoy)
        # смешивание цвета (только для кривой пути)
        self.lbl_blend_in = QLabel(tr("blend_in"))
        self.lbl_blend_in.setObjectName("FieldLabel")
        self.slider_blend_in = QSlider(Qt.Orientation.Horizontal)
        self.slider_blend_in.setRange(0, 100)
        self.slider_blend_in.valueChanged.connect(self._on_change)
        layout.addRow(self.lbl_blend_in, self.slider_blend_in)
        self.lbl_blend_out = QLabel(tr("blend_out"))
        self.lbl_blend_out.setObjectName("FieldLabel")
        self.slider_blend_out = QSlider(Qt.Orientation.Horizontal)
        self.slider_blend_out.setRange(0, 100)
        self.slider_blend_out.valueChanged.connect(self._on_change)
        layout.addRow(self.lbl_blend_out, self.slider_blend_out)

    def set_point(self, anim, curve_idx, point_idx):
        self.anim = anim
        self.curve_idx = curve_idx
        self.point_idx = point_idx
        self._building = True
        self._undo_pushed = False
        curve = anim.path_curve if curve_idx == 0 else anim.speed_curve
        is_path = (curve_idx == 0)
        self.lbl_blend_in.setVisible(is_path)
        self.slider_blend_in.setVisible(is_path)
        self.lbl_blend_out.setVisible(is_path)
        self.slider_blend_out.setVisible(is_path)
        if point_idx < len(curve.points):
            pt = curve.points[point_idx]
            self.lbl_locked.setVisible(pt.locked)
            self.spn_x.setValue(pt.x)
            self.spn_y.setValue(pt.y)
            self.cmb_mode.setCurrentIndex({"corner": 0, "smooth": 1, "broken": 2}.get(pt.mode, 0))
            has_h = pt.mode in ("smooth", "broken")
            for wdg in [self.spn_hix, self.spn_hiy, self.spn_hox, self.spn_hoy,
                        self.lbl_hix, self.lbl_hiy, self.lbl_hox, self.lbl_hoy]:
                wdg.setVisible(has_h)
            if has_h:
                self.spn_hix.setValue(pt.handle_in[0] if pt.handle_in else 0)
                self.spn_hiy.setValue(pt.handle_in[1] if pt.handle_in else 0)
                self.spn_hox.setValue(pt.handle_out[0] if pt.handle_out else 0)
                self.spn_hoy.setValue(pt.handle_out[1] if pt.handle_out else 0)
            if is_path:
                self.slider_blend_in.setValue(int(clamp(pt.blend_in, 0, 100)))
                self.slider_blend_out.setValue(int(clamp(pt.blend_out, 0, 100)))
            self.spn_x.setEnabled(not pt.locked)
            self.spn_y.setEnabled(not pt.locked)
            self.cmb_mode.setEnabled(True)
        self._building = False

    def _on_change(self, *a):
        if self._building or self.anim is None:
            return
        curve = self.anim.path_curve if self.curve_idx == 0 else self.anim.speed_curve
        if self.point_idx >= len(curve.points):
            return
        pt = curve.points[self.point_idx]
        if not self._undo_pushed:
            self._undo_pushed = True
            self.request_undo_push.emit()
        if not pt.locked:
            pt.x = self.spn_x.value()
            pt.y = self.spn_y.value()
        new_mode = self.cmb_mode.currentData()
        if new_mode != pt.mode:
            pt.mode = new_mode
            if pt.mode == "corner":
                pt.handle_in = None
                pt.handle_out = None
            elif pt.mode in ("smooth", "broken"):
                if pt.handle_in is None:
                    pt.handle_in = (-0.15, 0)
                if pt.handle_out is None:
                    pt.handle_out = (0.15, 0)
        if pt.mode in ("smooth", "broken"):
            pt.handle_in = (self.spn_hix.value(), self.spn_hiy.value())
            pt.handle_out = (self.spn_hox.value(), self.spn_hoy.value())
        if self.curve_idx == 0:
            pt.blend_in = float(self.slider_blend_in.value())
            pt.blend_out = float(self.slider_blend_out.value())
        has_h = pt.mode in ("smooth", "broken")
        for wdg in [self.spn_hix, self.spn_hiy, self.spn_hox, self.spn_hoy,
                    self.lbl_hix, self.lbl_hiy, self.lbl_hox, self.lbl_hoy]:
            wdg.setVisible(has_h)
        curve.bump()
        self.point_changed.emit()

    def retranslate(self):
        self.lbl_locked.setText(tr("point_locked"))
        self.lbl_pt_mode.setText(tr("point_mode"))
        self.cmb_mode.setItemText(0, tr("point_corner"))
        self.cmb_mode.setItemText(1, tr("point_smooth"))
        self.cmb_mode.setItemText(2, tr("point_broken"))
        self.lbl_hix.setText(tr("handle_in") + " X")
        self.lbl_hiy.setText(tr("handle_in") + " Y")
        self.lbl_hox.setText(tr("handle_out") + " X")
        self.lbl_hoy.setText(tr("handle_out") + " Y")
        self.lbl_blend_in.setText(tr("blend_in"))
        self.lbl_blend_out.setText(tr("blend_out"))


# ============================================================================
#  панель свойств
# ============================================================================
class PropertiesPanel(QWidget):
    data_changed = pyqtSignal()
    mods_changed = pyqtSignal()
    activate_curve_requested = pyqtSignal(int)
    visibility_toggled = pyqtSignal(int, bool)
    request_undo_push = pyqtSignal()

    def __init__(self, prefs=None, parent=None):
        super().__init__(parent)
        self.prefs = prefs
        self.modifier_widgets: List[ModifierWidget] = []
        self.active_target = "path"
        self.selected_segment: Optional[int] = None
        self._undo_armed = True
        self._undo_timer = QTimer(self)
        self._undo_timer.setSingleShot(True)
        self._undo_timer.setInterval(500)
        self._undo_timer.timeout.connect(self._rearm_undo)
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.Shape.NoFrame)
        scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.inner = QWidget()
        self.layout_main = QVBoxLayout(self.inner)
        self.layout_main.setContentsMargins(4, 4, 4, 4)
        self.layout_main.setSpacing(6)

        # --- Анимация ---
        self.sec_anim = CollapsibleSection(tr("animation"))
        anim_form = QFormLayout()
        self.lbl_name = QLabel(tr("name"))
        self.lbl_name.setObjectName("FieldLabel")
        self.txt_name = QLineEdit()
        self.txt_name.textChanged.connect(self._on_data_change)
        anim_form.addRow(self.lbl_name, self.txt_name)
        self.lbl_label = QLabel(tr("label"))
        self.lbl_label.setObjectName("FieldLabel")
        self.txt_label = QLineEdit()
        self.txt_label.textChanged.connect(self._on_data_change)
        anim_form.addRow(self.lbl_label, self.txt_label)
        self.lbl_smooth = QLabel(tr("smoothing"))
        self.lbl_smooth.setObjectName("FieldLabel")
        self.spn_smooth = QSpinBox()
        self.spn_smooth.setRange(4, 256)
        self.spn_smooth.setValue(64)
        self.spn_smooth.valueChanged.connect(self._on_smooth_change)
        anim_form.addRow(self.lbl_smooth, self.spn_smooth)
        self.chk_jitter = QCheckBox(tr("point_jitter"))
        self.chk_jitter.setChecked(False)
        self.chk_jitter.toggled.connect(self._on_jitter_change)
        anim_form.addRow(self.chk_jitter)
        self.lbl_jitter_amp = QLabel(tr("jitter_amp"))
        self.lbl_jitter_amp.setObjectName("FieldLabel")
        self.spn_jitter_amp = QDoubleSpinBox()
        self.spn_jitter_amp.setRange(0, 50)
        self.spn_jitter_amp.setSingleStep(0.5)
        self.spn_jitter_amp.setValue(0)
        self.spn_jitter_amp.valueChanged.connect(self._on_jitter_change)
        anim_form.addRow(self.lbl_jitter_amp, self.spn_jitter_amp)
        self.sec_anim.add_layout(anim_form)
        self.layout_main.addWidget(self.sec_anim)

        # --- Кисть ---
        self.sec_brush = CollapsibleSection(tr("brush_section"))
        # пресеты кисти сверху
        self.brush_presets = BrushPresetManager(self.prefs)
        self.sec_brush.add_widget(self.brush_presets)
        brush_form = QFormLayout()
        self.chk_brush_master = QCheckBox(tr("brush_master"))
        self.chk_brush_master.setChecked(False)
        self.chk_brush_master.toggled.connect(self._on_brush_own)
        brush_form.addRow(self.chk_brush_master)
        self.chk_unified = QCheckBox(tr("brush_unified"))
        self.chk_unified.setChecked(False)
        self.chk_unified.toggled.connect(self._on_brush_own)
        brush_form.addRow(self.chk_unified)
        self.lbl_end_fade = QLabel(tr("brush_end_fade"))
        self.lbl_end_fade.setObjectName("FieldLabel")
        self.spn_end_fade = QSpinBox()
        self.spn_end_fade.setRange(0, 60000)
        self.spn_end_fade.setSingleStep(50)
        self.spn_end_fade.setValue(0)
        self.spn_end_fade.valueChanged.connect(self._on_brush_own)
        brush_form.addRow(self.lbl_end_fade, self.spn_end_fade)
        self.lbl_afterlife = QLabel(tr("brush_afterlife"))
        self.lbl_afterlife.setObjectName("FieldLabel")
        self.spn_afterlife = QSpinBox()
        self.spn_afterlife.setRange(0, 60000)
        self.spn_afterlife.setSingleStep(50)
        self.spn_afterlife.setValue(0)
        self.spn_afterlife.setToolTip(tr("brush_afterlife_hint"))
        self.spn_afterlife.valueChanged.connect(self._on_brush_own)
        brush_form.addRow(self.lbl_afterlife, self.spn_afterlife)
        self.sec_brush.add_layout(brush_form)
        self.lbl_global = QLabel(tr("brush_global_label"))
        self.lbl_global.setObjectName("SectionTitle")
        self.sec_brush.add_widget(self.lbl_global)
        self.global_brush_editor = BrushEditorWidget()
        self.global_brush_editor.changed.connect(self._on_brush_change)
        self.global_brush_editor.request_undo_push.connect(self.request_undo_push)
        self.sec_brush.add_widget(self.global_brush_editor)
        self.lbl_seg = QLabel(tr("brush_segment_label"))
        self.lbl_seg.setObjectName("SectionTitle")
        self.sec_brush.add_widget(self.lbl_seg)
        self.lbl_seg_hint = QLabel(tr("brush_select_hint"))
        self.lbl_seg_hint.setObjectName("HintLabel")
        self.lbl_seg_hint.setWordWrap(True)
        self.sec_brush.add_widget(self.lbl_seg_hint)
        # Зажатие кнопки мыши — отдельный контрол, доступен при выделенном
        # сегменте в ЛЮБОМ режиме (и в единой кисти тоже).
        self.chk_seg_hold = QCheckBox(tr("brush_hold"))
        self.chk_seg_hold.setToolTip(tr("brush_hold_hint"))
        self.chk_seg_hold.toggled.connect(self._on_seg_hold_change)
        self.sec_brush.add_widget(self.chk_seg_hold)
        self.segment_brush_editor = BrushEditorWidget()
        self.segment_brush_editor.changed.connect(self._on_brush_change)
        self.segment_brush_editor.request_undo_push.connect(self.request_undo_push)
        self.sec_brush.add_widget(self.segment_brush_editor)
        # связываем пресеты с активным редактором кисти
        self.brush_presets.set_callbacks(self.get_active_brush_segment, self._on_preset_applied,
                                         self._undo_once)
        self.layout_main.addWidget(self.sec_brush)

        # --- Кривые ---
        self.sec_curves = CollapsibleSection(tr("curve_settings"))
        self.curve_row_path = CurveVisibilityRow(0, tr("curve_path"), True)
        self.curve_row_speed = CurveVisibilityRow(1, tr("curve_speed"), True)
        for row in (self.curve_row_path, self.curve_row_speed):
            row.activate_requested.connect(lambda ci: self.activate_curve_requested.emit(ci))
            row.visibility_changed.connect(lambda ci, v: self.visibility_toggled.emit(ci, v))
            self.sec_curves.add_widget(row)
        self.layout_main.addWidget(self.sec_curves)

        # --- Отклонение ---
        self.sec_dev = CollapsibleSection(tr("deviation"))
        dev_form = QFormLayout()
        self.lbl_hybrid = QLabel(tr("hybrid_weight_perp"))
        self.lbl_hybrid.setObjectName("FieldLabel")
        hybrid_row = QHBoxLayout()
        self.slider_hybrid = QSlider(Qt.Orientation.Horizontal)
        self.slider_hybrid.setRange(0, 100)
        self.slider_hybrid.setValue(0)
        self.slider_hybrid.valueChanged.connect(self._on_hybrid_change)
        self.lbl_hybrid_val = QLabel("0%")
        self.lbl_hybrid_val.setObjectName("ValueLabel")
        hybrid_row.addWidget(self.slider_hybrid, 1)
        hybrid_row.addWidget(self.lbl_hybrid_val)
        dev_form.addRow(self.lbl_hybrid, self._wrap(hybrid_row))
        self.lbl_fixed_dev = QLabel(tr("fixed_deviation_perp"))
        self.lbl_fixed_dev.setObjectName("FieldLabel")
        self.spn_fixed_dev = QDoubleSpinBox()
        self.spn_fixed_dev.setRange(1.0, 5000.0)
        self.spn_fixed_dev.setSingleStep(5.0)
        self.spn_fixed_dev.setDecimals(1)
        self.spn_fixed_dev.setValue(120.0)
        self.spn_fixed_dev.valueChanged.connect(self._on_fixed_dev_change)
        self.spn_fixed_dev.editingFinished.connect(self._on_fixed_dev_edit_done)
        dev_form.addRow(self.lbl_fixed_dev, self.spn_fixed_dev)
        self.lbl_hybrid_along = QLabel(tr("hybrid_weight_along"))
        self.lbl_hybrid_along.setObjectName("FieldLabel")
        hybrid_along_row = QHBoxLayout()
        self.slider_hybrid_along = QSlider(Qt.Orientation.Horizontal)
        self.slider_hybrid_along.setRange(0, 100)
        self.slider_hybrid_along.setValue(0)
        self.slider_hybrid_along.valueChanged.connect(self._on_hybrid_along_change)
        self.lbl_hybrid_along_val = QLabel("0%")
        self.lbl_hybrid_along_val.setObjectName("ValueLabel")
        hybrid_along_row.addWidget(self.slider_hybrid_along, 1)
        hybrid_along_row.addWidget(self.lbl_hybrid_along_val)
        dev_form.addRow(self.lbl_hybrid_along, self._wrap(hybrid_along_row))
        self.lbl_fixed_dev_along = QLabel(tr("fixed_deviation_along"))
        self.lbl_fixed_dev_along.setObjectName("FieldLabel")
        self.spn_fixed_dev_along = QDoubleSpinBox()
        self.spn_fixed_dev_along.setRange(1.0, 5000.0)
        self.spn_fixed_dev_along.setSingleStep(5.0)
        self.spn_fixed_dev_along.setDecimals(1)
        self.spn_fixed_dev_along.setValue(120.0)
        self.spn_fixed_dev_along.valueChanged.connect(self._on_fixed_dev_along_change)
        self.spn_fixed_dev_along.editingFinished.connect(self._on_fixed_dev_along_edit_done)
        dev_form.addRow(self.lbl_fixed_dev_along, self.spn_fixed_dev_along)
        self.sec_dev.add_layout(dev_form)
        self.layout_main.addWidget(self.sec_dev)

        # --- Модификаторы ---
        self.sec_mods = CollapsibleSection(tr("modifiers"))
        self.lbl_mods_target = QLabel(tr("mods_for") + ": —")
        self.lbl_mods_target.setObjectName("SectionTitle")
        self.sec_mods.add_widget(self.lbl_mods_target)
        add_row = QHBoxLayout()
        self.cmb_add_mod = QComboBox()
        self._populate_mod_combo()
        add_row.addWidget(self.cmb_add_mod, 1)
        self.btn_add_mod = QPushButton(tr("add_modifier"))
        self.btn_add_mod.clicked.connect(self._add_modifier)
        add_row.addWidget(self.btn_add_mod)
        self.sec_mods.add_layout(add_row)
        self.mods_container = QVBoxLayout()
        self.sec_mods.add_layout(self.mods_container)
        self.layout_main.addWidget(self.sec_mods)

        # --- Точка ---
        self.sec_point = CollapsibleSection(tr("point_editor"))
        self.point_editor = PointEditorWidget()
        self.point_editor.setVisible(False)
        self.sec_point.add_widget(self.point_editor)
        self.sec_point.btn.setChecked(False)
        self.sec_point.content.setVisible(False)
        self.sec_point.btn.setArrowType(Qt.ArrowType.RightArrow)
        self.layout_main.addWidget(self.sec_point)

        # --- UDP ---
        self.sec_udp = CollapsibleSection(tr("udp_group"))
        udp_form = QFormLayout()
        self.lbl_udp_host = QLabel(tr("udp_host"))
        self.lbl_udp_host.setObjectName("FieldLabel")
        self.txt_udp_host = QLineEdit("127.0.0.1")
        udp_form.addRow(self.lbl_udp_host, self.txt_udp_host)
        self.lbl_udp_port = QLabel(tr("udp_port"))
        self.lbl_udp_port.setObjectName("FieldLabel")
        self.spn_udp_port = QSpinBox()
        self.spn_udp_port.setRange(1, 65535)
        self.spn_udp_port.setValue(34577)
        udp_form.addRow(self.lbl_udp_port, self.spn_udp_port)
        self.lbl_udp_hotkey = QLabel(tr("udp_hotkey"))
        self.lbl_udp_hotkey.setObjectName("FieldLabel")
        self.txt_udp_hotkey = QLineEdit("F5")
        udp_form.addRow(self.lbl_udp_hotkey, self.txt_udp_hotkey)
        self.sec_udp.add_layout(udp_form)
        self.btn_udp_send = QPushButton(tr("udp_send"))
        self.btn_udp_send.setObjectName("PrimaryBtn")
        self.sec_udp.add_widget(self.btn_udp_send)
        self.lbl_udp_hint = QLabel(tr("udp_hint"))
        self.lbl_udp_hint.setObjectName("HintLabel")
        self.lbl_udp_hint.setWordWrap(True)
        self.sec_udp.add_widget(self.lbl_udp_hint)
        self.sec_udp.btn.setChecked(False)
        self.sec_udp.content.setVisible(False)
        self.sec_udp.btn.setArrowType(Qt.ArrowType.RightArrow)
        self.layout_main.addWidget(self.sec_udp)

        self.layout_main.addStretch()
        scroll.setWidget(self.inner)
        for _f in self.inner.findChildren(QFormLayout):
            tune_form(_f)
        for _lb in self.inner.findChildren(QLabel):
            if _lb.objectName() == "FieldLabel":
                _lb.setWordWrap(True)
        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.addWidget(scroll)
        self.anim: Optional[AnimationFile] = None

    def _wrap(self, layout):
        w = QWidget()
        w.setLayout(layout)
        return w

    # ---------- undo для собственных полей панели ----------
    def _rearm_undo(self):
        self._undo_armed = True

    def _undo_once(self):
        """Запись undo перед правкой (серия правок в пределах 500 мс — один шаг)."""
        if self._undo_armed:
            self._undo_armed = False
            self.request_undo_push.emit()
            self._undo_timer.start()

    def _on_brush_own(self, *a):
        if self.anim is not None:
            self._undo_once()
        self._on_brush_change()

    # ---------- пресеты кисти ----------
    def get_active_brush_segment(self) -> Optional[BrushSegment]:
        """Сегмент кисти, к которому применяются пресеты (активный редактор)."""
        if self.anim is None:
            return None
        if self.chk_unified.isChecked():
            return self.anim.brush_global
        if self.selected_segment is not None:
            self.anim.path_curve.ensure_segments()
            segs = self.anim.path_curve.brush_segments
            if 0 <= self.selected_segment < len(segs):
                return segs[self.selected_segment]
        return self.anim.brush_global

    def get_selected_segment_obj(self) -> Optional[BrushSegment]:
        """Выбранный сегмент независимо от режима (единая кисть или нет)."""
        if self.anim is None or self.selected_segment is None:
            return None
        self.anim.path_curve.ensure_segments()
        segs = self.anim.path_curve.brush_segments
        if 0 <= self.selected_segment < len(segs):
            return segs[self.selected_segment]
        return None

    def _rebind_brush_editors(self):
        if self.anim is None:
            self.global_brush_editor.set_target(None)
            self.segment_brush_editor.set_target(None)
            self._refresh_seg_hold()
            return
        self.global_brush_editor.set_target(self.anim.brush_global)
        self.set_selected_segment(self.selected_segment)

    def _on_preset_applied(self):
        self._rebind_brush_editors()
        self.data_changed.emit()

    def _refresh_seg_hold(self):
        seg = self.get_selected_segment_obj()
        self.chk_seg_hold.blockSignals(True)
        if seg is not None:
            self.chk_seg_hold.setChecked(bool(seg.mouse_hold))
        else:
            self.chk_seg_hold.setChecked(False)
        self.chk_seg_hold.blockSignals(False)

    def _on_seg_hold_change(self, checked):
        seg = self.get_selected_segment_obj()
        if seg is None:
            return
        self.request_undo_push.emit()
        seg.mouse_hold = bool(checked)
        self.data_changed.emit()

    def set_active_curve(self, ci: int):
        self.active_target = "path" if ci == 0 else "speed"
        nm = tr("curve_path") if ci == 0 else tr("curve_speed")
        self.lbl_mods_target.setText(f"{tr('mods_for')}: {nm}")
        self.curve_row_path.set_active(ci == 0)
        self.curve_row_speed.set_active(ci == 1)
        self._populate_mod_combo()
        self._rebuild_modifiers()

    def set_animation(self, anim: AnimationFile):
        self.anim = anim
        self.txt_name.blockSignals(True)
        self.txt_name.setText(anim.name)
        self.txt_name.blockSignals(False)
        self.txt_label.blockSignals(True)
        self.txt_label.setText(anim.label)
        self.txt_label.blockSignals(False)
        self.spn_smooth.blockSignals(True)
        self.spn_smooth.setValue(anim.smoothing)
        self.spn_smooth.blockSignals(False)
        self.chk_jitter.blockSignals(True)
        self.chk_jitter.setChecked(anim.jitter_enabled)
        self.chk_jitter.blockSignals(False)
        self.spn_jitter_amp.blockSignals(True)
        self.spn_jitter_amp.setValue(anim.jitter_amp)
        self.spn_jitter_amp.blockSignals(False)
        self.chk_brush_master.blockSignals(True)
        self.chk_brush_master.setChecked(anim.brush_mode)
        self.chk_brush_master.blockSignals(False)
        self.chk_unified.blockSignals(True)
        self.chk_unified.setChecked(anim.brush_unified)
        self.chk_unified.blockSignals(False)
        self.spn_end_fade.blockSignals(True)
        self.spn_end_fade.setValue(int(anim.brush_end_fade_ms))
        self.spn_end_fade.blockSignals(False)
        self.spn_afterlife.blockSignals(True)
        self.spn_afterlife.setValue(int(anim.brush_afterlife_ms))
        self.spn_afterlife.blockSignals(False)
        self.global_brush_editor.set_target(anim.brush_global)
        self.selected_segment = None
        self.segment_brush_editor.set_target(None)
        self._refresh_seg_hold()
        self._update_brush_visibility()
        self.slider_hybrid.blockSignals(True)
        self.slider_hybrid.setValue(int(clamp01(anim.hybrid_weight) * 100))
        self.slider_hybrid.blockSignals(False)
        self.lbl_hybrid_val.setText(f"{int(clamp01(anim.hybrid_weight) * 100)}%")
        self.spn_fixed_dev.blockSignals(True)
        self.spn_fixed_dev.setValue(anim.fixed_deviation)
        self.spn_fixed_dev.blockSignals(False)
        self.slider_hybrid_along.blockSignals(True)
        self.slider_hybrid_along.setValue(int(clamp01(anim.hybrid_weight_along) * 100))
        self.slider_hybrid_along.blockSignals(False)
        self.lbl_hybrid_along_val.setText(f"{int(clamp01(anim.hybrid_weight_along) * 100)}%")
        self.spn_fixed_dev_along.blockSignals(True)
        self.spn_fixed_dev_along.setValue(anim.fixed_deviation_along)
        self.spn_fixed_dev_along.blockSignals(False)
        self.curve_row_path.set_visible_state(anim.path_curve.visible)
        self.curve_row_speed.set_visible_state(anim.speed_curve.visible)
        self._rebuild_modifiers()
        self.hide_point_editor()

    def _update_brush_visibility(self):
        master = self.chk_brush_master.isChecked()
        unified = self.chk_unified.isChecked()
        self.chk_unified.setEnabled(master)
        self.spn_end_fade.setEnabled(master)
        self.spn_afterlife.setEnabled(master)
        self.brush_presets.setEnabled(master)
        has_seg = self.selected_segment is not None
        self.global_brush_editor.setVisible(master and unified)
        self.lbl_global.setVisible(master and unified)
        self.lbl_seg.setVisible(master and (not unified))
        self.lbl_seg_hint.setVisible(master and (not has_seg))
        # Зажатие кнопки видно при выделенном сегменте в любом режиме.
        self.chk_seg_hold.setVisible(master and has_seg)
        self.segment_brush_editor.setVisible(master and (not unified) and has_seg)

    def set_selected_segment(self, seg: Optional[int]):
        self.selected_segment = seg
        if self.anim is None:
            self.segment_brush_editor.set_target(None)
        elif seg is None:
            self.segment_brush_editor.set_target(None)
        else:
            self.anim.path_curve.ensure_segments()
            segs = self.anim.path_curve.brush_segments
            if 0 <= seg < len(segs):
                self.segment_brush_editor.set_target(segs[seg])
            else:
                self.segment_brush_editor.set_target(None)
        self._refresh_seg_hold()
        self._update_brush_visibility()

    # ---------- модификаторы ----------
    def _populate_mod_combo(self):
        """Список доступных типов зависит от активной кривой:
        Инерция — только для пути, Поступь — только для скорости."""
        cur = self.cmb_add_mod.currentData()
        types = modifier_types_for(self.active_target)
        self.cmb_add_mod.blockSignals(True)
        self.cmb_add_mod.clear()
        for mt in types:
            self.cmb_add_mod.addItem(tr(f"mod_{mt}"), mt)
        if cur in types:
            i = self.cmb_add_mod.findData(cur)
            if i >= 0:
                self.cmb_add_mod.setCurrentIndex(i)
        self.cmb_add_mod.blockSignals(False)

    def _filtered_mods(self) -> List[Modifier]:
        if self.anim is None:
            return []
        return [m for m in self.anim.modifiers if m.target == self.active_target]

    def _rebuild_modifiers(self):
        for w in self.modifier_widgets:
            self.mods_container.removeWidget(w)
            w.hide()
            w.setParent(None)
            w.deleteLater()
        self.modifier_widgets.clear()
        if self.anim is None:
            return
        for i, mod in enumerate(self.anim.modifiers):
            if mod.target != self.active_target:
                continue
            w = ModifierWidget(mod, i)
            w.changed.connect(self._on_mods_change)
            w.remove_requested.connect(self._remove_modifier)
            w.duplicate_requested.connect(self._duplicate_modifier)
            w.request_undo_push.connect(self.request_undo_push)
            self.mods_container.addWidget(w)
            self.modifier_widgets.append(w)

    def _default_mod_name(self, mt: str) -> str:
        n = sum(1 for m in self._filtered_mods() if m.type == mt) + 1
        return f"{tr('mod_' + mt)} {n}"

    def _add_modifier(self):
        if self.anim is None:
            return
        mt = self.cmb_add_mod.currentData()
        if not mt:
            return
        self.request_undo_push.emit()
        mod = Modifier(type=mt, name=self._default_mod_name(mt), target=self.active_target)
        if mt == "stride":
            mod.amplitude = 1.0   # сила срезания по умолчанию
            mod.mode = "all"
        elif mt == "inertia":
            mod.pct_min = 0.0
            mod.pct_max = 3.0
        self.anim.modifiers.append(mod)
        self._rebuild_modifiers()
        self.mods_changed.emit()

    def _duplicate_modifier(self, index):
        if self.anim is None or not (0 <= index < len(self.anim.modifiers)):
            return
        self.request_undo_push.emit()
        src = self.anim.modifiers[index]
        dup = copy.deepcopy(src)
        dup.name = (src.name or tr("mod_" + src.type)) + " *"
        self.anim.modifiers.insert(index + 1, dup)
        self._rebuild_modifiers()
        self.mods_changed.emit()

    def _remove_modifier(self, index):
        if self.anim is None or not (0 <= index < len(self.anim.modifiers)):
            return
        self.request_undo_push.emit()
        self.anim.modifiers.pop(index)
        self._rebuild_modifiers()
        self.mods_changed.emit()

    def _on_mods_change(self, *a):
        self.mods_changed.emit()

    # ---------- прочие обработчики ----------
    def _on_smooth_change(self, val):
        if self.anim:
            self._undo_once()
            self.anim.smoothing = val
        self.data_changed.emit()

    def _on_brush_change(self, *a):
        if self.anim:
            self.anim.brush_mode = self.chk_brush_master.isChecked()
            self.anim.brush_unified = self.chk_unified.isChecked()
            self.anim.brush_end_fade_ms = int(self.spn_end_fade.value())
            self.anim.brush_afterlife_ms = int(self.spn_afterlife.value())
        self._update_brush_visibility()
        self.data_changed.emit()

    def _on_jitter_change(self, *a):
        if self.anim:
            self._undo_once()
            self.anim.jitter_enabled = self.chk_jitter.isChecked()
            self.anim.jitter_amp = self.spn_jitter_amp.value()
        self.data_changed.emit()

    def _on_hybrid_change(self, val):
        w = clamp01(val / 100.0)
        self.lbl_hybrid_val.setText(f"{val}%")
        if self.anim:
            self._undo_once()
            self.anim.hybrid_weight = w
        self.data_changed.emit()

    def _on_fixed_dev_change(self, val):
        if self.anim:
            self._undo_once()
            self.anim.fixed_deviation = float(val)
        self.data_changed.emit()

    def _on_fixed_dev_edit_done(self):
        if self.anim and abs(self.anim.fixed_deviation - self.spn_fixed_dev.value()) > 1e-9:
            self._on_fixed_dev_change(self.spn_fixed_dev.value())

    def _on_hybrid_along_change(self, val):
        w = clamp01(val / 100.0)
        self.lbl_hybrid_along_val.setText(f"{val}%")
        if self.anim:
            self._undo_once()
            self.anim.hybrid_weight_along = w
        self.data_changed.emit()

    def _on_fixed_dev_along_change(self, val):
        if self.anim:
            self._undo_once()
            self.anim.fixed_deviation_along = float(val)
        self.data_changed.emit()

    def _on_fixed_dev_along_edit_done(self):
        if self.anim and abs(self.anim.fixed_deviation_along - self.spn_fixed_dev_along.value()) > 1e-9:
            self._on_fixed_dev_along_change(self.spn_fixed_dev_along.value())

    def _on_data_change(self, *a):
        if self.anim is None:
            return
        self._undo_once()
        self.anim.name = self.txt_name.text()
        self.anim.label = self.txt_label.text()
        self.data_changed.emit()

    # ---------- редактор точки ----------
    def show_point_editor(self, anim, curve_idx, point_idx):
        self.point_editor.set_point(anim, curve_idx, point_idx)
        self.point_editor.setVisible(True)
        self.sec_point.setVisible(True)
        self.sec_point.btn.setChecked(True)
        self.sec_point.content.setVisible(True)
        self.sec_point.btn.setArrowType(Qt.ArrowType.DownArrow)

    def hide_point_editor(self):
        self.point_editor.setVisible(False)
        self.sec_point.btn.setChecked(False)
        self.sec_point.content.setVisible(False)
        self.sec_point.btn.setArrowType(Qt.ArrowType.RightArrow)

    def retranslate(self):
        self.sec_anim.setTitle(tr("animation"))
        self.lbl_name.setText(tr("name"))
        self.lbl_label.setText(tr("label"))
        self.lbl_smooth.setText(tr("smoothing"))
        self.chk_jitter.setText(tr("point_jitter"))
        self.lbl_jitter_amp.setText(tr("jitter_amp"))
        self.sec_brush.setTitle(tr("brush_section"))
        self.chk_brush_master.setText(tr("brush_master"))
        self.chk_unified.setText(tr("brush_unified"))
        self.lbl_end_fade.setText(tr("brush_end_fade"))
        self.lbl_afterlife.setText(tr("brush_afterlife"))
        self.spn_afterlife.setToolTip(tr("brush_afterlife_hint"))
        self.lbl_global.setText(tr("brush_global_label"))
        self.lbl_seg.setText(tr("brush_segment_label"))
        self.lbl_seg_hint.setText(tr("brush_select_hint"))
        self.chk_seg_hold.setText(tr("brush_hold"))
        self.chk_seg_hold.setToolTip(tr("brush_hold_hint"))
        self.brush_presets.retranslate()
        self.global_brush_editor.retranslate()
        self.segment_brush_editor.retranslate()
        self.sec_curves.setTitle(tr("curve_settings"))
        self.curve_row_path.name_btn.setText(tr("curve_path"))
        self.curve_row_speed.name_btn.setText(tr("curve_speed"))
        self.sec_dev.setTitle(tr("deviation"))
        self.lbl_hybrid.setText(tr("hybrid_weight_perp"))
        self.lbl_fixed_dev.setText(tr("fixed_deviation_perp"))
        self.lbl_hybrid_along.setText(tr("hybrid_weight_along"))
        self.lbl_fixed_dev_along.setText(tr("fixed_deviation_along"))
        self.sec_mods.setTitle(tr("modifiers"))
        self._populate_mod_combo()
        self.btn_add_mod.setText(tr("add_modifier"))
        nm = tr("curve_path") if self.active_target == "path" else tr("curve_speed")
        self.lbl_mods_target.setText(f"{tr('mods_for')}: {nm}")
        self.sec_point.setTitle(tr("point_editor"))
        self.point_editor.retranslate()
        self.sec_udp.setTitle(tr("udp_group"))
        self.lbl_udp_host.setText(tr("udp_host"))
        self.lbl_udp_port.setText(tr("udp_port"))
        self.lbl_udp_hotkey.setText(tr("udp_hotkey"))
        self.btn_udp_send.setText(tr("udp_send"))
        self.lbl_udp_hint.setText(tr("udp_hint"))
        for w in self.modifier_widgets:
            w.retranslate()