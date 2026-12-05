# -*- coding: utf-8 -*-
"""Главное окно редактора."""
import copy
import json
import time
import socket
from pathlib import Path
from typing import Optional, List

from PyQt6.QtWidgets import (QMainWindow, QWidget, QVBoxLayout, QHBoxLayout,
                             QLabel, QLineEdit, QDoubleSpinBox, QSpinBox, QCheckBox, QSlider,
                             QSplitter, QToolBar, QFileDialog, QMessageBox, QApplication, QToolButton,
                             QPushButton, QWidgetAction, QMenu, QFrame)
from PyQt6.QtGui import QAction, QKeySequence, QShortcut, QGuiApplication
from PyQt6.QtCore import Qt, QTimer, QSize

from .utils import tr, clamp01, build_style, set_lang, CURRENT_LANG
from .models import AnimationFile
from .runtime import AnimRuntime
from .services import (EditorPrefs, get_anim_folder, find_settings_ini, read_ini_value,
                       load_animation, save_animation, scan_anim_files, validate_anim_name,
                       cleanup_udp_temp_files)
from .canvas import CurveCanvas
from .preview import PreviewWidget
from .panels import FilePanel
from .widgets import PropertiesPanel

try:
    from PyQt6.QtNetwork import QUdpSocket, QHostAddress
    HAS_NETWORK = True
except Exception:
    HAS_NETWORK = False


class MainWindow(QMainWindow):
    def __init__(self, ini_path: Path, prefs: EditorPrefs):
        super().__init__()
        self.ini_path = ini_path
        self.prefs = prefs
        self.anim_folder = get_anim_folder(ini_path, prefs)
        # папка пресетов кисти по умолчанию (если ещё не задана)
        if not self.prefs.get("brush_preset_folder", ""):
            self.prefs.set("brush_preset_folder", str(self.anim_folder / "BrushPresets"))
            self.prefs.save()
        self.anim: Optional[AnimationFile] = None
        self.dpi_scale = 1.0
        self.dirty = False
        self.undo_stack: List[dict] = []
        self.redo_stack: List[dict] = []
        self.runtime = AnimRuntime()
        try:
            _fps = float(read_ini_value(ini_path, "Settings", "AnimFps", "60") or 60)
        except Exception:
            _fps = 60.0
        self.runtime.set_timing(fps=_fps if _fps >= 1 else 60.0)
        self.playing = False
        self.play_t = 0.0
        self.play_start = 0.0
        self._was_playing_before_scrub = False
        self.play_timer = QTimer(self)
        self.play_timer.setInterval(16)
        self.play_timer.timeout.connect(self._on_play_tick)
        self._ack_socket = None
        self._ack_timer = None
        self._pending_ack = None
        self._last_valid_hotkey = "F5"
        self.udp_shortcut: Optional[QShortcut] = None
        self.setWindowTitle(tr("app_title"))
        self._restore_geometry()
        self._build_ui()
        self._build_menu()
        self._build_toolbar()
        self._build_statusbar()
        self._apply_prefs()
        self._load_file_list()
        self._update_undo_actions()
        self._setup_udp_hotkey()
        self.statusBar().showMessage(tr("status_ready"))
        self.home_shortcut = QShortcut(QKeySequence(Qt.Key.Key_Home), self)
        self.home_shortcut.activated.connect(self._fit_view)

    # ---------- геометрия окна ----------
    def _restore_geometry(self):
        scr = QGuiApplication.primaryScreen()
        avail = scr.availableGeometry() if scr else None
        w = int(self.prefs.get("win_w", 1500))
        h = int(self.prefs.get("win_h", 950))
        if avail is not None:
            w = max(980, min(w, avail.width()))
            h = max(640, min(h, avail.height()))
        self.resize(w, h)
        if avail is not None:
            self.move(avail.x() + (avail.width() - w) // 2,
                      avail.y() + (avail.height() - h) // 2)
        self._start_maximized = bool(self.prefs.get("win_max", False))
        self._splitters_inited = False
        self._load_fracs()

    def show_initial(self):
        """Показ окна с учётом сохранённого состояния «развёрнуто»."""
        if self._start_maximized:
            self.showMaximized()
        else:
            self.show()

    def showEvent(self, event):
        super().showEvent(event)
        if not self._splitters_inited:
            QTimer.singleShot(0, self._init_splitters)

    def resizeEvent(self, event):
        super().resizeEvent(event)
        # окно растёт/разворачивается — панели растут пропорционально (доли)
        if getattr(self, "_splitters_inited", False):
            self._apply_fracs()

    def _load_fracs(self):
        f = self.prefs.get("splitter_h_f", None)
        self._h_frac = None
        if (isinstance(f, list) and len(f) == 3
                and all(isinstance(x, (int, float)) and x > 0 for x in f)):
            s = float(sum(f))
            self._h_frac = [x / s for x in f]
        vf = self.prefs.get("splitter_v_f", None)
        top = 0.62
        if (isinstance(vf, list) and len(vf) == 2
                and all(isinstance(x, (int, float)) and x > 0 for x in vf)):
            top = vf[0] / float(sum(vf))
        self._v_frac = min(0.8, max(0.35, top))
        self._applying_split = False

    def _init_splitters(self):
        self._splitters_inited = True
        self._apply_fracs()

    def _apply_fracs(self):
        """Ширины панелей — ДОЛЯМИ окна, а не пикселями: в полном экране панели
        растут вместе с окном и ничего не «сжимается» к краю."""
        if self._applying_split:
            return
        self._applying_split = True
        try:
            sp = self.splitter
            total = sp.width() - (sp.count() - 1) * sp.handleWidth()
            if total >= 600:
                if self._h_frac is None:
                    # по умолчанию 15 % файлы / 61 % график / 24 % свойства;
                    # на маленьких окнах боковые панели подрезаются до минимумов
                    self._h_frac = [0.15, 0.61, 0.24]
                fw = max(self.file_panel.minimumWidth(), int(total * self._h_frac[0]))
                pw = max(self.props.minimumWidth(), int(total * self._h_frac[2]))
                mid = max(320, total - fw - pw)
                sp.setSizes([fw, mid, pw])
            vs = self.v_splitter
            vt = vs.height() - vs.handleWidth()
            if vt >= 400:
                top = int(vt * self._v_frac)
                top = max(vs.widget(0).minimumHeight(), min(top, vt - vs.widget(1).minimumHeight()))
                vs.setSizes([top, vt - top])
        finally:
            self._applying_split = False

    def _on_h_moved(self, *a):
        if self._applying_split:
            return
        hs = self.splitter.sizes()
        t = float(sum(hs))
        if t > 0 and all(x > 0 for x in hs):
            self._h_frac = [x / t for x in hs]

    def _on_v_moved(self, *a):
        if self._applying_split:
            return
        vs = self.v_splitter.sizes()
        t = float(sum(vs))
        if t > 0 and all(x > 0 for x in vs):
            self._v_frac = min(0.8, max(0.35, vs[0] / t))

    def _mk_bar(self) -> QFrame:
        """Панель-«плашка». Стиль по objectName, а не setStyleSheet на контейнере:
        иначе рамка каскадом рисуется вокруг каждой вложенной подписи."""
        bar = QFrame()
        bar.setObjectName("Bar")
        return bar

    @staticmethod
    def _mk_vsep() -> QFrame:
        sep = QFrame()
        sep.setObjectName("VSep")
        sep.setFixedSize(1, 20)
        return sep

    @staticmethod
    def _pair(label: QWidget, field: QWidget) -> QHBoxLayout:
        lay = QHBoxLayout()
        lay.setContentsMargins(0, 0, 0, 0)
        lay.setSpacing(5)
        lay.addWidget(label)
        lay.addWidget(field)
        return lay

    def _build_ui(self):
        central = QWidget()
        self.setCentralWidget(central)
        root_layout = QVBoxLayout(central)
        root_layout.setContentsMargins(6, 6, 6, 4)
        root_layout.setSpacing(6)

        # ---------- панель диапазона ----------
        self.range_panel = self._mk_bar()
        rp = QHBoxLayout(self.range_panel)
        rp.setContentsMargins(10, 5, 10, 5)
        rp.setSpacing(10)
        self.lbl_rp_title = QLabel(tr("range_axes"))
        self.lbl_rp_title.setObjectName("SectionTitle")
        rp.addWidget(self.lbl_rp_title)
        rp.addWidget(self._mk_vsep())
        self.lbl_grid_step = QLabel(tr("grid_step"))
        self.lbl_grid_step.setObjectName("FieldLabel")
        self.spn_grid_step = QDoubleSpinBox()
        self.spn_grid_step.setRange(0.01, 1.0)
        self.spn_grid_step.setSingleStep(0.05)
        self.spn_grid_step.setValue(0.1)
        self.spn_grid_step.setMinimumWidth(72)
        self.spn_grid_step.valueChanged.connect(self._on_grid_step_change)
        rp.addLayout(self._pair(self.lbl_grid_step, self.spn_grid_step))
        self.chk_snap = QCheckBox(tr("snap_grid"))
        self.chk_snap.toggled.connect(self._on_snap_change)
        rp.addWidget(self.chk_snap)
        rp.addWidget(self._mk_vsep())
        self.spn_xmin = self._mk_range_spin(-0.3)
        self.spn_xmax = self._mk_range_spin(1.3)
        self.spn_ymin = self._mk_range_spin(-1.3)
        self.spn_ymax = self._mk_range_spin(1.3)
        self.lbl_xmin = QLabel(tr("x_min"))
        self.lbl_xmax = QLabel(tr("x_max"))
        self.lbl_ymin = QLabel(tr("y_min"))
        self.lbl_ymax = QLabel(tr("y_max"))
        for lbl in (self.lbl_xmin, self.lbl_xmax, self.lbl_ymin, self.lbl_ymax):
            lbl.setObjectName("FieldLabel")
        for lbl, spn in [(self.lbl_xmin, self.spn_xmin), (self.lbl_xmax, self.spn_xmax),
                         (self.lbl_ymin, self.spn_ymin), (self.lbl_ymax, self.spn_ymax)]:
            rp.addLayout(self._pair(lbl, spn))
        self.btn_fit2 = QPushButton(tr("zoom_fit"))
        self.btn_fit2.clicked.connect(self._fit_view)
        rp.addWidget(self.btn_fit2)
        rp.addStretch(1)
        root_layout.addWidget(self.range_panel)

        # ---------- центр: график (+ползунок) / предпросмотр (+плеер) ----------
        self.v_splitter = QSplitter(Qt.Orientation.Vertical)
        self.v_splitter.setChildrenCollapsible(False)
        self.canvas = CurveCanvas(self.runtime)
        self.canvas.curve_changed.connect(self._on_canvas_change)
        self.canvas.request_undo_push.connect(self._push_undo)
        self.canvas.point_selection_changed.connect(self._on_point_selected)
        self.canvas.point_selection_cleared.connect(self._on_point_deselected)
        self.canvas.segment_selection_changed.connect(self._on_segment_selected)
        self.canvas.segment_selection_cleared.connect(self._on_segment_deselected)
        self.canvas.editing_curve_changed.connect(self._on_editing_curve_changed)
        self.canvas.hover_coords.connect(self._on_hover_coords)
        self.canvas.view_changed.connect(self._on_canvas_view_changed)

        # ползунок времени живёт ВНУТРИ контейнера графика (раньше это была отдельная
        # панель сплиттера, которую можно было схлопнуть в ноль)
        canvas_box = QWidget()
        cb = QVBoxLayout(canvas_box)
        cb.setContentsMargins(0, 0, 0, 0)
        cb.setSpacing(4)
        cb.addWidget(self.canvas, 1)
        self.slider_time_canvas = QSlider(Qt.Orientation.Horizontal)
        self.slider_time_canvas.setRange(0, 1000)
        self.slider_time_canvas.setFixedHeight(20)
        self.slider_time_canvas.sliderPressed.connect(self._on_scrub_start)
        self.slider_time_canvas.sliderMoved.connect(self._on_scrub_canvas)
        self.slider_time_canvas.sliderReleased.connect(self._on_scrub_end)
        cb.addWidget(self.slider_time_canvas)
        self.v_splitter.addWidget(canvas_box)

        preview_container = QWidget()
        pc_layout = QVBoxLayout(preview_container)
        pc_layout.setContentsMargins(0, 0, 0, 0)
        pc_layout.setSpacing(6)
        self.preview = PreviewWidget(self.runtime)
        self.preview.ab_changed.connect(self._on_preview_ab_changed)
        pc_layout.addWidget(self.preview, 1)

        # ---------- плеер: два ряда, чтобы ничего не сжималось ----------
        bar = self._mk_bar()
        bv = QVBoxLayout(bar)
        bv.setContentsMargins(10, 7, 10, 7)
        bv.setSpacing(7)
        row1 = QHBoxLayout()
        row1.setSpacing(8)
        self.btn_playpause = QToolButton()
        self.btn_playpause.setText("▶")
        self.btn_playpause.setToolTip(tr("play"))
        self.btn_playpause.setMinimumWidth(44)
        self.btn_playpause.clicked.connect(self._toggle_play_pause)
        self.btn_stop = QToolButton()
        self.btn_stop.setText("⏹")
        self.btn_stop.setToolTip(tr("stop"))
        self.btn_stop.setMinimumWidth(44)
        self.btn_stop.clicked.connect(self._stop)
        row1.addWidget(self.btn_playpause)
        row1.addWidget(self.btn_stop)
        self.slider_time = QSlider(Qt.Orientation.Horizontal)
        self.slider_time.setRange(0, 1000)
        self.slider_time.sliderPressed.connect(self._on_scrub_start)
        self.slider_time.sliderMoved.connect(self._on_scrub)
        self.slider_time.sliderReleased.connect(self._on_scrub_end)
        row1.addWidget(self.slider_time, 1)
        self.lbl_time = QLabel("0.00 / 1.00 s")
        self.lbl_time.setObjectName("ValueLabel")
        self.lbl_time.setStyleSheet("color:#9AA0A6; font-family: Consolas;")
        self.lbl_time.setMinimumWidth(96)
        self.lbl_time.setAlignment(Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter)
        row1.addWidget(self.lbl_time)
        bv.addLayout(row1)

        row2 = QHBoxLayout()
        row2.setSpacing(12)
        self.chk_loop = QCheckBox(tr("loop"))
        self.chk_loop.setChecked(True)
        row2.addWidget(self.chk_loop)
        self.chk_show_path = QCheckBox(tr("preview_path"))
        self.chk_show_path.setChecked(True)
        self.chk_show_path.toggled.connect(lambda v: self.preview.set_show_path(v))
        row2.addWidget(self.chk_show_path)
        self.chk_show_brush = QCheckBox(tr("preview_brush"))
        self.chk_show_brush.setChecked(True)
        self.chk_show_brush.toggled.connect(lambda v: self.preview.set_show_brush(v))
        row2.addWidget(self.chk_show_brush)
        row2.addStretch(1)
        self.lbl_duration = QLabel(tr("duration_short"))
        self.lbl_duration.setObjectName("FieldLabel")
        self.spn_duration = QSpinBox()
        self.spn_duration.setRange(50, 60000)
        self.spn_duration.setSingleStep(50)
        self.spn_duration.setValue(1000)
        self.spn_duration.setMinimumWidth(92)
        self.spn_duration.setSuffix(tr("unit_ms"))
        self.spn_duration.setToolTip(tr("duration"))
        self.spn_duration.valueChanged.connect(self._on_duration_change)
        row2.addLayout(self._pair(self.lbl_duration, self.spn_duration))
        self.lbl_loop_delay = QLabel(tr("loop_delay_short"))
        self.lbl_loop_delay.setObjectName("FieldLabel")
        self.spn_loop_delay = QSpinBox()
        self.spn_loop_delay.setRange(0, 10000)
        self.spn_loop_delay.setSingleStep(50)
        self.spn_loop_delay.setValue(0)
        self.spn_loop_delay.setMinimumWidth(92)
        self.spn_loop_delay.setSuffix(tr("unit_ms"))
        self.spn_loop_delay.setToolTip(tr("loop_delay"))
        row2.addLayout(self._pair(self.lbl_loop_delay, self.spn_loop_delay))
        self.btn_seed = QToolButton()
        self.btn_seed.setText("🎲")
        self.btn_seed.setToolTip(tr("reroll_seed"))
        self.btn_seed.setMinimumWidth(36)
        self.btn_seed.clicked.connect(self._reroll_seed)
        row2.addWidget(self.btn_seed)
        bv.addLayout(row2)
        pc_layout.addWidget(bar)
        self.v_splitter.addWidget(preview_container)
        self.v_splitter.setStretchFactor(0, 3)
        self.v_splitter.setStretchFactor(1, 2)
        canvas_box.setMinimumHeight(260)
        preview_container.setMinimumHeight(240)

        # ---------- горизонтальный сплиттер: файлы | центр | свойства ----------
        self.splitter = QSplitter(Qt.Orientation.Horizontal)
        self.splitter.setChildrenCollapsible(False)
        self.file_panel = FilePanel()
        self.file_panel.file_selected.connect(self._on_file_selected)
        self.file_panel.setMinimumWidth(220)
        self.splitter.addWidget(self.file_panel)
        self.splitter.addWidget(self.v_splitter)
        self.props = PropertiesPanel(self.prefs)
        self.props.data_changed.connect(self._on_props_change)
        self.props.mods_changed.connect(self._on_mods_change)
        self.props.activate_curve_requested.connect(self._on_activate_curve_requested)
        self.props.visibility_toggled.connect(self._on_visibility_toggled)
        self.props.point_editor.point_changed.connect(self._on_point_editor_change)
        self.props.point_editor.request_undo_push.connect(self._push_undo)
        self.props.request_undo_push.connect(self._push_undo)
        self.props.btn_udp_send.clicked.connect(self._send_udp)
        self.props.setMinimumWidth(400)
        self.splitter.addWidget(self.props)
        # при росте окна лишнее место идёт во все три панели, но больше всего — в центр
        self.splitter.setStretchFactor(0, 2)
        self.splitter.setStretchFactor(1, 9)
        self.splitter.setStretchFactor(2, 3)
        self.splitter.setSizes([280, 860, 380])
        self.splitter.splitterMoved.connect(self._on_h_moved)
        self.v_splitter.splitterMoved.connect(self._on_v_moved)
        root_layout.addWidget(self.splitter, 1)

    def _mk_range_spin(self, value):
        s = QDoubleSpinBox()
        s.setRange(-100, 100)
        s.setSingleStep(0.1)
        s.setValue(value)
        s.setMinimumWidth(76)
        s.setDecimals(2)
        s.valueChanged.connect(self._on_range_change)
        return s

    def _build_statusbar(self):
        sb = self.statusBar()
        self.st_dirty = QLabel("●")
        self.st_dirty.setFixedWidth(28)
        self.st_dirty.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.st_dirty.setStyleSheet("color: #3DDC63; font-size: 18px;")
        self.st_dirty.setToolTip(tr("all_saved"))
        sb.addPermanentWidget(self.st_dirty)
        self.st_curve = QLabel()
        self.st_coords = QLabel()
        self.st_point = QLabel()
        self.st_time = QLabel()
        self.st_file = QLabel()
        for w in (self.st_curve, self.st_coords, self.st_point, self.st_time, self.st_file):
            w.setStyleSheet("color:#9AA0A6; padding: 0 8px;")
            sb.addPermanentWidget(w)
        self._update_status_curve(0)
        self.st_coords.setText(f"{tr('hover')}: —")
        self.st_point.setText(f"{tr('sel_point')}: —")
        self.st_time.setText("")
        self.st_file.setText("—")

    def _build_menu(self):
        menubar = self.menuBar()
        self.menu_file = menubar.addMenu(tr("file"))
        self.act_new = QAction(tr("file_new"), self)
        self.act_new.setShortcut(QKeySequence.StandardKey.New)
        self.act_new.triggered.connect(self._new_file)
        self.menu_file.addAction(self.act_new)
        self.act_save = QAction(tr("file_save"), self)
        self.act_save.setShortcut(QKeySequence.StandardKey.Save)
        self.act_save.triggered.connect(self._save_file)
        self.menu_file.addAction(self.act_save)
        self.act_save_as = QAction(tr("file_save_as"), self)
        self.act_save_as.setShortcut(QKeySequence("Ctrl+Shift+S"))
        self.act_save_as.triggered.connect(self._save_file_as)
        self.menu_file.addAction(self.act_save_as)
        self.act_dup_anim = QAction(tr("file_duplicate"), self)
        self.act_dup_anim.setShortcut(QKeySequence("Ctrl+D"))
        self.act_dup_anim.triggered.connect(self._duplicate_anim)
        self.menu_file.addAction(self.act_dup_anim)
        self.menu_file.addSeparator()
        self.act_reload = QAction(tr("file_reload"), self)
        self.act_reload.triggered.connect(self._load_file_list)
        self.menu_file.addAction(self.act_reload)
        self.menu_file.addSeparator()
        self.act_folder = QAction(tr("anim_folder"), self)
        self.act_folder.triggered.connect(self._choose_anim_folder)
        self.menu_file.addAction(self.act_folder)

        self.menu_edit = menubar.addMenu(tr("edit"))
        self.act_undo = QAction(tr("undo"), self)
        self.act_undo.setShortcut(QKeySequence.StandardKey.Undo)
        self.act_undo.triggered.connect(self._undo)
        self.menu_edit.addAction(self.act_undo)
        self.act_redo = QAction(tr("redo"), self)
        self.act_redo.setShortcut(QKeySequence("Ctrl+Y"))
        self.act_redo.triggered.connect(self._redo)
        self.menu_edit.addAction(self.act_redo)

        self.menu_view = menubar.addMenu(tr("view"))
        self.act_toggle_files = QAction(tr("files_panel"), self)
        self.act_toggle_files.setCheckable(True)
        self.act_toggle_files.setChecked(True)
        self.act_toggle_files.toggled.connect(self.file_panel.setVisible)
        self.menu_view.addAction(self.act_toggle_files)
        self.act_toggle_range = QAction(tr("range_panel"), self)
        self.act_toggle_range.setCheckable(True)
        self.act_toggle_range.setChecked(True)
        self.act_toggle_range.toggled.connect(self.range_panel.setVisible)
        self.menu_view.addAction(self.act_toggle_range)
        self.menu_view.addSeparator()
        self.menu_lang = self.menu_view.addMenu(tr("lang"))
        self.act_lang_ru = QAction(tr("lang_ru"), self)
        self.act_lang_ru.setCheckable(True)
        self.act_lang_ru.setChecked(CURRENT_LANG == "ru")
        self.act_lang_ru.triggered.connect(lambda: self._set_lang("ru"))
        self.menu_lang.addAction(self.act_lang_ru)
        self.act_lang_en = QAction(tr("lang_en"), self)
        self.act_lang_en.setCheckable(True)
        self.act_lang_en.setChecked(CURRENT_LANG == "en")
        self.act_lang_en.triggered.connect(lambda: self._set_lang("en"))
        self.menu_lang.addAction(self.act_lang_en)
        dpi_widget = QWidget()
        dpi_layout = QHBoxLayout(dpi_widget)
        dpi_layout.setContentsMargins(8, 2, 8, 2)
        self.lbl_dpi = QLabel(tr("dpi_scale"))
        self.lbl_dpi.setObjectName("FieldLabel")
        self.slider_dpi = QSlider(Qt.Orientation.Horizontal)
        self.slider_dpi.setRange(50, 200)
        self.slider_dpi.setValue(100)
        self.slider_dpi.setFixedWidth(140)
        self.lbl_dpi_val = QLabel("100%")
        self.lbl_dpi_val.setObjectName("ValueLabel")
        self.lbl_dpi_val.setFixedWidth(44)
        self.slider_dpi.valueChanged.connect(self._on_dpi_slider_moved)
        self.btn_dpi_apply = QPushButton(tr("apply"))
        self.btn_dpi_apply.clicked.connect(self._on_dpi_apply)
        dpi_layout.addWidget(self.lbl_dpi)
        dpi_layout.addWidget(self.slider_dpi)
        dpi_layout.addWidget(self.lbl_dpi_val)
        dpi_layout.addWidget(self.btn_dpi_apply)
        dpi_action = QWidgetAction(self.menu_view)
        dpi_action.setDefaultWidget(dpi_widget)
        self.menu_view.addAction(dpi_action)

    def _on_dpi_slider_moved(self, val):
        self.lbl_dpi_val.setText(f"{val}%")

    def _build_toolbar(self):
        tb = QToolBar("main")
        tb.setMovable(False)
        self.addToolBar(tb)
        self.btn_new = QAction(tr("file_new"), self)
        self.btn_new.triggered.connect(self._new_file)
        tb.addAction(self.btn_new)
        self.btn_save = QAction(tr("file_save"), self)
        self.btn_save.triggered.connect(self._save_file)
        tb.addAction(self.btn_save)
        self.btn_dup = QAction(tr("file_duplicate"), self)
        self.btn_dup.triggered.connect(self._duplicate_anim)
        tb.addAction(self.btn_dup)
        self.btn_reload = QAction(tr("file_reload"), self)
        self.btn_reload.triggered.connect(self._load_file_list)
        tb.addAction(self.btn_reload)
        tb.addSeparator()
        self.tb_undo = QAction(tr("undo"), self)
        self.tb_undo.triggered.connect(self._undo)
        tb.addAction(self.tb_undo)
        self.tb_redo = QAction(tr("redo"), self)
        self.tb_redo.triggered.connect(self._redo)
        tb.addAction(self.tb_redo)
        tb.addSeparator()
        self.btn_fit = QAction(tr("zoom_fit"), self)
        self.btn_fit.triggered.connect(self._fit_view)
        self.menu_view.insertAction(self.act_toggle_files, self.btn_fit)
        self.menu_view.insertSeparator(self.act_toggle_files)

    def _apply_prefs(self):
        dpi_val = int(self.prefs.get("dpi", 100))
        self.slider_dpi.setValue(dpi_val)
        self.lbl_dpi_val.setText(f"{dpi_val}%")
        self._on_dpi_apply()
        self.props.txt_udp_host.setText(str(self.prefs.get("udp_host", "127.0.0.1")))
        self.props.spn_udp_port.setValue(int(self.prefs.get("udp_port", 34577)))
        self.props.txt_udp_hotkey.setText(str(self.prefs.get("udp_hotkey", "F5")))
        self.props.txt_udp_hotkey.editingFinished.connect(self._setup_udp_hotkey)
        self.spn_duration.setValue(int(self.prefs.get("duration_ms", 1000)))
        self.chk_loop.setChecked(bool(self.prefs.get("loop", True)))
        self.spn_loop_delay.setValue(int(self.prefs.get("loop_delay_ms", 0)))
        # видимость предпросмотра
        self.chk_show_path.setChecked(bool(self.prefs.get("preview_show_path", True)))
        self.chk_show_brush.setChecked(bool(self.prefs.get("preview_show_brush", True)))
        self.preview.set_show_path(self.chk_show_path.isChecked())
        self.preview.set_show_brush(self.chk_show_brush.isChecked())
        thumb = int(self.prefs.get("thumb_size", 120))
        self.file_panel.slider_thumb.setValue(thumb)
        self.file_panel.slider_thumb.valueChanged.connect(lambda v: self.prefs.set("thumb_size", v))

    def _save_prefs(self):
        self.prefs.set("lang", CURRENT_LANG)
        self.prefs.set("dpi", self.slider_dpi.value())
        self.prefs.set("udp_host", self.props.txt_udp_host.text())
        self.prefs.set("udp_port", self.props.spn_udp_port.value())
        self.prefs.set("udp_hotkey", self.props.txt_udp_hotkey.text())
        self.prefs.set("duration_ms", self.spn_duration.value())
        self.prefs.set("loop", self.chk_loop.isChecked())
        self.prefs.set("loop_delay_ms", self.spn_loop_delay.value())
        self.prefs.set("preview_show_path", self.chk_show_path.isChecked())
        self.prefs.set("preview_show_brush", self.chk_show_brush.isChecked())
        # размер «обычного» окна (не развёрнутого), иначе после выхода из полного
        # экрана окно останется размером с монитор
        ng = self.normalGeometry() if (self.isMaximized() or self.isFullScreen()) else self.geometry()
        self.prefs.set("win_w", int(ng.width()))
        self.prefs.set("win_h", int(ng.height()))
        self.prefs.set("win_max", bool(self.isMaximized()))
        if self._h_frac:
            self.prefs.set("splitter_h_f", [round(x, 4) for x in self._h_frac])
        self.prefs.set("splitter_v_f", [round(self._v_frac, 4), round(1.0 - self._v_frac, 4)])
        self.prefs.set("anim_folder_path", str(self.anim_folder))
        self.prefs.save()

    def closeEvent(self, event):
        if not self._confirm_unsaved():
            event.ignore()
            return
        self._save_prefs()
        self._cleanup_ack()
        try:
            cleanup_udp_temp_files(self.anim_folder)
        except Exception:
            pass
        super().closeEvent(event)

    def keyPressEvent(self, event):
        if event.key() == Qt.Key.Key_Space:
            focused = QApplication.focusWidget()
            if focused and isinstance(focused, (QLineEdit, QSpinBox, QDoubleSpinBox)):
                super().keyPressEvent(event)
                return
            self._toggle_play_pause()
            return
        super().keyPressEvent(event)

    def _setup_udp_hotkey(self):
        key_text = self.props.txt_udp_hotkey.text().strip() or "F5"
        seq = QKeySequence(key_text)
        if seq.isEmpty():
            self.statusBar().showMessage(f"{tr('invalid_hotkey')}: {key_text}")
            self.props.txt_udp_hotkey.blockSignals(True)
            self.props.txt_udp_hotkey.setText(self._last_valid_hotkey)
            self.props.txt_udp_hotkey.blockSignals(False)
            key_text = self._last_valid_hotkey
            seq = QKeySequence(key_text)
        self._last_valid_hotkey = key_text
        if self.udp_shortcut is not None:
            self.udp_shortcut.deleteLater()
        try:
            self.udp_shortcut = QShortcut(seq, self)
            self.udp_shortcut.activated.connect(self._send_udp)
        except Exception:
            self.statusBar().showMessage(f"{tr('invalid_hotkey')}: {key_text}")
        self.prefs.set("udp_hotkey", key_text)

    # ---------- undo/redo ----------
    def _snapshot(self):
        if self.anim is None:
            return None
        return copy.deepcopy(self.anim.to_dict())

    def _restore(self, snapshot):
        if snapshot is None:
            return
        path = self.anim.file_path if self.anim else None
        self.anim = AnimationFile.from_dict(snapshot, path)
        self._bind_anim()
        self.dirty = True
        self._update_status_file()

    def _push_undo(self):
        snap = self._snapshot()
        if snap is None:
            return
        self.undo_stack.append(snap)
        if len(self.undo_stack) > 50:
            self.undo_stack.pop(0)
        self.redo_stack.clear()
        self._update_undo_actions()

    def _undo(self):
        if not self.undo_stack:
            return
        self.redo_stack.append(self._snapshot())
        if len(self.redo_stack) > 50:
            self.redo_stack.pop(0)
        self._restore(self.undo_stack.pop())
        self._update_undo_actions()

    def _redo(self):
        if not self.redo_stack:
            return
        self.undo_stack.append(self._snapshot())
        if len(self.undo_stack) > 50:
            self.undo_stack.pop(0)
        self._restore(self.redo_stack.pop())
        self._update_undo_actions()

    def _update_undo_actions(self):
        hu = len(self.undo_stack) > 0
        hr = len(self.redo_stack) > 0
        self.act_undo.setEnabled(hu)
        self.act_redo.setEnabled(hr)
        self.tb_undo.setEnabled(hu)
        self.tb_redo.setEnabled(hr)

    def _confirm_unsaved(self) -> bool:
        if not self.dirty or self.anim is None:
            return True
        answer = QMessageBox.question(
            self, tr("app_title"), tr("unsaved_changes"),
            QMessageBox.StandardButton.Save |
            QMessageBox.StandardButton.Discard |
            QMessageBox.StandardButton.Cancel,
            QMessageBox.StandardButton.Save)
        if answer == QMessageBox.StandardButton.Save:
            self._save_file()
            return not self.dirty
        if answer == QMessageBox.StandardButton.Discard:
            return True
        return False

    def _sync_ref_distance(self):
        """Общая опорная дистанция для канваса и рантайма (оверлей Инерции)."""
        ref = max(50.0, self.preview.distance())
        self.canvas.ref_distance = ref
        self.runtime.ref_distance = ref

    def _bind_anim(self):
        self.runtime.set_anim(self.anim)
        self.canvas.set_animation(self.anim)
        self.props.set_animation(self.anim)
        self.props.set_active_curve(self.canvas.editing_curve)
        self._sync_ref_distance()
        self.preview.rebuild_path()
        self.preview.brush_clear()
        self.preview.update()
        self._update_status_curve(self.canvas.editing_curve)
        self._update_status_point(None, None)
        self._sync_range_spins()

    def _new_file(self):
        if not self._confirm_unsaved():
            return
        self._stop()
        self.anim = AnimationFile()
        self.anim.name = self._next_name()
        self._bind_anim()
        self.undo_stack.clear()
        self.redo_stack.clear()
        self._update_undo_actions()
        self.dirty = True
        self._update_status_file()
        self.statusBar().showMessage(tr("status_editing"))
        self._fit_view()

    def _next_name(self):
        existing = {p.stem.lower() for p in scan_anim_files(self.anim_folder)}
        i = 1
        while True:
            name = f"anim_{i:03d}"
            if name.lower() not in existing:
                return name
            i += 1

    def _duplicate_anim(self):
        if self.anim is None:
            return
        if not self._confirm_unsaved():
            return
        snap = copy.deepcopy(self.anim.to_dict())
        base = (self.anim.name or "anim") + "_copy"
        existing = {p.stem.lower() for p in scan_anim_files(self.anim_folder)}
        name = base
        i = 2
        while name.lower() in existing:
            name = f"{base}_{i}"
            i += 1
        snap["name"] = name
        self._stop()
        self.anim = AnimationFile.from_dict(snap, None)
        self._bind_anim()
        self.undo_stack.clear()
        self.redo_stack.clear()
        self._update_undo_actions()
        self.dirty = True
        self._update_status_file()
        self.statusBar().showMessage(f"{tr('duplicated')}: {name}")

    def _save_file(self):
        if self.anim is None:
            return
        if self.anim.file_path is None:
            self._save_file_as()
            return
        err = validate_anim_name(self.anim.name, self.anim_folder, self.anim.file_path)
        if err:
            QMessageBox.warning(self, tr("app_title"), f"{tr(err)}: {self.anim.name}")
            return
        save_animation(self.anim, self.anim.file_path)
        self.dirty = False
        self._update_status_file()
        self.statusBar().showMessage(f"{tr('saved')}: {self.anim.file_path.name}")
        self._load_file_list()

    def _save_file_as(self):
        if self.anim is None:
            return
        start_dir = str(self.anim_folder) if self.anim_folder.exists() else str(Path.home())
        path, _ = QFileDialog.getSaveFileName(self, tr("file_save_as"), start_dir,
                                              "Animation files (*.anim);;All files (*)")
        if path:
            p = Path(path)
            if not p.suffix:
                p = p.with_suffix(".anim")
            err = validate_anim_name(p.stem, self.anim_folder, p)
            if err:
                QMessageBox.warning(self, tr("app_title"), f"{tr(err)}: {p.stem}")
                return
            save_animation(self.anim, p)
            self.dirty = False
            self._update_status_file()
            self.statusBar().showMessage(f"{tr('saved')}: {p.name}")
            self._load_file_list()

    def _on_file_selected(self, path: Path):
        if not self._confirm_unsaved():
            return
        anim = load_animation(path)
        if anim is None:
            QMessageBox.warning(self, tr("app_title"), f"Cannot load: {path}")
            return
        self._stop()
        self.anim = anim
        self._bind_anim()
        self.undo_stack.clear()
        self.redo_stack.clear()
        self._update_undo_actions()
        self.dirty = False
        self._update_status_file()
        self.statusBar().showMessage(f"{tr('loaded')}: {path.name}")

    def _load_file_list(self):
        self.file_panel.set_root(self.anim_folder)

    def _choose_anim_folder(self):
        folder = QFileDialog.getExistingDirectory(self, tr("choose_anim_folder"), str(self.anim_folder))
        if folder:
            self.anim_folder = Path(folder)
            self.prefs.set("anim_folder_path", folder)
            self.prefs.save()
            self._load_file_list()
            self.statusBar().showMessage(f"{tr('anim_folder')}: {folder}")

    def _refresh_trajectory(self):
        if self.anim is not None:
            self.canvas.smoothing = int(self.anim.smoothing)
        self.runtime.rebuild()
        self.preview.rebuild_path()
        self.preview.update()
        self._sync_ref_distance()
        self.canvas.update()

    def _on_canvas_change(self):
        self.dirty = True
        self._refresh_trajectory()
        self._update_status_file()
        if self.canvas.selected_curve is not None:
            self._update_status_point(self.canvas.selected_curve, self.canvas.selected_point)

    def _on_props_change(self):
        self.dirty = True
        self._refresh_trajectory()
        self._update_status_file()

    def _on_mods_change(self):
        self.dirty = True
        self._refresh_trajectory()
        self._update_status_file()

    def _on_point_editor_change(self):
        self.dirty = True
        self._refresh_trajectory()
        self._update_status_file()
        if self.canvas.selected_curve is not None:
            self._update_status_point(self.canvas.selected_curve, self.canvas.selected_point)

    def _on_activate_curve_requested(self, ci):
        if self.canvas.editing_curve != ci:
            self.canvas.set_editing_curve(ci)
            self._on_editing_curve_changed(ci)

    def _on_visibility_toggled(self, ci, visible):
        if self.anim is None:
            return
        if ci == 0:
            self.anim.path_curve.visible = visible
        else:
            self.anim.speed_curve.visible = visible
        self._refresh_trajectory()

    def _on_editing_curve_changed(self, ci):
        self.props.set_active_curve(ci)
        self._update_status_curve(ci)
        self.props.hide_point_editor()
        self._sync_range_spins()

    def _on_preview_ab_changed(self):
        self._sync_ref_distance()
        self.canvas.update()

    def _on_duration_change(self, val):
        self.preview.set_duration(val)
        self.canvas.update()
        if self.playing:
            self.play_start = time.perf_counter() - self.play_t * (max(0.001, val / 1000.0))

    def _reroll_seed(self):
        # reroll_seed сам пересобирает таблицы (профиль скорости, Поступь)
        self.runtime.reroll_seed()
        self._refresh_trajectory()
        self.statusBar().showMessage(f"seed: {self.runtime.seed}")

    # ---------- воспроизведение ----------
    def _toggle_play_pause(self):
        if self.playing:
            self._pause()
        else:
            self._play()

    def _update_playpause_button(self):
        if self.playing:
            self.btn_playpause.setText("⏸")
            self.btn_playpause.setToolTip(tr("pause"))
        else:
            self.btn_playpause.setText("▶")
            self.btn_playpause.setToolTip(tr("play"))

    def _play(self):
        if self.anim is None:
            self.statusBar().showMessage(tr("no_anim"))
            return
        if not self.playing:
            self.preview.clear_cursor_override()
            self.runtime.reroll_seed()
            self.preview.rebuild_path()
            self.preview.brush_begin()
            dur_s = max(0.001, self.spn_duration.value() / 1000.0)
            self.play_start = time.perf_counter() - self.play_t * dur_s
            self.playing = True
            self.play_timer.start()
            self._update_playpause_button()

    def _pause(self):
        self.playing = False
        self.play_timer.stop()
        self._update_playpause_button()

    def _stop(self):
        self.playing = False
        self.play_timer.stop()
        self.play_t = 0.0
        self.preview.set_playhead(None)
        self.canvas.set_playhead(None)
        self.slider_time.blockSignals(True)
        self.slider_time.setValue(0)
        self.slider_time.blockSignals(False)
        self.slider_time_canvas.blockSignals(True)
        self.slider_time_canvas.setValue(0)
        self.slider_time_canvas.blockSignals(False)
        self._update_time_label(0.0)
        self._update_playpause_button()
        self.preview.clear_cursor_override()
        self.preview.brush_clear()

    def _on_play_tick(self):
        now = time.perf_counter()
        dur_s = max(0.001, self.spn_duration.value() / 1000.0)
        t = (now - self.play_start) / dur_s
        if t < 0:
            self._apply_playhead(0.0)
            return
        if t >= 1.0:
            if self.chk_loop.isChecked():
                self.runtime.reroll_seed()
                self.preview.rebuild_path()
                self.preview.brush_begin()
                delay_s = self.spn_loop_delay.value() / 1000.0
                self.play_start = now + delay_s
                self._apply_playhead(0.0)
                return
            else:
                self._pause()
                self.preview.brush_end()
                self._return_cursor_to_a()
                return
        self.play_t = t
        self._apply_playhead(t)

    def _apply_playhead(self, t):
        val = int(clamp01(t) * 1000)
        self.slider_time.blockSignals(True)
        self.slider_time.setValue(val)
        self.slider_time.blockSignals(False)
        self.slider_time_canvas.blockSignals(True)
        self.slider_time_canvas.setValue(val)
        self.slider_time_canvas.blockSignals(False)
        self._update_time_label(t)
        self.preview.set_playhead(t)
        self.canvas.set_playhead(t)

    def _update_time_label(self, t):
        dur_s = max(0.001, self.spn_duration.value() / 1000.0)
        self.lbl_time.setText(f"{t * dur_s:.2f} / {dur_s:.2f} s")
        self.st_time.setText(f"t = {t * dur_s * 1000:.0f} / {dur_s * 1000:.0f} ms")

    def _return_cursor_to_a(self):
        self.preview.set_cursor_override(self.preview.ax, self.preview.ay)
        self.play_t = 0.0
        self.slider_time.blockSignals(True)
        self.slider_time.setValue(0)
        self.slider_time.blockSignals(False)
        self.slider_time_canvas.blockSignals(True)
        self.slider_time_canvas.setValue(0)
        self.slider_time_canvas.blockSignals(False)
        self._update_time_label(0.0)
        self.canvas.set_playhead(0.0)

    def _on_scrub_start(self):
        self._was_playing_before_scrub = self.playing
        self._pause()

    def _on_scrub(self, v):
        self.play_t = v / 1000.0
        self._apply_playhead(self.play_t)

    def _on_scrub_canvas(self, v):
        self.play_t = v / 1000.0
        self._apply_playhead(self.play_t)

    def _on_scrub_end(self):
        if self._was_playing_before_scrub:
            self._play()

    # ---------- сетка / диапазон ----------
    def _on_grid_step_change(self, val):
        self.canvas.grid_step = val
        self.canvas.update()

    def _on_snap_change(self, checked):
        self.canvas.snap_to_grid = checked

    def _on_range_change(self, *a):
        self.canvas.set_view_range(self.spn_xmin.value(), self.spn_xmax.value(),
                                   self.spn_ymin.value(), self.spn_ymax.value(), notify=False)

    def _on_canvas_view_changed(self, xmin, xmax, ymin, ymax):
        self._sync_range_spins()

    def _sync_range_spins(self):
        for spn, val in [(self.spn_xmin, self.canvas.x_min), (self.spn_xmax, self.canvas.x_max),
                         (self.spn_ymin, self.canvas.y_min), (self.spn_ymax, self.canvas.y_max)]:
            spn.blockSignals(True)
            spn.setValue(round(val, 3))
            spn.blockSignals(False)

    def _fit_view(self):
        self.canvas.zoom_fit()
        self._sync_range_spins()

    def _on_dpi_apply(self):
        val = self.slider_dpi.value()
        self.dpi_scale = val / 100.0
        self.lbl_dpi_val.setText(f"{val}%")
        QApplication.instance().setStyleSheet(build_style(self.dpi_scale))

    # ---------- выделение сегмента ----------
    def _on_segment_selected(self, seg):
        self.props.set_selected_segment(seg)

    def _on_segment_deselected(self):
        self.props.set_selected_segment(None)

    # ---------- UDP ----------
    def _send_udp(self):
        if self.anim is None:
            self.statusBar().showMessage(tr("no_anim"))
            return
        host = self.props.txt_udp_host.text().strip() or "127.0.0.1"
        port = self.props.spn_udp_port.value()
        dur = self.spn_duration.value()
        screen = QGuiApplication.primaryScreen()
        dpr = screen.devicePixelRatio() if screen else 1.0
        ax, ay = int(round(self.preview.ax * dpr)), int(round(self.preview.ay * dpr))
        bx, by = int(round(self.preview.bx * dpr)), int(round(self.preview.by * dpr))
        name = self.anim.name or "anim"
        temp_name = f"_udp_{name}"
        temp_path = self.anim_folder / f"{temp_name}.anim"
        if temp_path.exists():
            try:
                temp_path.unlink()
            except Exception:
                pass
        try:
            tmp_anim = copy.deepcopy(self.anim)
            tmp_anim.name = temp_name
            save_animation(tmp_anim, temp_path)
        except Exception as e:
            QMessageBox.warning(self, tr("app_title"), f"{tr('udp_error')}: {e}")
            return
        raw_macro = f"Mouse({ax},{ay},screen), {dur}, Mouse({bx},{by},Anim={temp_name},screen)"
        payload = {
            "protocol": "mousemacros-anim", "version": 7, "cmd": "play",
            "anim_name": temp_name, "anim_file": temp_path.name,
            "duration_ms": dur, "seed": self.runtime.seed,
            "mouse_a": {"x": ax, "y": ay}, "mouse_b": {"x": bx, "y": by},
            "macro": raw_macro,
        }
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self._cleanup_ack()
        self._pending_ack = temp_name
        if HAS_NETWORK:
            try:
                self._ack_socket = QUdpSocket(self)
                self._ack_socket.bind(QHostAddress.SpecialAddress.AnyIPv4, 0)
                self._ack_socket.readyRead.connect(self._on_ack_ready)
                self._ack_socket.writeDatagram(data, QHostAddress(host), port)
                self._ack_timer = QTimer(self)
                self._ack_timer.setSingleShot(True)
                self._ack_timer.timeout.connect(self._on_ack_timeout)
                self._ack_timer.start(2000)
                self.statusBar().showMessage(f"{tr('udp_sent')}{host}:{port} — {tr('ack_waiting')}")
            except Exception as e:
                QMessageBox.warning(self, tr("app_title"), f"{tr('udp_error')}: {e}")
        else:
            try:
                sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                sock.sendto(data, (host, port))
                sock.close()
                self.statusBar().showMessage(f"{tr('udp_sent')}{host}:{port}")
            except Exception as e:
                QMessageBox.warning(self, tr("app_title"), f"{tr('udp_error')}: {e}")

    def _cleanup_ack(self):
        if self._ack_timer is not None:
            self._ack_timer.stop()
            self._ack_timer.deleteLater()
            self._ack_timer = None
        if self._ack_socket is not None:
            try:
                self._ack_socket.readyRead.disconnect()
            except Exception:
                pass
            try:
                self._ack_socket.close()
            except Exception:
                pass
            self._ack_socket.deleteLater()
            self._ack_socket = None
        self._pending_ack = None

    def _on_ack_ready(self):
        if self._ack_socket is None:
            return
        while self._ack_socket.hasPendingDatagrams():
            n = self._ack_socket.pendingDatagramSize()
            datagram, _sender_host, _sender_port = self._ack_socket.readDatagram(n)
            try:
                text = bytes(datagram).decode("utf-8", errors="ignore")
            except Exception:
                text = ""
            if self._pending_ack and self._pending_ack in text:
                self.statusBar().showMessage(f"{tr('ack_ok')}: {self._pending_ack}")
                self._cleanup_ack()
                return

    def _on_ack_timeout(self):
        self.statusBar().showMessage(f"{tr('ack_fail')}: {self._pending_ack or ''}")
        self._cleanup_ack()

    # ---------- статусбар ----------
    def _update_status_curve(self, ci):
        nm = tr("curve_path") if ci == 0 else tr("curve_speed")
        self.st_curve.setText(f"{tr('active_curve')}: {nm}")

    def _on_hover_coords(self, x, y):
        self.st_coords.setText(f"{tr('hover')}: X {x:7.3f}  Y {y:7.3f}")

    def _on_point_selected(self, ci, pi):
        self.props.show_point_editor(self.anim, ci, pi)
        self._update_status_point(ci, pi)

    def _on_point_deselected(self):
        self.props.hide_point_editor()
        self._update_status_point(None, None)

    def _update_status_point(self, ci, pi):
        if ci is None or pi is None or self.anim is None:
            self.st_point.setText(f"{tr('sel_point')}: —")
            return
        curve = self.anim.path_curve if ci == 0 else self.anim.speed_curve
        if pi >= len(curve.points):
            self.st_point.setText(f"{tr('sel_point')}: —")
            return
        pt = curve.points[pi]
        cname = tr("curve_path") if ci == 0 else tr("curve_speed")
        lock = " 🔒" if pt.locked else ""
        self.st_point.setText(f"{tr('sel_point')}: #{pi + 1} [{cname}] ({pt.x:.3f}; {pt.y:.3f}){lock}")

    def _update_status_file(self):
        if self.anim is None:
            self.st_file.setText("—")
            self.st_dirty.setStyleSheet("color: #3DDC63; font-size: 18px;")
            self.st_dirty.setToolTip(tr("all_saved"))
            return
        mark = " •" if self.dirty else ""
        fname = self.anim.file_path.name if self.anim.file_path else self.anim.name
        self.st_file.setText(f"{fname}{mark}")
        if self.dirty:
            self.st_dirty.setStyleSheet("color: #FF5544; font-size: 18px;")
            self.st_dirty.setToolTip(tr("unsaved_changes"))
        else:
            self.st_dirty.setStyleSheet("color: #3DDC63; font-size: 18px;")
            self.st_dirty.setToolTip(tr("all_saved"))

    def _set_lang(self, lang):
        set_lang(lang)
        self.act_lang_ru.setChecked(lang == "ru")
        self.act_lang_en.setChecked(lang == "en")
        self._retranslate()

    def _retranslate(self):
        self.setWindowTitle(tr("app_title"))
        self.menu_file.setTitle(tr("file"))
        self.menu_edit.setTitle(tr("edit"))
        self.menu_view.setTitle(tr("view"))
        self.menu_lang.setTitle(tr("lang"))
        self.act_new.setText(tr("file_new"))
        self.act_save.setText(tr("file_save"))
        self.act_save_as.setText(tr("file_save_as"))
        self.act_reload.setText(tr("file_reload"))
        self.act_dup_anim.setText(tr("file_duplicate"))
        self.act_undo.setText(tr("undo"))
        self.act_redo.setText(tr("redo"))
        self.act_toggle_files.setText(tr("files_panel"))
        self.act_toggle_range.setText(tr("range_panel"))
        self.act_lang_ru.setText(tr("lang_ru"))
        self.act_lang_en.setText(tr("lang_en"))
        self.act_folder.setText(tr("anim_folder"))
        self.lbl_dpi.setText(tr("dpi_scale"))
        self.btn_dpi_apply.setText(tr("apply"))
        self.btn_new.setText(tr("file_new"))
        self.btn_save.setText(tr("file_save"))
        self.btn_dup.setText(tr("file_duplicate"))
        self.btn_reload.setText(tr("file_reload"))
        self.tb_undo.setText(tr("undo"))
        self.tb_redo.setText(tr("redo"))
        self.btn_fit.setText(tr("zoom_fit"))
        self.btn_fit2.setText(tr("zoom_fit"))
        self.lbl_rp_title.setText(tr("range_axes"))
        self.lbl_grid_step.setText(tr("grid_step"))
        self.chk_snap.setText(tr("snap_grid"))
        self.lbl_xmin.setText(tr("x_min"))
        self.lbl_xmax.setText(tr("x_max"))
        self.lbl_ymin.setText(tr("y_min"))
        self.lbl_ymax.setText(tr("y_max"))
        self.btn_stop.setToolTip(tr("stop"))
        self.chk_loop.setText(tr("loop"))
        self.chk_show_path.setText(tr("preview_path"))
        self.chk_show_brush.setText(tr("preview_brush"))
        self.spn_duration.setToolTip(tr("duration"))
        self.spn_loop_delay.setToolTip(tr("loop_delay"))
        self.lbl_duration.setText(tr("duration_short"))
        self.lbl_loop_delay.setText(tr("loop_delay_short"))
        self.spn_duration.setSuffix(tr("unit_ms"))
        self.spn_loop_delay.setSuffix(tr("unit_ms"))
        self.btn_seed.setToolTip(tr("reroll_seed"))
        self.file_panel.retranslate()
        self.props.retranslate()
        self.file_panel.refresh()
        self._update_status_curve(self.canvas.editing_curve)
        if self.canvas.selected_curve is not None:
            self._update_status_point(self.canvas.selected_curve, self.canvas.selected_point)
        else:
            self._update_status_point(None, None)
        self._update_status_file()
        self._update_playpause_button()
        self.canvas.update()