# -*- coding: utf-8 -*-
"""Мини-монитор: предпросмотр траектории + честная симуляция кисти."""
import math
import time
from collections import deque
from typing import Optional, List, Tuple

from PyQt6.QtWidgets import QWidget
from PyQt6.QtGui import QPainter, QPen, QBrush, QColor, QPainterPath, QFont, QGuiApplication
from PyQt6.QtCore import Qt, QPointF, QRectF, pyqtSignal, QTimer

from .utils import clamp, parse_hex_color
from .runtime import AnimRuntime
from .models import compute_brush_data


class PreviewWidget(QWidget):
    ab_changed = pyqtSignal()

    def __init__(self, runtime: AnimRuntime, parent=None):
        super().__init__(parent)
        self.runtime = runtime
        screen = QGuiApplication.primaryScreen()
        geo = screen.geometry() if screen else None
        self.virt_w = float(geo.width()) if geo else 2560.0
        self.virt_h = float(geo.height()) if geo else 1440.0
        self.ax = self.virt_w * 0.25
        self.ay = self.virt_h * 0.75
        self.bx = self.virt_w * 0.75
        self.by = self.virt_h * 0.25
        # размеры экрана для рантайма (Инерция: % от диагонали)
        self.runtime.screen_w = self.virt_w
        self.runtime.screen_h = self.virt_h
        self.runtime.ref_distance = max(50.0, self.distance())
        self.duration_ms = 1000
        self.playhead_t: Optional[float] = None
        self.trail = deque(maxlen=45)
        self.path_points: List[Tuple[float, float]] = []
        self.cursor_override = None
        self._drag: Optional[str] = None
        self.show_path = True
        self.show_brush = True
        self._brush_data = {"stops": [], "ranges": []}
        self._brush_els: List[dict] = []
        self._brush_last_t: Optional[float] = None
        self._brush_last_group: Optional[int] = None
        self._brush_prev_pos: Optional[Tuple[float, float]] = None
        self._brush_playing = False
        # таймер фейда: двигает перерисовку после конца анимации
        self._fade_timer = QTimer(self)
        self._fade_timer.setInterval(33)
        self._fade_timer.timeout.connect(self._on_fade_tick)
        self.setMinimumHeight(140)
        self.setMouseTracking(True)
        self.rebuild_path()

    def _fit_rect(self):
        w = self.width()
        h = self.height()
        if w <= 4 or h <= 4:
            return None
        s = min((w - 8) / self.virt_w, (h - 8) / self.virt_h)
        if s <= 0:
            return None
        rw = self.virt_w * s
        rh = self.virt_h * s
        return ((w - rw) / 2, (h - rh) / 2, rw, rh, s)

    def _to_widget(self, vx, vy):
        fr = self._fit_rect()
        if fr is None:
            return QPointF(0, 0)
        rx, ry, rw, rh, s = fr
        return QPointF(rx + vx * s, ry + vy * s)

    def _to_virtual(self, wx, wy):
        fr = self._fit_rect()
        if fr is None:
            return (0.0, 0.0)
        rx, ry, rw, rh, s = fr
        return ((wx - rx) / s, (wy - ry) / s)

    def distance(self):
        return math.hypot(self.bx - self.ax, self.by - self.ay)

    def set_points(self, ax, ay, bx, by):
        self.ax, self.ay, self.bx, self.by = ax, ay, bx, by
        self.runtime.ref_distance = max(50.0, self.distance())
        self.rebuild_path()
        self.update()

    def set_duration(self, ms):
        self.duration_ms = max(50, int(ms))
        self.runtime.set_timing(duration_ms=self.duration_ms)
        self.rebuild_path()
        self.update()

    def set_cursor_override(self, x, y):
        self.cursor_override = (x, y)
        self.update()

    def clear_cursor_override(self):
        self.cursor_override = None
        self.update()

    def set_show_path(self, v: bool):
        self.show_path = v
        self.update()

    def set_show_brush(self, v: bool):
        self.show_brush = v
        self.update()

    def rebuild_path(self):
        self.path_points = []
        if self.runtime.anim is None:
            self._brush_data = {"stops": [], "ranges": []}
            return
        n = max(60, min(900, int(self.duration_ms / 10)))
        for i in range(n + 1):
            t = i / n
            self.path_points.append(self.runtime.pos(t, self.ax, self.ay, self.bx, self.by))
        ppl = 0.0
        for i in range(1, len(self.path_points)):
            ppl += math.hypot(self.path_points[i][0] - self.path_points[i - 1][0],
                              self.path_points[i][1] - self.path_points[i - 1][1])
        self.runtime.anim._pixel_length = ppl
        self.runtime.anim._monitor_width = self.virt_w
        self._brush_data = compute_brush_data(self.runtime.anim, samples=200)

    # ---------- симуляция кисти ----------
    def brush_begin(self):
        self._fade_timer.stop()
        self._brush_els = []
        self._brush_last_t = None
        self._brush_last_group = None
        self._brush_prev_pos = None
        self._brush_playing = True
        self.update()

    def brush_end(self):
        """Конец анимации: след живёт afterlife, затем гаснет end_fade."""
        self._brush_playing = False
        now = time.perf_counter() * 1000.0
        afterlife = 0
        if self.runtime.anim is not None:
            afterlife = getattr(self.runtime.anim, "brush_afterlife_ms", 0)
        for el in self._brush_els:
            el["fade_start"] = now + afterlife
        if self._brush_els:
            self._fade_timer.start()
        self.update()

    def brush_clear(self):
        self._fade_timer.stop()
        self._brush_els = []
        self._brush_last_t = None
        self._brush_last_group = None
        self._brush_prev_pos = None
        self._brush_playing = False
        self.update()

    def _on_fade_tick(self):
        now = time.perf_counter() * 1000.0
        alive = []
        for el in self._brush_els:
            fs = el.get("fade_start")
            if fs is not None:
                ef = el.get("end_fade", 0)
                elapsed = now - fs
                # элемент дожил до конца угасания — убираем независимо от видимости
                if elapsed >= 0 and (ef <= 0 or elapsed >= ef):
                    continue
            alive.append(el)
        self._brush_els = alive
        if not self._brush_els:
            self._fade_timer.stop()
            return
        self.update()

    def _range_at_u(self, u: float):
        ranges = self._brush_data.get("ranges", [])
        for i, r in enumerate(ranges):
            if r["u0"] <= u <= r["u1"]:
                return i, r
        if ranges:
            return len(ranges) - 1, ranges[-1]
        return None, None

    def _stop_at_u(self, u: float):
        stops = self._brush_data.get("stops", [])
        if not stops:
            return None

        def norm(s):
            r, g, b = parse_hex_color(s["color"])
            return {"rgb": (r, g, b), "width": float(s["width"]), "opacity": float(s["opacity"])}

        if u <= stops[0]["u"]:
            return norm(stops[0])
        if u >= stops[-1]["u"]:
            return norm(stops[-1])
        for i in range(len(stops) - 1):
            a = stops[i]
            b = stops[i + 1]
            if a["u"] <= u <= b["u"]:
                span = b["u"] - a["u"]
                t = 0.0 if span <= 1e-9 else (u - a["u"]) / span
                ca = parse_hex_color(a["color"])
                cb = parse_hex_color(b["color"])
                r = int(ca[0] + (cb[0] - ca[0]) * t)
                g = int(ca[1] + (cb[1] - ca[1]) * t)
                bl = int(ca[2] + (cb[2] - ca[2]) * t)
                return {
                    "rgb": (r, g, bl),
                    "width": float(a["width"] + (b["width"] - a["width"]) * t),
                    "opacity": float(a["opacity"] + (b["opacity"] - a["opacity"]) * t),
                }
        return norm(stops[-1])

    def set_playhead(self, t: Optional[float]):
        self.playhead_t = t
        if t is None:
            self.trail.clear()
            self.update()
            return
        self.trail.append(self.runtime.pos(t, self.ax, self.ay, self.bx, self.by))
        if self._brush_playing and self.runtime.anim is not None:
            anim = self.runtime.anim
            if anim.brush_mode:
                if self._brush_last_t is None:
                    self._brush_last_t = t
                if t >= self._brush_last_t:
                    self._emit_brush_between(self._brush_last_t, t)
                self._brush_last_t = t
        self.update()

    def _emit_brush_between(self, t0: float, t1: float):
        anim = self.runtime.anim
        if anim is None or t1 <= t0:
            return
        sub = max(1, int((t1 - t0) * 240))
        now = time.perf_counter() * 1000.0
        ranges = self._brush_data.get("ranges", [])
        for k in range(sub + 1):
            tt = t0 + (t1 - t0) * (k / sub)
            # финальный прогресс (база + моды + Поступь) — как в pos()
            u = self.runtime.progress_at(clamp(tt, 0.0, 1.0))
            gi, rng = self._range_at_u(u)
            if rng is None or not rng.get("enabled"):
                self._brush_last_group = gi
                continue
            st = self._stop_at_u(u)
            if st is None:
                continue
            x, y = self.runtime.pos(tt, self.ax, self.ay, self.bx, self.by)
            if self._brush_last_group is not None and gi != self._brush_last_group:
                prev_rng = None
                if 0 <= self._brush_last_group < len(ranges):
                    prev_rng = ranges[self._brush_last_group]
                if prev_rng is not None and not prev_rng.get("persist", True):
                    self._brush_els = [e for e in self._brush_els
                                     if e["group"] != self._brush_last_group]
                if (prev_rng is not None and prev_rng.get("enabled")
                        and self._brush_prev_pos is not None):
                    px, py = self._brush_prev_pos
                    self._brush_els.append({
                        "x": px, "y": py, "rgb": st["rgb"], "width": st["width"],
                        "opacity": st["opacity"], "birth": now,
                        "fade": rng.get("fade_lifetime", 0),
                        "wfade": rng.get("width_fade_time", 0),
                        "end_fade": rng.get("end_fade_ms", 0),
                        "group": gi, "fade_start": None,
                    })
            self._brush_last_group = gi
            self._brush_els.append({
                "x": x, "y": y, "rgb": st["rgb"], "width": st["width"],
                "opacity": st["opacity"], "birth": now,
                "fade": rng.get("fade_lifetime", 0),
                "wfade": rng.get("width_fade_time", 0),
                "end_fade": rng.get("end_fade_ms", 0),
                "group": gi, "fade_start": None,
            })
            self._brush_prev_pos = (x, y)
        if len(self._brush_els) > 4000:
            self._brush_els = self._brush_els[-4000:]

    # ---------- отрисовка ----------
    def paintEvent(self, event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.fillRect(self.rect(), QColor("#161719"))
        fr = self._fit_rect()
        if fr is None:
            painter.end()
            return
        rx, ry, rw, rh, s = fr
        painter.setPen(QPen(QColor("#4A4B4F"), 1))
        painter.setBrush(QBrush(QColor("#10151B")))
        painter.drawRect(QRectF(rx, ry, rw, rh))
        if self.show_path and len(self.path_points) >= 2:
            path = QPainterPath()
            p0 = self._to_widget(*self.path_points[0])
            path.moveTo(p0)
            for vx, vy in self.path_points[1:]:
                path.lineTo(self._to_widget(vx, vy))
            painter.setPen(QPen(QColor(127, 178, 255, 140), 2))
            painter.drawPath(path)
        if self.show_brush:
            if self._brush_playing or self._brush_els:
                self._draw_brush_elements(painter)
            else:
                self._draw_brush_static(painter)
        self._draw_endpoint(painter, self.ax, self.ay, QColor("#3DDC63"), "A")
        self._draw_endpoint(painter, self.bx, self.by, QColor("#FF6B4A"), "B")
        cursor_pos = None
        if self.cursor_override is not None:
            cursor_pos = self.cursor_override
        elif self.playhead_t is not None and self.runtime.anim is not None:
            cursor_pos = self.runtime.pos(self.playhead_t, self.ax, self.ay, self.bx, self.by)
        if cursor_pos is not None:
            cx, cy = cursor_pos
            cp = self._to_widget(cx, cy)
            if self.cursor_override is None:
                for i, (tx, ty) in enumerate(self.trail):
                    alpha = int(30 + 90 * (i / max(1, len(self.trail) - 1)))
                    c = QColor("#FFD24A")
                    c.setAlpha(alpha)
                    wp = self._to_widget(tx, ty)
                    r = 2 + 3 * (i / max(1, len(self.trail) - 1))
                    painter.setPen(Qt.PenStyle.NoPen)
                    painter.setBrush(QBrush(c))
                    painter.drawEllipse(wp, r, r)
            painter.setPen(QPen(QColor("#FFFFFF"), 2))
            painter.setBrush(QBrush(QColor("#FFD24A")))
            painter.drawEllipse(cp, 6, 6)
            painter.setPen(QPen(QColor("#CCCCCC"), 1))
            painter.setFont(QFont("Consolas", 8))
            painter.drawText(QPointF(cp.x() + 10, cp.y() - 8), f"({cx:.0f}, {cy:.0f})")
        painter.end()

    def _draw_brush_static(self, painter):
        stops = self._brush_data.get("stops", [])
        if len(stops) < 2:
            return
        n = len(self.path_points)
        if n < 2:
            return
        for st in stops:
            u = st["u"]
            idx = int(u * (n - 1))
            if idx >= n - 1:
                continue
            r, g, b = parse_hex_color(st["color"])
            c = QColor(r, g, b, int(st["opacity"]))
            p0 = self._to_widget(*self.path_points[idx])
            p1 = self._to_widget(*self.path_points[idx + 1])
            w = max(1.0, float(st["width"]) * 0.25)
            painter.setPen(QPen(c, w, Qt.PenStyle.SolidLine,
                                Qt.PenCapStyle.RoundCap, Qt.PenJoinStyle.RoundJoin))
            painter.drawLine(p0, p1)

    def _draw_brush_elements(self, painter):
        now = time.perf_counter() * 1000.0
        alive = []
        prev_pt = None
        prev_group = None
        for el in self._brush_els:
            age = now - el["birth"]
            alpha = float(el["opacity"])
            w = float(el["width"]) * 0.25
            ok = True
            lf = el.get("fade", 0)
            wfv = el.get("wfade", 0)
            if el.get("fade_start") is not None:
                # Финальное затухание (конец анимации).
                # Стартуем от ТЕКУЩИХ альфы/толщины с учётом уже
                # отработавшего "хвоста кометы", чтобы не было скачка.
                ef = el.get("end_fade", 0)
                elapsed = now - el["fade_start"]
                age_at_start = el["fade_start"] - el["birth"]
                if lf > 0:
                    alpha *= max(0.0, 1.0 - age_at_start / lf)
                if wfv > 0:
                    w = max(0.25, w * max(0.0, 1.0 - age_at_start / wfv))
                if elapsed < 0:
                    pass  # afterlife: держим текущие значения
                elif ef <= 0:
                    ok = False
                else:
                    fa = elapsed / ef
                    if fa >= 1:
                        ok = False
                    else:
                        alpha *= (1.0 - fa)
                        w = max(0.25, w * (1.0 - fa))
            else:
                # Обычное рисование: "хвост кометы" по времени жизни.
                if lf > 0:
                    if age >= lf:
                        ok = False
                    else:
                        alpha *= (1.0 - age / lf)
                if wfv > 0 and ok:
                    wfr = age / wfv
                    if wfr >= 1:
                        w = 0.25
                    else:
                        w = max(0.25, w * (1.0 - wfr))
            if not ok:
                prev_pt = None
                prev_group = None
                continue
            alive.append(el)
            pt = self._to_widget(el["x"], el["y"])
            if prev_pt is not None and prev_group == el["group"]:
                r, g, b = el["rgb"]
                c = QColor(r, g, b, int(clamp(alpha, 0, 255)))
                painter.setPen(QPen(c, max(0.5, w), Qt.PenStyle.SolidLine,
                                    Qt.PenCapStyle.RoundCap, Qt.PenJoinStyle.RoundJoin))
                painter.drawLine(prev_pt, pt)
            prev_pt = pt
            prev_group = el["group"]
        self._brush_els = alive

    def _draw_endpoint(self, painter, vx, vy, color, label):
        p = self._to_widget(vx, vy)
        painter.setPen(QPen(QColor("#FFFFFF"), 1))
        painter.setBrush(QBrush(color))
        painter.drawEllipse(p, 7, 7)
        painter.setPen(QPen(color.lighter(140), 1))
        painter.setFont(QFont("Segoe UI", 9, QFont.Weight.Bold))
        painter.drawText(QPointF(p.x() + 10, p.y() + 4), label)

    def mousePressEvent(self, event):
        if event.button() != Qt.MouseButton.LeftButton:
            return
        pos = event.position()
        pa = self._to_widget(self.ax, self.ay)
        pb = self._to_widget(self.bx, self.by)
        da = math.hypot(pos.x() - pa.x(), pos.y() - pa.y())
        db = math.hypot(pos.x() - pb.x(), pos.y() - pb.y())
        if da < 14 and da <= db:
            self._drag = "A"
        elif db < 14:
            self._drag = "B"
        else:
            return
        self.setCursor(Qt.CursorShape.ClosedHandCursor)

    def mouseMoveEvent(self, event):
        pos = event.position()
        if self._drag is None:
            pa = self._to_widget(self.ax, self.ay)
            pb = self._to_widget(self.bx, self.by)
            near = (math.hypot(pos.x() - pa.x(), pos.y() - pa.y()) < 14 or
                    math.hypot(pos.x() - pb.x(), pos.y() - pb.y()) < 14)
            self.setCursor(Qt.CursorShape.PointingHandCursor if near else Qt.CursorShape.ArrowCursor)
            return
        vx, vy = self._to_virtual(pos.x(), pos.y())
        vx = clamp(vx, 0.0, self.virt_w)
        vy = clamp(vy, 0.0, self.virt_h)
        if self._drag == "A":
            self.ax, self.ay = vx, vy
        else:
            self.bx, self.by = vx, vy
        self.runtime.ref_distance = max(50.0, self.distance())
        self.rebuild_path()
        self.update()
        self.ab_changed.emit()

    def mouseReleaseEvent(self, event):
        if self._drag is not None:
            self._drag = None
            self.setCursor(Qt.CursorShape.ArrowCursor)
        super().mouseReleaseEvent(event)