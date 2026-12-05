# -*- coding: utf-8 -*-
"""Канвас кривых + выделение сегментов кисти."""
import math
from typing import Optional, Tuple

from PyQt6.QtWidgets import QWidget, QMenu
from PyQt6.QtGui import QPainter, QPen, QBrush, QColor, QPainterPath, QFont, QCursor
from PyQt6.QtCore import Qt, QPointF, QRectF, pyqtSignal

from .utils import tr, clamp, clamp01, parse_hex_color
from .models import Curve, CurvePoint, AnimationFile, evaluate_curve, evaluate_segment
from .runtime import AnimRuntime

PATH_COLOR = QColor("#4488FF")
SPEED_COLOR = QColor("#FF4444")
OVERLAY_COLOR = QColor("#7CFF9B")
GRID_COLOR = QColor("#333437")
GRID_MAJOR_COLOR = QColor("#4A4B4F")
AXIS_COLOR = QColor("#80868B")
BG_COLOR = QColor("#1E1F22")
HANDLE_COLOR = QColor("#FFAA00")
LOCK_COLOR = QColor("#B0B4BA")
SEG_SEL_COLOR = QColor("#FFFFFF")
MARGIN_BG = QColor("#191A1C")

# поля вокруг области графика (подписи делений и названия осей — снаружи)
MARGIN_L, MARGIN_R, MARGIN_T, MARGIN_B = 46, 14, 26, 38

POINT_RADIUS = 6
HANDLE_RADIUS = 5
HIT_RADIUS = 12
CURVE_HIT_RADIUS = 14


class CurveCanvas(QWidget):
    curve_changed = pyqtSignal()
    request_undo_push = pyqtSignal()
    point_selection_changed = pyqtSignal(int, int)
    point_selection_cleared = pyqtSignal()
    segment_selection_changed = pyqtSignal(int)
    segment_selection_cleared = pyqtSignal()
    editing_curve_changed = pyqtSignal(int)
    hover_coords = pyqtSignal(float, float)
    view_changed = pyqtSignal(float, float, float, float)

    def __init__(self, runtime: AnimRuntime, parent=None):
        super().__init__(parent)
        self.runtime = runtime
        self.anim: Optional[AnimationFile] = None
        self.editing_curve: int = 0
        self.selected_curve: Optional[int] = None
        self.selected_point: Optional[int] = None
        self.selected_segment: Optional[int] = None
        self.x_min, self.x_max = -0.3, 1.3
        self.y_min, self.y_max = -1.3, 1.3
        self.smoothing = 64
        self.grid_step = 0.1
        self.snap_to_grid = False
        self.ref_distance = 800.0
        self.playhead_t: Optional[float] = None
        self._drag_point = None
        self._drag_handle = None
        self._panning = False
        self._pan_start = QPointF()
        self._pan_origin = (0, 0, 0, 0)
        self._last_click_data = None
        self._last_click_selected = None
        self.setMinimumSize(320, 220)
        self.setMouseTracking(True)
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
        self.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.customContextMenuRequested.connect(self._show_context_menu)

    def active_curve(self) -> Optional[Curve]:
        if self.anim is None:
            return None
        return self.anim.path_curve if self.editing_curve == 0 else self.anim.speed_curve

    def _axis_labels(self) -> Tuple[str, str]:
        if self.editing_curve == 0:
            return (tr("axis_path_x"), tr("axis_path_y"))
        return (tr("axis_speed_x"), tr("axis_speed_y"))

    def set_animation(self, anim: AnimationFile):
        self.anim = anim
        self.smoothing = anim.smoothing
        self.selected_curve = None
        self.selected_point = None
        self.selected_segment = None
        self._auto_view()
        self.update()

    def _auto_view(self):
        curve = self.active_curve()
        if curve is None or len(curve.points) < 2:
            if self.editing_curve == 0:
                self.set_view_range(-0.3, 1.3, -1.3, 1.3, notify=False)
            else:
                self.set_view_range(-0.1, 1.1, -0.3, 1.3, notify=False)
            return
        xs = [p.x for p in curve.points]
        ys = [p.y for p in curve.points]
        for p in curve.points:
            if p.handle_in:
                xs.append(p.x + p.handle_in[0])
                ys.append(p.y + p.handle_in[1])
            if p.handle_out:
                xs.append(p.x + p.handle_out[0])
                ys.append(p.y + p.handle_out[1])
        x_min = min(xs)
        x_max = max(xs)
        y_min = min(ys)
        y_max = max(ys)
        x_pad = max((x_max - x_min) * 0.15, 0.1)
        y_pad = max((y_max - y_min) * 0.15, 0.1)
        self.set_view_range(x_min - x_pad, x_max + x_pad,
                            y_min - y_pad, y_max + y_pad, notify=False)

    def set_view_range(self, x_min, x_max, y_min, y_max, notify=True):
        self.x_min, self.x_max, self.y_min, self.y_max = x_min, x_max, y_min, y_max
        if notify:
            self.view_changed.emit(x_min, x_max, y_min, y_max)
        self.update()

    def zoom_fit(self):
        self._auto_view()
        self.view_changed.emit(self.x_min, self.x_max, self.y_min, self.y_max)

    def set_playhead(self, t: Optional[float]):
        self.playhead_t = t
        self.update()

    def set_editing_curve(self, ci, keep_view=True):
        if ci == self.editing_curve:
            return
        self.editing_curve = ci
        self.selected_curve = None
        self.selected_point = None
        self._clear_segment_selection()
        self.point_selection_cleared.emit()
        self.editing_curve_changed.emit(ci)
        self.update()

    def _clear_segment_selection(self):
        if self.selected_segment is not None:
            self.selected_segment = None
            self.segment_selection_cleared.emit()

    def _plot_rect(self) -> QRectF:
        """Область самого графика (без полей под подписи)."""
        w, h = float(self.width()), float(self.height())
        return QRectF(MARGIN_L, MARGIN_T,
                      max(10.0, w - MARGIN_L - MARGIN_R),
                      max(10.0, h - MARGIN_T - MARGIN_B))

    def _to_px(self, x, y) -> QPointF:
        r = self._plot_rect()
        dx = (self.x_max - self.x_min) or 1e-9
        dy = (self.y_max - self.y_min) or 1e-9
        return QPointF(r.left() + (x - self.x_min) / dx * r.width(),
                       r.top() + (1 - (y - self.y_min) / dy) * r.height())

    def _to_data(self, px, py):
        r = self._plot_rect()
        return (self.x_min + (px - r.left()) / r.width() * (self.x_max - self.x_min),
                self.y_min + (1 - (py - r.top()) / r.height()) * (self.y_max - self.y_min))

    def _snap(self, value):
        if self.snap_to_grid and self.grid_step > 0:
            return round(value / self.grid_step) * self.grid_step
        return value

    def _apply_constraints(self, curve: Curve, ci: int, pi: int):
        if pi >= len(curve.points):
            return
        pt = curve.points[pi]
        if pt.locked:
            return
        if ci == 1:
            sorted_pts = sorted(curve.points, key=lambda q: q.x)
            try:
                idx = sorted_pts.index(pt)
            except ValueError:
                return
            lo = sorted_pts[idx - 1].x + 0.005 if idx > 0 else 0.0
            hi = sorted_pts[idx + 1].x - 0.005 if idx < len(sorted_pts) - 1 else 1.0
            if lo < hi:
                pt.x = clamp(pt.x, lo, hi)
            else:
                pt.x = clamp(pt.x, 0.0, 1.0)

    def _mutated(self, curve: Curve):
        curve.bump()

    # ---------- отрисовка ----------
    def paintEvent(self, event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.fillRect(self.rect(), MARGIN_BG)
        r = self._plot_rect()
        painter.fillRect(r, BG_COLOR)
        curves = []
        if self.anim is not None:
            curves = [(self.anim.path_curve, PATH_COLOR, 0), (self.anim.speed_curve, SPEED_COLOR, 1)]
        painter.save()
        painter.setClipRect(r)
        self._draw_grid(painter)
        self._draw_safe_zone(painter)
        if self.anim is not None:
            for curve, color, idx in curves:
                if not curve.visible:
                    continue
                alpha = 255 if idx == self.editing_curve else 60
                self._draw_curve(painter, curve, color, alpha)
            self._draw_brush_overlay(painter)
            self._draw_modifier_overlay(painter)
            self._draw_playhead(painter)
        painter.restore()
        painter.setPen(QPen(QColor("#4A4B4F"), 1))
        painter.setBrush(Qt.BrushStyle.NoBrush)
        painter.drawRect(r)
        self._draw_ticks(painter)
        if self.anim is not None:
            painter.save()
            painter.setClipRect(r.adjusted(-10, -10, 10, 10))
            for curve, color, idx in curves:
                if not curve.visible:
                    continue
                alpha = 255 if idx == self.editing_curve else 80
                self._draw_points(painter, curve, color, alpha, idx)
            painter.restore()
        painter.end()

    @staticmethod
    def _fmt_tick(v: float, step: float) -> str:
        if abs(v) < step * 1e-6:
            return "0"
        dec = 0
        while dec < 4 and abs(step * 10 ** dec - round(step * 10 ** dec)) > 1e-6:
            dec += 1
        return f"{v:.{dec}f}"

    def _draw_ticks(self, painter):
        """Подписи делений и названия осей — на полях, поверх графика не лезут."""
        r = self._plot_rect()
        xs, ys = self._grid_steps()
        painter.setFont(QFont("Consolas", 8))
        fm = painter.fontMetrics()
        painter.setPen(QPen(AXIS_COLOR, 1))
        last_right = -1e9
        k = math.ceil(self.x_min / xs - 1e-9)
        while k * xs <= self.x_max + 1e-9:
            x = k * xs
            px = self._to_px(x, 0).x()
            k += 1
            if px < r.left() - 1 or px > r.right() + 1:
                continue
            txt = self._fmt_tick(x, xs)
            tw = fm.horizontalAdvance(txt)
            left = px - tw / 2.0
            if left > last_right + 8:
                painter.drawText(QPointF(left, r.bottom() + fm.ascent() + 4), txt)
                last_right = left + tw
        last_y = -1e9
        k = math.ceil(self.y_min / ys - 1e-9)
        while k * ys <= self.y_max + 1e-9:
            y = k * ys
            py = self._to_px(0, y).y()
            k += 1
            if py < r.top() - 1 or py > r.bottom() + 1:
                continue
            if abs(py - last_y) < fm.height() + 2:
                continue
            txt = self._fmt_tick(y, ys)
            tw = fm.horizontalAdvance(txt)
            painter.drawText(QPointF(r.left() - 6 - tw, py + fm.ascent() / 2.0 - 1), txt)
            last_y = py
        xl, yl = self._axis_labels()
        painter.setPen(QPen(QColor("#9AA0A6"), 1))
        painter.setFont(QFont("Segoe UI", 9))
        fm2 = painter.fontMetrics()
        painter.drawText(QPointF(r.center().x() - fm2.horizontalAdvance(xl) / 2.0, self.height() - 6), xl)
        painter.drawText(QPointF(r.left(), MARGIN_T - 9), yl)

    def _draw_safe_zone(self, painter):
        if self.editing_curve == 0:
            p1 = self._to_px(0, -1)
            p2 = self._to_px(1, 1)
        else:
            p1 = self._to_px(0, 0)
            p2 = self._to_px(1, 1)
        rect = QRectF(p1, p2).normalized()
        c = QColor("#FFFFFF")
        c.setAlpha(6)
        painter.fillRect(rect, c)
        painter.setPen(QPen(QColor("#5F6368"), 1, Qt.PenStyle.DashLine))
        painter.drawRect(rect)
        if self.editing_curve == 0:
            a = self._to_px(0, 0)
            b = self._to_px(1, 0)
            painter.setPen(QPen(QColor("#80868B"), 1, Qt.PenStyle.DotLine))
            painter.drawLine(a, b)

    def _grid_steps(self):
        """Шаги сетки по X и Y. Заданный пользователем шаг сохраняется, но если
        линии получаются чаще ~9 px — шаг автоматически укрупняется."""
        r = self._plot_rect()
        xr = max(1e-9, self.x_max - self.x_min)
        yr = max(1e-9, self.y_max - self.y_min)

        def pick(rng, pix):
            step = self.grid_step if self.grid_step > 0 else self._nice_step(rng / 10)
            step = max(step, 1e-6)
            while rng / step * 9.0 > pix:
                step = self._nice_step(step * 1.5)
            return step
        return pick(xr, r.width()), pick(yr, r.height())

    def _draw_grid(self, painter):
        r = self._plot_rect()
        xs, ys = self._grid_steps()
        k = math.ceil(self.x_min / xs - 1e-9)
        while k * xs <= self.x_max + 1e-9:
            px = self._to_px(k * xs, 0).x()
            painter.setPen(QPen(GRID_MAJOR_COLOR if k % 5 == 0 else GRID_COLOR, 1))
            painter.drawLine(QPointF(px, r.top()), QPointF(px, r.bottom()))
            k += 1
        k = math.ceil(self.y_min / ys - 1e-9)
        while k * ys <= self.y_max + 1e-9:
            py = self._to_px(0, k * ys).y()
            painter.setPen(QPen(GRID_MAJOR_COLOR if k % 5 == 0 else GRID_COLOR, 1))
            painter.drawLine(QPointF(r.left(), py), QPointF(r.right(), py))
            k += 1

    def _nice_step(self, raw):
        if raw <= 0:
            return 0.1
        mag = 10 ** math.floor(math.log10(raw))
        r = raw / mag
        if r <= 1:
            return mag
        elif r <= 2:
            return 2 * mag
        elif r <= 5:
            return 5 * mag
        return 10 * mag

    def _draw_curve(self, painter, curve, color, alpha):
        pts = evaluate_curve(curve, self.smoothing)
        if len(pts) < 2:
            return
        path = QPainterPath()
        path.moveTo(self._to_px(*pts[0]))
        for px, py in pts[1:]:
            path.lineTo(self._to_px(px, py))
        c = QColor(color)
        c.setAlpha(alpha)
        pen = QPen(c, 2.5)
        pen.setCapStyle(Qt.PenCapStyle.RoundCap)
        pen.setJoinStyle(Qt.PenJoinStyle.RoundJoin)
        painter.setPen(pen)
        painter.drawPath(path)

    def _draw_brush_overlay(self, painter):
        """Подсветка сегментов кисти и выделенного сегмента (только кривая пути)."""
        if self.anim is None or self.editing_curve != 0:
            return
        curve = self.anim.path_curve
        if not curve.visible or not self.anim.brush_mode:
            return
        curve.ensure_segments()
        segs = curve.brush_segments
        unified = self.anim.brush_unified
        nseg = max(0, len(curve.points) - 1)
        for i in range(nseg):
            if unified:
                s = self.anim.brush_global
            else:
                s = segs[i] if i < len(segs) else None
            if s is None or not s.enabled:
                continue
            sp = evaluate_segment(curve, i, max(12, self.smoothing // 2))
            if len(sp) < 2:
                continue
            r, g, b = parse_hex_color(s.colors[0] if s.colors else "#ff6600")
            col = QColor(r, g, b, 200)
            path = QPainterPath()
            path.moveTo(self._to_px(*sp[0]))
            for x, y in sp[1:]:
                path.lineTo(self._to_px(x, y))
            painter.setPen(QPen(col, 5, Qt.PenStyle.SolidLine,
                                Qt.PenCapStyle.RoundCap, Qt.PenJoinStyle.RoundJoin))
            painter.drawPath(path)
        # выделенный сегмент — белая обводка
        if self.selected_segment is not None and 0 <= self.selected_segment < nseg:
            sp = evaluate_segment(curve, self.selected_segment, max(12, self.smoothing // 2))
            if len(sp) >= 2:
                path = QPainterPath()
                path.moveTo(self._to_px(*sp[0]))
                for x, y in sp[1:]:
                    path.lineTo(self._to_px(x, y))
                painter.setPen(QPen(SEG_SEL_COLOR, 7, Qt.PenStyle.SolidLine,
                                    Qt.PenCapStyle.RoundCap, Qt.PenJoinStyle.RoundJoin))
                painter.drawPath(path)

    def _draw_modifier_overlay(self, painter):
        if self.anim is None or self.runtime.anim is not self.anim:
            return
        curve = self.active_curve()
        if curve is None or not curve.visible:
            return
        pts = self.runtime.overlay_points(self.editing_curve, max(64, self.smoothing))
        if len(pts) < 2:
            return
        path = QPainterPath()
        path.moveTo(self._to_px(*pts[0]))
        for x, y in pts[1:]:
            path.lineTo(self._to_px(x, y))
        c = QColor(OVERLAY_COLOR)
        c.setAlpha(180)
        painter.setPen(QPen(c, 1.6))
        painter.drawPath(path)

    def _draw_playhead(self, painter):
        if self.playhead_t is None or self.anim is None:
            return
        if self.runtime.anim is not self.anim:
            return
        t = clamp01(self.playhead_t)
        xpx = self._to_px(t, 0).x()
        painter.setPen(QPen(QColor(255, 255, 255, 90), 1, Qt.PenStyle.DashLine))
        pr = self._plot_rect()
        painter.drawLine(QPointF(xpx, pr.top()), QPointF(xpx, pr.bottom()))
        # финальный прогресс (база + моды + Поступь)
        u = self.runtime.progress_at(t)
        if self.anim.speed_curve.visible:
            pos = self._to_px(t, u)
            painter.setPen(Qt.PenStyle.NoPen)
            painter.setBrush(QBrush(SPEED_COLOR))
            painter.drawEllipse(pos, 5, 5)
        if self.anim.path_curve.visible:
            along_frac, perp_frac = self.runtime.path_parametric.point_at(u)
            perp_mod, along_mod, extra_px = self.runtime._path_mod_offsets(
                clamp01(u), self.runtime._mods_for("path"))
            ref = max(self.ref_distance, 1e-6)
            pos = self._to_px(along_frac + along_mod + extra_px / ref,
                              perp_frac + perp_mod)
            painter.setPen(QPen(QColor("#FFFFFF"), 1))
            painter.setBrush(QBrush(PATH_COLOR))
            painter.drawEllipse(pos, 5, 5)

    def _draw_points(self, painter, curve, color, alpha, curve_idx):
        num_pts = len(curve.points)
        for i, pt in enumerate(curve.points):
            pos = self._to_px(pt.x, pt.y)
            c = QColor(color)
            c.setAlpha(alpha)
            is_selected = (self.selected_curve == curve_idx and self.selected_point == i)
            show_handles = is_selected and pt.mode in ("smooth", "broken")
            if show_handles:
                hc = QColor(HANDLE_COLOR)
                hc.setAlpha(alpha)
                is_first = (i == 0)
                is_last = (i == num_pts - 1)
                for hkey, hval in [("in", pt.handle_in), ("out", pt.handle_out)]:
                    if hval is None:
                        continue
                    if pt.locked:
                        if is_first and hkey == "in":
                            continue
                        if is_last and hkey == "out":
                            continue
                    h_pos = self._to_px(pt.x + hval[0], pt.y + hval[1])
                    painter.setPen(QPen(hc, 1, Qt.PenStyle.DashLine))
                    painter.drawLine(pos, h_pos)
                    painter.setBrush(QBrush(hc))
                    painter.setPen(Qt.PenStyle.NoPen)
                    painter.drawEllipse(h_pos, HANDLE_RADIUS, HANDLE_RADIUS)
            if is_selected:
                painter.setPen(QPen(QColor("#FFFFFF"), 3))
                painter.setBrush(QBrush(BG_COLOR))
                painter.drawEllipse(pos, POINT_RADIUS + 3, POINT_RADIUS + 3)
            body_color = LOCK_COLOR if pt.locked else c
            painter.setPen(QPen(body_color, 2))
            painter.setBrush(QBrush(BG_COLOR))
            painter.drawEllipse(pos, POINT_RADIUS, POINT_RADIUS)
            painter.setBrush(QBrush(body_color))
            painter.drawEllipse(pos, POINT_RADIUS - 2, POINT_RADIUS - 2)
            if pt.locked:
                painter.setPen(QPen(QColor("#DADCE0"), 1))
                painter.setFont(QFont("Segoe UI", 7))
                painter.drawText(QPointF(pos.x() + 9, pos.y() - 6), "🔒")

    # ---------- hit-test ----------
    def _hit_test(self, pos):
        if self.anim is None:
            return None
        best = None
        best_dist = HIT_RADIUS
        for curve, ci in [(self.anim.path_curve, 0), (self.anim.speed_curve, 1)]:
            if not curve.visible:
                continue
            pref = 0.75 if ci == self.editing_curve else 0.0
            num_pts = len(curve.points)
            for pi, pt in enumerate(curve.points):
                is_selected = (self.selected_curve == ci and self.selected_point == pi)
                if pt.mode in ("smooth", "broken") and is_selected:
                    is_first = (pi == 0)
                    is_last = (pi == num_pts - 1)
                    for hkey, hval in [("in", pt.handle_in), ("out", pt.handle_out)]:
                        if hval is None:
                            continue
                        if pt.locked:
                            if is_first and hkey == "in":
                                continue
                            if is_last and hkey == "out":
                                continue
                        h_pos = self._to_px(pt.x + hval[0], pt.y + hval[1])
                        d = math.hypot(pos.x() - h_pos.x(), pos.y() - h_pos.y())
                        if d < best_dist:
                            best_dist = d
                            best = ("handle", ci, pi, hkey)
                p_pos = self._to_px(pt.x, pt.y)
                d = math.hypot(pos.x() - p_pos.x(), pos.y() - p_pos.y()) - pref
                if d < best_dist:
                    best_dist = d
                    best = ("point", ci, pi, "")
        return best

    def _points_at(self, data_pos, radius_data=0.04):
        result = []
        if self.anim is None:
            return result
        for curve, ci in [(self.anim.path_curve, 0), (self.anim.speed_curve, 1)]:
            if not curve.visible:
                continue
            for pi, pt in enumerate(curve.points):
                if abs(pt.x - data_pos[0]) < radius_data and abs(pt.y - data_pos[1]) < radius_data:
                    result.append((ci, pi))
        return result

    def _hit_test_curve_line(self, pos):
        if self.anim is None:
            return None
        best_dist = CURVE_HIT_RADIUS
        best_ci = None
        for curve, ci in [(self.anim.path_curve, 0), (self.anim.speed_curve, 1)]:
            if not curve.visible:
                continue
            pts = evaluate_curve(curve, self.smoothing)
            for i in range(len(pts) - 1):
                d = self._dist_to_segment(pos, pts[i], pts[i + 1])
                if d < best_dist:
                    best_dist = d
                    best_ci = ci
        return best_ci

    def _hit_segment_path(self, pos) -> Optional[int]:
        """Возвращает индекс контрольного сегмента кривой пути под курсором."""
        if self.anim is None or not self.anim.path_curve.visible:
            return None
        curve = self.anim.path_curve
        best_i = None
        best_d = CURVE_HIT_RADIUS
        for i in range(max(0, len(curve.points) - 1)):
            sp = evaluate_segment(curve, i, max(12, self.smoothing // 2))
            for k in range(len(sp) - 1):
                d = self._dist_to_segment(pos, sp[k], sp[k + 1])
                if d < best_d:
                    best_d = d
                    best_i = i
        return best_i

    def _dist_to_segment(self, pos, p1d, p2d):
        a = self._to_px(*p1d)
        b = self._to_px(*p2d)
        px, py = pos.x(), pos.y()
        ax, ay = a.x(), a.y()
        dx, dy = b.x() - ax, b.y() - ay
        if dx == 0 and dy == 0:
            return math.hypot(px - ax, py - ay)
        t = max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
        return math.hypot(px - (ax + t * dx), py - (ay + t * dy))

    def _nearest_segment_index(self, curve: Curve, x, y) -> int:
        pts = curve.points
        if len(pts) < 2:
            return len(pts)
        best_i = 0
        best_d = 1e18
        for i in range(len(pts) - 1):
            d = self._point_segment_dist(x, y, pts[i].x, pts[i].y, pts[i + 1].x, pts[i + 1].y)
            if d < best_d:
                best_d = d
                best_i = i
        return best_i + 1

    def _point_segment_dist(self, x, y, x1, y1, x2, y2):
        dx = x2 - x1
        dy = y2 - y1
        if dx == 0 and dy == 0:
            return math.hypot(x - x1, y - y1)
        t = clamp01(((x - x1) * dx + (y - y1) * dy) / (dx * dx + dy * dy))
        return math.hypot(x - (x1 + t * dx), y - (y1 + t * dy))

    def _insert_point(self, curve: Curve, ci: int, dx: float, dy: float):
        new_pt = CurvePoint(dx, dy, "corner", locked=False)
        if ci == 0:
            idx = self._nearest_segment_index(curve, dx, dy)
            curve.points.insert(idx, new_pt)
            curve.seg_insert(idx)
        else:
            inserted = False
            for i, p in enumerate(curve.points):
                if new_pt.x < p.x:
                    if i == 0:
                        i = 1
                    curve.points.insert(i, new_pt)
                    inserted = True
                    break
            if not inserted:
                curve.points.append(new_pt)
        self._apply_constraints(curve, ci, curve.points.index(new_pt))
        self._mutated(curve)

    def _delete_selected_point(self):
        if self.anim is None or self.selected_curve is None or self.selected_point is None:
            return
        curve = self.anim.path_curve if self.selected_curve == 0 else self.anim.speed_curve
        pi = self.selected_point
        if pi >= len(curve.points):
            return
        pt = curve.points[pi]
        if pt.locked:
            return
        self.request_undo_push.emit()
        curve.points.pop(pi)
        if self.selected_curve == 0:
            curve.seg_delete(pi)
        self._mutated(curve)
        self.selected_curve = None
        self.selected_point = None
        self.point_selection_cleared.emit()
        self.curve_changed.emit()
        self.update()

    def keyPressEvent(self, event):
        if event.key() == Qt.Key.Key_Delete:
            self._delete_selected_point()
            return
        super().keyPressEvent(event)

    # ---------- мышь ----------
    def mousePressEvent(self, event):
        pos = event.position()
        if event.button() == Qt.MouseButton.MiddleButton:
            self._panning = True
            self._pan_start = pos
            self._pan_origin = (self.x_min, self.x_max, self.y_min, self.y_max)
            self.setCursor(Qt.CursorShape.ClosedHandCursor)
            return
        if event.button() == Qt.MouseButton.LeftButton:
            hit = self._hit_test(pos)
            if hit:
                kind, ci, pi, handle = hit
                data_pos = self._to_data(pos.x(), pos.y())
                if kind == "point":
                    same_spot = (self._last_click_data is not None and
                                 abs(data_pos[0] - self._last_click_data[0]) < 0.02 and
                                 abs(data_pos[1] - self._last_click_data[1]) < 0.02)
                    if same_spot and self._last_click_selected == (ci, pi):
                        others = [x for x in self._points_at(data_pos) if x[0] != ci]
                        if others:
                            ci, pi = others[0]
                curve = self.anim.path_curve if ci == 0 else self.anim.speed_curve
                is_locked = pi < len(curve.points) and curve.points[pi].locked
                if ci != self.editing_curve:
                    self.set_editing_curve(ci)
                self.selected_curve = ci
                self.selected_point = pi
                self._clear_segment_selection()
                self._last_click_data = data_pos
                self._last_click_selected = (ci, pi)
                if not is_locked:
                    if kind == "point":
                        self.request_undo_push.emit()
                        self._drag_point = (ci, pi)
                    else:
                        self.request_undo_push.emit()
                        self._drag_handle = (ci, pi, handle)
                else:
                    if kind == "handle":
                        self.request_undo_push.emit()
                        self._drag_handle = (ci, pi, handle)
                self.point_selection_changed.emit(ci, pi)
                self.curve_changed.emit()
                self.update()
                return
            ci = self._hit_test_curve_line(pos)
            if ci is not None:
                if ci != self.editing_curve:
                    self.set_editing_curve(ci)
                self.selected_curve = None
                self.selected_point = None
                self.point_selection_cleared.emit()
                if ci == 0:
                    si = self._hit_segment_path(pos)
                    if si is not None:
                        self.selected_segment = si
                        self.segment_selection_changed.emit(si)
                        self.update()
                        return
                self._clear_segment_selection()
                self._last_click_data = None
                self._last_click_selected = None
                self.update()
                return
            self.selected_curve = None
            self.selected_point = None
            self._clear_segment_selection()
            self._last_click_data = None
            self._last_click_selected = None
            self.point_selection_cleared.emit()
            self.update()
        super().mousePressEvent(event)

    def mouseMoveEvent(self, event):
        pos = event.position()
        dx_d, dy_d = self._to_data(pos.x(), pos.y())
        self.hover_coords.emit(dx_d, dy_d)
        if self._panning:
            dx = pos.x() - self._pan_start.x()
            dy = pos.y() - self._pan_start.y()
            xr = self._pan_origin[1] - self._pan_origin[0]
            yr = self._pan_origin[3] - self._pan_origin[2]
            pr = self._plot_rect()
            self.set_view_range(self._pan_origin[0] - dx / pr.width() * xr,
                                self._pan_origin[1] - dx / pr.width() * xr,
                                self._pan_origin[2] + dy / pr.height() * yr,
                                self._pan_origin[3] + dy / pr.height() * yr)
            return
        if self._drag_point and self.anim:
            ci, pi = self._drag_point
            curve = self.anim.path_curve if ci == 0 else self.anim.speed_curve
            if pi < len(curve.points) and not curve.points[pi].locked:
                pt = curve.points[pi]
                pt.x = self._snap(dx_d)
                pt.y = self._snap(dy_d)
                self._apply_constraints(curve, ci, pi)
                self._mutated(curve)
                self.curve_changed.emit()
                self.update()
                return
        if self._drag_handle and self.anim:
            ci, pi, handle = self._drag_handle
            curve = self.anim.path_curve if ci == 0 else self.anim.speed_curve
            if pi < len(curve.points):
                pt = curve.points[pi]
                rel_x = dx_d - pt.x
                rel_y = dy_d - pt.y
                if handle == "in":
                    pt.handle_in = (rel_x, rel_y)
                    if pt.mode == "smooth":
                        out_len = math.hypot(*(pt.handle_out or (0, 0)))
                        in_len = math.hypot(rel_x, rel_y)
                        if in_len > 1e-6 and out_len > 1e-6:
                            pt.handle_out = (-rel_x / in_len * out_len, -rel_y / in_len * out_len)
                        elif out_len < 1e-6:
                            pt.handle_out = (-rel_x, -rel_y)
                else:
                    pt.handle_out = (rel_x, rel_y)
                    if pt.mode == "smooth":
                        in_len = math.hypot(*(pt.handle_in or (0, 0)))
                        out_len = math.hypot(rel_x, rel_y)
                        if in_len > 1e-6 and out_len > 1e-6:
                            pt.handle_in = (-rel_x / out_len * in_len, -rel_y / out_len * in_len)
                        elif in_len < 1e-6:
                            pt.handle_in = (-rel_x, -rel_y)
                self._mutated(curve)
                self.curve_changed.emit()
                self.update()
                return
        hit = self._hit_test(pos)
        self.setCursor(Qt.CursorShape.PointingHandCursor if hit else Qt.CursorShape.CrossCursor)

    def mouseReleaseEvent(self, event):
        if event.button() == Qt.MouseButton.MiddleButton:
            self._panning = False
            self.setCursor(Qt.CursorShape.CrossCursor)
        self._drag_point = None
        self._drag_handle = None
        super().mouseReleaseEvent(event)

    def mouseDoubleClickEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton and self.anim:
            pos = event.position()
            if self._hit_test(pos) is None and self._plot_rect().contains(pos):
                self.request_undo_push.emit()
                dx, dy = self._to_data(pos.x(), pos.y())
                curve = self.active_curve()
                self._insert_point(curve, self.editing_curve, self._snap(dx), self._snap(dy))
                self.curve_changed.emit()
                self.update()
        super().mouseDoubleClickEvent(event)

    def wheelEvent(self, event):
        delta = event.angleDelta().y()
        factor = 0.9 if delta > 0 else 1.1
        pos = event.position()
        cx, cy = self._to_data(pos.x(), pos.y())
        xr = (self.x_max - self.x_min) * factor
        yr = (self.y_max - self.y_min) * factor
        x_ratio = (cx - self.x_min) / (self.x_max - self.x_min) if self.x_max != self.x_min else 0.5
        y_ratio = (cy - self.y_min) / (self.y_max - self.y_min) if self.y_max != self.y_min else 0.5
        self.set_view_range(cx - x_ratio * xr, cx + (1 - x_ratio) * xr,
                            cy - y_ratio * yr, cy + (1 - y_ratio) * yr)
        event.accept()

    def _show_context_menu(self, pos):
        if self.anim is None:
            return
        hit = self._hit_test(pos)
        menu = QMenu(self)
        if hit and hit[0] == "point":
            ci, pi = hit[1], hit[2]
            curve = self.anim.path_curve if ci == 0 else self.anim.speed_curve
            pt = curve.points[pi]
            act_corner = menu.addAction(tr("point_corner"))
            act_smooth = menu.addAction(tr("point_smooth"))
            act_broken = menu.addAction(tr("point_broken"))
            menu.addSeparator()
            if pt.locked:
                act_info = menu.addAction(tr("point_locked"))
                act_info.setEnabled(False)
                act_del = None
            else:
                act_del = menu.addAction(tr("point_delete"))
            chosen = menu.exec(QCursor.pos())
            if chosen in (act_corner, act_smooth, act_broken) or (act_del is not None and chosen == act_del):
                self.request_undo_push.emit()
            if chosen == act_corner:
                pt.mode = "corner"
                pt.handle_in = None
                pt.handle_out = None
            elif chosen == act_smooth:
                pt.mode = "smooth"
                if pt.handle_in is None and pt.handle_out is None:
                    pt.handle_in = (-0.15, 0)
                    pt.handle_out = (0.15, 0)
                elif pt.handle_in is None and pt.handle_out:
                    pt.handle_in = (-pt.handle_out[0], -pt.handle_out[1])
                elif pt.handle_out is None and pt.handle_in:
                    pt.handle_out = (-pt.handle_in[0], -pt.handle_in[1])
            elif chosen == act_broken:
                pt.mode = "broken"
                if pt.handle_in is None:
                    pt.handle_in = (-0.15, 0)
                if pt.handle_out is None:
                    pt.handle_out = (0.15, 0)
            elif act_del is not None and chosen == act_del:
                curve.points.pop(pi)
                if ci == 0:
                    curve.seg_delete(pi)
            self._mutated(curve)
            self.curve_changed.emit()
            self.update()
        else:
            act_add = menu.addAction(tr("point_add"))
            menu.addSeparator()
            preset_menu = menu.addMenu(tr("curve_preset"))
            act_presets = {}
            for pk in ["none", "arc", "sine", "zigzag", "spiral", "figure8"]:
                act_presets[pk] = preset_menu.addAction(tr(f"preset_{pk}"))
            chosen = menu.exec(QCursor.pos())
            if chosen == act_add:
                self.request_undo_push.emit()
                dx, dy = self._to_data(pos.x(), pos.y())
                curve = self.active_curve()
                self._insert_point(curve, self.editing_curve, self._snap(dx), self._snap(dy))
                self.curve_changed.emit()
                self.update()
            else:
                for pk, act in act_presets.items():
                    if chosen == act and pk != "none":
                        self.request_undo_push.emit()
                        curve = self.active_curve()
                        from .models import apply_curve_preset
                        apply_curve_preset(curve, pk)
                        self.curve_changed.emit()
                        self.update()
                        break