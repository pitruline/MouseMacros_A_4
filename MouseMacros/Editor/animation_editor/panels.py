# -*- coding: utf-8 -*-
"""Панели: файлы, сворачиваемые секции, строки кривых."""
import sys, os
from pathlib import Path
from typing import Optional
from PyQt6.QtWidgets import (QWidget, QVBoxLayout, QHBoxLayout, QLabel, QComboBox,
    QListWidget, QListWidgetItem, QMenu, QMessageBox, QSlider, QToolButton,
    QCheckBox, QSizePolicy, QFrame)
from PyQt6.QtGui import QIcon, QPixmap
from PyQt6.QtCore import Qt, pyqtSignal, QSize, QEvent
from .utils import tr
from .models import AnimationFile
from .services import load_animation, scan_anim_files, save_animation, create_thumbnail

class CurveNameButton(QToolButton):
    activated = pyqtSignal()
    def __init__(self, text="", parent=None):
        super().__init__(parent)
        self.setText(text)
        self.setObjectName("CurveNameBtn")
        self.setCheckable(True)
        self.setToolButtonStyle(Qt.ToolButtonStyle.ToolButtonTextOnly)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        self.setMinimumHeight(26)
        self.clicked.connect(self.activated.emit)

class CollapsibleSection(QWidget):
    def __init__(self, title: str = "", parent=None):
        super().__init__(parent)
        lay = QVBoxLayout(self); lay.setContentsMargins(4, 4, 4, 4); lay.setSpacing(2)
        self.btn = QToolButton(); self.btn.setText(title)
        self.btn.setObjectName("SectionHeader")
        self.btn.setCheckable(True); self.btn.setChecked(True)
        self.btn.setToolButtonStyle(Qt.ToolButtonStyle.ToolButtonTextBesideIcon)
        self.btn.setArrowType(Qt.ArrowType.DownArrow)
        self.btn.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)
        self.btn.setFixedHeight(28); self.btn.clicked.connect(self._toggle)
        self.content = QWidget()
        self.content_layout = QVBoxLayout(self.content)
        self.content_layout.setContentsMargins(6, 6, 6, 6)
        lay.addWidget(self.btn); lay.addWidget(self.content)

    def _toggle(self):
        vis = self.btn.isChecked(); self.content.setVisible(vis)
        self.btn.setArrowType(Qt.ArrowType.DownArrow if vis else Qt.ArrowType.RightArrow)

    def setTitle(self, t): self.btn.setText(t)
    def add_widget(self, w): self.content_layout.addWidget(w)
    def add_layout(self, l): self.content_layout.addLayout(l)

class CurveVisibilityRow(QWidget):
    activate_requested = pyqtSignal(int)
    visibility_changed = pyqtSignal(int, bool)
    def __init__(self, curve_index: int, name: str, checked: bool, parent=None):
        super().__init__(parent)
        self.curve_index = curve_index
        lay = QHBoxLayout(self); lay.setContentsMargins(0, 0, 0, 0); lay.setSpacing(6)
        self.name_btn = CurveNameButton(name)
        self.name_btn.activated.connect(lambda: self.activate_requested.emit(self.curve_index))
        self.chk = QCheckBox()
        self.chk.setChecked(checked)
        self.chk.setToolTip(tr("visibility"))
        self.chk.toggled.connect(lambda v: self.visibility_changed.emit(self.curve_index, v))
        lay.addWidget(self.name_btn, 1)
        lay.addWidget(self.chk)

    def set_active(self, active: bool): self.name_btn.setChecked(active)
    def set_visible_state(self, vis: bool):
        self.chk.blockSignals(True); self.chk.setChecked(vis); self.chk.blockSignals(False)

class FilePanel(QWidget):
    file_selected = pyqtSignal(Path)

    def __init__(self, parent=None):
        super().__init__(parent)
        layout = QVBoxLayout(self); layout.setContentsMargins(4, 4, 4, 4); layout.setSpacing(4)
        self.thumb_size = 120
        self.sort_mode = "name"
        sort_row = QHBoxLayout()
        self.lbl_sort = QLabel(tr("sorting")); self.lbl_sort.setObjectName("FieldLabel")
        self.sort_combo = QComboBox()
        self.sort_combo.addItem(tr("sort_name"), "name")
        self.sort_combo.addItem(tr("sort_date"), "date")
        self.sort_combo.addItem(tr("sort_size"), "size")
        self.sort_combo.currentIndexChanged.connect(self._on_sort_change)
        sort_row.addWidget(self.lbl_sort); sort_row.addWidget(self.sort_combo, 1)
        layout.addLayout(sort_row)
        self.list = QListWidget()
        self.list.setViewMode(QListWidget.ViewMode.IconMode)
        self.list.setIconSize(QSize(self.thumb_size, self.thumb_size))
        self.list.setGridSize(QSize(self.thumb_size + 24, self.thumb_size + 44))
        self.list.setTextElideMode(Qt.TextElideMode.ElideRight)
        self.list.setUniformItemSizes(True)
        self._grid_busy = False
        self.list.viewport().installEventFilter(self)
        self.list.setResizeMode(QListWidget.ResizeMode.Adjust)
        self.list.setWrapping(True)
        self.list.setWordWrap(True)
        self.list.setSpacing(6)
        self.list.setMovement(QListWidget.Movement.Static)
        self.list.itemClicked.connect(self._on_item_clicked)
        self.list.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.list.customContextMenuRequested.connect(self._show_context_menu)
        layout.addWidget(self.list, 1)
        size_row = QHBoxLayout()
        self.lbl_thumb = QLabel(tr("thumb_size")); self.lbl_thumb.setObjectName("FieldLabel")
        self.slider_thumb = QSlider(Qt.Orientation.Horizontal)
        self.slider_thumb.setRange(48, 220); self.slider_thumb.setValue(self.thumb_size)
        self.slider_thumb.valueChanged.connect(self._on_thumb_size)
        size_row.addWidget(self.lbl_thumb); size_row.addWidget(self.slider_thumb, 1)
        layout.addLayout(size_row)
        self.root_folder: Optional[Path] = None

    def _on_sort_change(self, *a):
        self.sort_mode = self.sort_combo.currentData(); self.refresh()

    def _on_thumb_size(self, val):
        self.thumb_size = val
        self._update_grid()

    def eventFilter(self, obj, ev):
        if obj is self.list.viewport() and ev.type() == QEvent.Type.Resize:
            self._update_grid()
        return super().eventFilter(obj, ev)

    def _update_grid(self):
        """Ячейки растягиваются по ширине списка: нет рваного пустого края справа,
        а на узкой панели миниатюра сама уменьшается, а не вылезает."""
        if self._grid_busy:
            return
        vw = self.list.viewport().width()
        if vw < 60:
            return
        self._grid_busy = True
        try:
            # QListView в режиме иконок резервирует место под вертикальный скроллбар
            avail = vw - 22
            icon = int(max(40, min(self.thumb_size, avail - 24)))
            cell_min = icon + 24
            cols = max(1, avail // cell_min)
            gw = max(60, avail // cols - 1)
            self.list.setIconSize(QSize(icon, icon))
            self.list.setGridSize(QSize(gw, icon + 44))
        finally:
            self._grid_busy = False

    def set_root(self, root: Path): self.root_folder = root; self.refresh()

    def _file_sort_key(self, path: Path):
        if self.sort_mode == "date":
            try: return -path.stat().st_mtime
            except Exception: return 0
        if self.sort_mode == "size":
            try: return -path.stat().st_size
            except Exception: return 0
        return str(path.name).lower()

    def refresh(self):
        self.list.clear()
        if self.root_folder is None: return
        if not self.root_folder.exists():
            item = QListWidgetItem(tr("no_anim_folder"))
            item.setFlags(item.flags() & ~Qt.ItemFlag.ItemIsEnabled)
            self.list.addItem(item); return
        files = scan_anim_files(self.root_folder)
        files.sort(key=lambda p: self._file_sort_key(p))
        for path in files:
            anim = load_animation(path)
            name = anim.name if anim else path.stem
            icon = QIcon(create_thumbnail(anim, 240)) if anim else QIcon()
            item = QListWidgetItem(icon, name)
            item.setData(Qt.ItemDataRole.UserRole, path)
            item.setToolTip(str(path))
            self.list.addItem(item)

    def _on_item_clicked(self, item):
        path = item.data(Qt.ItemDataRole.UserRole)
        if path and isinstance(path, Path): self.file_selected.emit(path)

    def _show_context_menu(self, pos):
        item = self.list.itemAt(pos)
        if item is None: return
        path = item.data(Qt.ItemDataRole.UserRole)
        if not path or not isinstance(path, Path): return
        menu = QMenu(self)
        act_open = menu.addAction(tr("ctx_open"))
        act_dup = menu.addAction(tr("ctx_duplicate"))
        act_show = menu.addAction(tr("ctx_show_folder"))
        menu.addSeparator()
        act_delete = menu.addAction(tr("ctx_delete"))
        chosen = menu.exec(self.list.mapToGlobal(pos))
        if chosen == act_open:
            self.file_selected.emit(path)
        elif chosen == act_dup:
            self._duplicate_file(path)
        elif chosen == act_show:
            try:
                if sys.platform == "win32": os.startfile(str(path.parent))
                elif sys.platform == "darwin": os.system(f'open "{path.parent}"')
                else: os.system(f'xdg-open "{path.parent}"')
            except Exception: pass
        elif chosen == act_delete:
            answer = QMessageBox.question(
                self, tr("app_title"), f"{tr('confirm_delete')}\n\n{path.name}",
                QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.No)
            if answer == QMessageBox.StandardButton.Yes:
                try: path.unlink()
                except Exception: pass
                self.refresh()

    def _duplicate_file(self, path: Path):
        anim = load_animation(path)
        if anim is None: return
        stem = path.stem
        suffix = "_copy"
        new_name = stem + suffix
        counter = 2
        while (path.parent / f"{new_name}.anim").exists():
            new_name = f"{stem}{suffix}_{counter}"; counter += 1
        new_path = path.parent / f"{new_name}.anim"
        anim.name = new_name; anim.file_path = None
        save_animation(anim, new_path)
        self.refresh()

    def retranslate(self):
        self.lbl_sort.setText(tr("sorting"))
        self.sort_combo.setItemText(0, tr("sort_name"))
        self.sort_combo.setItemText(1, tr("sort_date"))
        self.sort_combo.setItemText(2, tr("sort_size"))
        self.lbl_thumb.setText(tr("thumb_size"))