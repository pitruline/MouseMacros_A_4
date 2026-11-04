# -*- coding: utf-8 -*-
"""Модель данных: точки, кривые, модификаторы, кисть по сегментам, анимация."""
import math
import copy
from dataclasses import dataclass, field
from typing import List, Optional, Tuple

from .utils import clamp, clamp01, cubic_bezier, lerp_color_hex, sample_gradient

RAINBOW = ["#ff0000", "#ff8000", "#ffff00", "#00c000", "#0080ff", "#4000ff", "#8000ff"]


@dataclass
class BrushSegment:
    enabled: bool = False
    colors: List[str] = field(default_factory=lambda: ["#ff6600"])
    opacity: int = 200
    width: float = 18.0
    growth: bool = True
    step_ms: int = 0
    min_distance: float = 0.0
    fade_lifetime: int = 0
    width_fade_time: int = 0
    persist: bool = True
    end_fade_ms: int = -1
    color_repeat_pct: float = 0.0
    mouse_hold: bool = False

    def to_dict(self):
        return {
            "enabled": self.enabled, "colors": list(self.colors),
            "opacity": int(self.opacity), "width": float(self.width),
            "growth": self.growth, "step_ms": int(self.step_ms),
            "min_distance": float(self.min_distance),
            "fade_lifetime": int(self.fade_lifetime),
            "width_fade_time": int(self.width_fade_time),
            "persist": self.persist, "end_fade_ms": int(self.end_fade_ms),
            "color_repeat_pct": float(self.color_repeat_pct),
            "mouse_hold": self.mouse_hold,
        }

    @staticmethod
    def from_dict(d):
        if not isinstance(d, dict):
            return BrushSegment()
        cols = d.get("colors") or ["#ff6600"]
        cols = [str(c) for c in cols if str(c).strip()]
        if not cols:
            cols = ["#ff6600"]
        return BrushSegment(
            enabled=bool(d.get("enabled", False)),
            colors=cols,
            opacity=int(d.get("opacity", 200)),
            width=float(d.get("width", 18.0)),
            growth=bool(d.get("growth", True)),
            step_ms=int(d.get("step_ms", 0)),
            min_distance=float(d.get("min_distance", 0.0)),
            fade_lifetime=int(d.get("fade_lifetime", 0)),
            width_fade_time=int(d.get("width_fade_time", 0)),
            persist=bool(d.get("persist", True)),
            end_fade_ms=int(d.get("end_fade_ms", -1)),
            color_repeat_pct=float(d.get("color_repeat_pct", 0.0)),
            mouse_hold=bool(d.get("mouse_hold", False)),
        )

    def apply_dict(self, d):
        other = BrushSegment.from_dict(d)
        self.enabled = other.enabled
        self.colors = list(other.colors)
        self.opacity = other.opacity
        self.width = other.width
        self.growth = other.growth
        self.step_ms = other.step_ms
        self.min_distance = other.min_distance
        self.fade_lifetime = other.fade_lifetime
        self.width_fade_time = other.width_fade_time
        self.persist = other.persist
        self.end_fade_ms = other.end_fade_ms
        self.color_repeat_pct = other.color_repeat_pct
        self.mouse_hold = other.mouse_hold


@dataclass
class CurvePoint:
    x: float = 0.0
    y: float = 0.0
    mode: str = "corner"
    locked: bool = False
    handle_in: Optional[Tuple[float, float]] = None
    handle_out: Optional[Tuple[float, float]] = None
    blend_in: float = 0.0
    blend_out: float = 0.0

    def to_dict(self):
        d = {"x": self.x, "y": self.y, "mode": self.mode, "locked": self.locked}
        if self.handle_in is not None:
            d["handle_in"] = list(self.handle_in)
        if self.handle_out is not None:
            d["handle_out"] = list(self.handle_out)
        d["blend_in"] = float(self.blend_in)
        d["blend_out"] = float(self.blend_out)
        return d

    @staticmethod
    def from_dict(d):
        p = CurvePoint(x=float(d.get("x", 0)), y=float(d.get("y", 0)),
                       mode=d.get("mode", "corner"), locked=bool(d.get("locked", False)))
        if d.get("handle_in") is not None:
            p.handle_in = (float(d["handle_in"][0]), float(d["handle_in"][1]))
        if d.get("handle_out") is not None:
            p.handle_out = (float(d["handle_out"][0]), float(d["handle_out"][1]))
        p.blend_in = float(d.get("blend_in", 0.0))
        p.blend_out = float(d.get("blend_out", 0.0))
        return p


@dataclass
class Curve:
    points: List[CurvePoint] = field(default_factory=list)
    visible: bool = True
    kind: str = "path"
    revision: int = 0
    brush_segments: List[BrushSegment] = field(default_factory=list)

    def bump(self):
        self.revision += 1

    def ensure_segments(self):
        n = max(0, len(self.points) - 1)
        while len(self.brush_segments) < n:
            self.brush_segments.append(BrushSegment())
        if len(self.brush_segments) > n:
            self.brush_segments = self.brush_segments[:n]

    def seg_insert(self, idx: int):
        if 0 <= idx - 1 < len(self.brush_segments):
            new_seg = copy.deepcopy(self.brush_segments[idx - 1])
        else:
            new_seg = BrushSegment()
        self.brush_segments.insert(idx, new_seg)
        self.ensure_segments()

    def seg_delete(self, pi: int):
        if 0 <= pi < len(self.brush_segments):
            self.brush_segments.pop(pi)
        self.ensure_segments()

    def reset_segments(self):
        n = max(0, len(self.points) - 1)
        self.brush_segments = [BrushSegment() for _ in range(n)]

    def get_eval_cache(self, smoothing):
        if getattr(self, "_cache_rev", -1) == self.revision and getattr(self, "_cache_sm", -1) == smoothing:
            return getattr(self, "_cache_pts", None)
        return None

    def set_eval_cache(self, smoothing, pts):
        self._cache_rev = self.revision
        self._cache_sm = smoothing
        self._cache_pts = pts

    def default_for(self, curve_type: str):
        self.kind = curve_type
        if curve_type == "path":
            self.points = [CurvePoint(0, 0, "corner", locked=True),
                           CurvePoint(1, 0, "corner", locked=True)]
        else:
            self.points = [CurvePoint(0, 0, "corner", locked=True),
                           CurvePoint(1, 1, "corner", locked=True)]
        self.reset_segments()
        self.bump()

    def normalize_endpoints(self, curve_type: str):
        self.kind = curve_type
        end_a = (0.0, 0.0)
        end_b = (1.0, 0.0) if curve_type == "path" else (1.0, 1.0)
        if len(self.points) < 2:
            self.points = [CurvePoint(end_a[0], end_a[1], "corner", locked=True),
                           CurvePoint(end_b[0], end_b[1], "corner", locked=True)]
            self.ensure_segments()
            self.bump()
            return
        middle = []
        existing_first = None
        existing_last = None
        for p in self.points:
            p.locked = False
            if curve_type == "path":
                p.x = clamp(p.x, -1.0, 2.0)
                p.y = clamp(p.y, -2.0, 2.0)
            else:
                p.x = clamp(p.x, 0.0, 1.0)
                p.y = clamp(p.y, -1.0, 2.0)
            if abs(p.x - end_a[0]) < 1e-6 and abs(p.y - end_a[1]) < 1e-6:
                existing_first = p
                continue
            if abs(p.x - end_b[0]) < 1e-6 and abs(p.y - end_b[1]) < 1e-6:
                existing_last = p
                continue
            middle.append(p)
        if curve_type == "speed":
            middle.sort(key=lambda q: q.x)
        a = CurvePoint(end_a[0], end_a[1], "corner", locked=True)
        b = CurvePoint(end_b[0], end_b[1], "corner", locked=True)
        if existing_first is not None:
            a.mode = existing_first.mode
            a.handle_in = existing_first.handle_in
            a.handle_out = existing_first.handle_out
        if existing_last is not None:
            b.mode = existing_last.mode
            b.handle_in = existing_last.handle_in
            b.handle_out = existing_last.handle_out
        self.points = [a] + middle + [b]
        self.ensure_segments()
        self.bump()

    def to_dict(self):
        d = {"points": [p.to_dict() for p in self.points]}
        if self.kind == "path":
            self.ensure_segments()
            d["segments"] = [s.to_dict() for s in self.brush_segments]
        return d

    @staticmethod
    def from_dict(d):
        c = Curve()
        for pd in d.get("points", []):
            c.points.append(CurvePoint.from_dict(pd))
        segs = d.get("segments")
        if segs is not None:
            c.brush_segments = [BrushSegment.from_dict(sd) for sd in segs]
        c.ensure_segments()
        return c


def evaluate_curve(curve: Curve, smoothing: int = 64) -> List[Tuple[float, float]]:
    cached = curve.get_eval_cache(smoothing)
    if cached is not None:
        return cached
    ordered = (curve.kind == "path")
    pts = curve.points if ordered else sorted(curve.points, key=lambda p: p.x)
    if len(pts) < 2:
        out = [(0, 0), (1, 0)]
        curve.set_eval_cache(smoothing, out)
        return out
    result = []
    for i in range(len(pts) - 1):
        result.extend(_eval_segment_pts(pts[i], pts[i + 1], smoothing, len(pts)))
    if not result:
        result = [(0, 0), (1, 0)]
    curve.set_eval_cache(smoothing, result)
    return result


def _eval_segment_pts(p0: CurvePoint, p1: CurvePoint, smoothing: int, total_pts: int):
    out = []
    if p0.mode == "corner" and p1.mode == "corner":
        steps = max(2, smoothing // max(1, total_pts - 1))
        for s in range(steps + 1):
            t = s / steps
            out.append((p0.x + (p1.x - p0.x) * t, p0.y + (p1.y - p0.y) * t))
    else:
        h_out = p0.handle_out if p0.handle_out else (0, 0)
        h_in = p1.handle_in if p1.handle_in else (0, 0)
        c1 = (p0.x + h_out[0], p0.y + h_out[1])
        c2 = (p1.x + h_in[0], p1.y + h_in[1])
        steps = max(4, smoothing)
        for s in range(steps + 1):
            out.append(cubic_bezier((p0.x, p0.y), c1, c2, (p1.x, p1.y), s / steps))
    return out


def evaluate_segment(curve: Curve, i: int, steps: int = 24) -> List[Tuple[float, float]]:
    pts = curve.points
    if i < 0 or i >= len(pts) - 1:
        return []
    return _eval_segment_pts(pts[i], pts[i + 1], max(4, steps), len(pts))


def apply_curve_preset(curve: Curve, preset: str):
    if preset == "none" or len(curve.points) < 2:
        return
    curve.points = [curve.points[0], curve.points[-1]]
    a = curve.points[0]
    b = curve.points[-1]
    if preset == "arc":
        m = CurvePoint((a.x + b.x) / 2, max(a.y, b.y) + 0.5, "smooth")
        m.handle_in = (-0.25, 0)
        m.handle_out = (0.25, 0)
        curve.points.insert(1, m)
    elif preset == "sine":
        n = 6
        for i in range(1, n):
            t = i / n
            x = a.x + (b.x - a.x) * t
            y = (a.y + b.y) / 2 + 0.4 * math.sin(2 * math.pi * t)
            p = CurvePoint(x, y, "smooth")
            dx = (b.x - a.x) / n * 0.3
            p.handle_in = (-dx, 0)
            p.handle_out = (dx, 0)
            curve.points.insert(i, p)
    elif preset == "zigzag":
        n = 5
        for i in range(1, n):
            t = i / n
            x = a.x + (b.x - a.x) * t
            y = (a.y + b.y) / 2 + (0.4 if i % 2 == 1 else -0.4)
            curve.points.insert(i, CurvePoint(x, y, "corner"))
    elif preset == "spiral":
        n = 8
        cx = (a.x + b.x) / 2
        cy = (a.y + b.y) / 2
        for i in range(1, n):
            t = i / n
            angle = t * math.pi * 3
            r = 0.1 + 0.3 * t
            x = cx + r * math.cos(angle)
            y = cy + r * math.sin(angle)
            curve.points.insert(i, CurvePoint(x, y, "smooth"))
    elif preset == "figure8":
        n = 8
        cx = (a.x + b.x) / 2
        cy = (a.y + b.y) / 2
        for i in range(1, n):
            t = i / n
            angle = t * 2 * math.pi
            x = cx + 0.4 * math.sin(angle)
            y = cy + 0.3 * math.sin(2 * angle)
            curve.points.insert(i, CurvePoint(x, y, "smooth"))
    curve.reset_segments()
    curve.bump()


# ============================================================================
#  МОДИФИКАТОРЫ
# ============================================================================
# Базовые типы доступны для обеих кривых.
BASE_MODIFIER_TYPES = ["noise", "jerk", "tremor", "overshoot", "drift", "hesitation"]
# Полный список (порядок важен: используется для детерминированного seed!).
# Новые типы ДОБАВЛЕНЫ В КОНЕЦ, чтобы не менять seed старых анимаций.
MODIFIER_TYPES = BASE_MODIFIER_TYPES + ["stride", "inertia"]


def modifier_types_for(target: str) -> List[str]:
    """Типы модификаторов, доступные для данной кривой.

    «Задержка» (hesitation) — только для скорости: на пути она ничего не делает
    (ни в редакторе, ни в AHK-проигрывателе)."""
    if target == "path":
        return [t for t in BASE_MODIFIER_TYPES if t != "hesitation"] + ["inertia"]
    return BASE_MODIFIER_TYPES + ["stride"]


@dataclass
class Modifier:
    type: str = "noise"
    name: str = ""
    target: str = "path"
    enabled: bool = True
    scale: float = 1.0
    amplitude: float = 0.3
    smoothness: float = 0.5
    seed_mode: str = "time"
    seed_value: int = 0
    # --- новые поля (версия 7) ---
    # продольная составляющая для путевых модификаторов
    amplitude_along: float = 0.0
    # связь каждого параметра со скоростью курсора, диапазон [-1, 1]:
    # -1 = сильнее на медленном, 0 = нет связи, +1 = сильнее на скорости
    amp_coupling: float = 0.0
    along_coupling: float = 0.0
    scale_coupling: float = 0.0
    smooth_coupling: float = 0.0
    # для "stride" (Поступь): режим "all" | "mods_only";
    # amplitude у stride = сила срезания 0..1
    mode: str = "all"
    # для "inertia": отклонение min/max в % от диагонали экрана
    pct_min: float = 0.0
    pct_max: float = 3.0

    def to_dict(self):
        return {
            "type": self.type, "name": self.name, "target": self.target,
            "enabled": self.enabled, "scale": self.scale,
            "amplitude": self.amplitude, "smoothness": self.smoothness,
            "seed_mode": self.seed_mode, "seed_value": self.seed_value,
            "amplitude_along": self.amplitude_along,
            "amp_coupling": self.amp_coupling,
            "along_coupling": self.along_coupling,
            "scale_coupling": self.scale_coupling,
            "smooth_coupling": self.smooth_coupling,
            "mode": self.mode,
            "pct_min": self.pct_min,
            "pct_max": self.pct_max,
        }

    @staticmethod
    def from_dict(d):
        return Modifier(
            type=d.get("type", "noise"), name=d.get("name", ""),
            target=d.get("target", "path"), enabled=d.get("enabled", True),
            scale=float(d.get("scale", 1.0)),
            amplitude=float(d.get("amplitude", 0.3)),
            smoothness=float(d.get("smoothness", 0.5)),
            seed_mode=d.get("seed_mode", "time"),
            seed_value=int(d.get("seed_value", 0)),
            amplitude_along=float(d.get("amplitude_along", 0.0)),
            amp_coupling=float(d.get("amp_coupling", 0.0)),
            along_coupling=float(d.get("along_coupling", 0.0)),
            scale_coupling=float(d.get("scale_coupling", 0.0)),
            smooth_coupling=float(d.get("smooth_coupling", 0.0)),
            mode=d.get("mode", "all"),
            pct_min=float(d.get("pct_min", 0.0)),
            pct_max=float(d.get("pct_max", 3.0)),
        )


def compute_brush_data(anim, samples: int = 256):
    """Возвращает {'stops', 'ranges', 'hold_ranges'}.

    hold_ranges считается ВСЕГДА (не зависит от кисти) — это сегменты с mouse_hold.
    stops/ranges считаются только при включённой кисти.
    """
    result = {"stops": [], "ranges": [], "hold_ranges": []}
    if anim is None:
        return result
    curve = anim.path_curve
    pts = curve.points
    if len(pts) < 2:
        return result
    path_pixel_length = getattr(anim, "_pixel_length", None)
    monitor_width = getattr(anim, "_monitor_width", None)
    lengths = []
    total = 0.0
    steps = max(8, anim.smoothing)
    for i in range(len(pts) - 1):
        sp = evaluate_segment(curve, i, steps)
        L = 0.0
        for k in range(1, len(sp)):
            L += math.hypot(sp[k][0] - sp[k - 1][0], sp[k][1] - sp[k - 1][1])
        lengths.append(L)
        total += L
    if total < 1e-9:
        return result
    bounds = [0.0]
    acc = 0.0
    for L in lengths:
        acc += L
        bounds.append(acc / total)
    bounds[-1] = 1.0
    nseg = len(pts) - 1
    curve.ensure_segments()
    segs = curve.brush_segments
    # --- зажатие кнопки мыши: независимо от кисти ---
    for i in range(nseg):
        if segs[i].mouse_hold:
            result["hold_ranges"].append({"u0": bounds[i], "u1": bounds[i + 1]})
    # --- кисть ---
    if not anim.brush_mode:
        return result

    def span_of(i):
        return max(0.0, bounds[i + 1] - bounds[i])

    def repeat_f(seg, f_norm, u, u0):
        pct = getattr(seg, "color_repeat_pct", 0.0)
        if pct and pct > 0 and path_pixel_length and monitor_width and path_pixel_length > 0:
            period_px = monitor_width * pct / 100.0
            if period_px > 1e-6:
                pix = (u - u0) * path_pixel_length
                return (pix / period_px) % 1.0
        return f_norm

    if anim.brush_unified:
        g = anim.brush_global
        end_fade = g.end_fade_ms if g.end_fade_ms >= 0 else anim.brush_end_fade_ms
        result["ranges"] = [{
            "u0": 0.0, "u1": 1.0, "enabled": bool(g.enabled), "persist": True,
            "fade_lifetime": int(g.fade_lifetime), "width_fade_time": int(g.width_fade_time),
            "step_ms": int(g.step_ms), "min_distance": float(g.min_distance),
            "growth": bool(g.growth), "end_fade_ms": int(end_fade),
        }]

        def style_at(u):
            if not g.enabled:
                return None
            f = repeat_f(g, f_norm=u, u=u, u0=0.0)
            return sample_gradient(g.colors, f), float(g.width), float(g.opacity)
    else:
        ranges = []
        for i in range(nseg):
            s = segs[i]
            end_fade = s.end_fade_ms if s.end_fade_ms >= 0 else anim.brush_end_fade_ms
            ranges.append({
                "u0": bounds[i], "u1": bounds[i + 1], "enabled": bool(s.enabled),
                "persist": bool(s.persist), "fade_lifetime": int(s.fade_lifetime),
                "width_fade_time": int(s.width_fade_time), "step_ms": int(s.step_ms),
                "min_distance": float(s.min_distance), "growth": bool(s.growth),
                "end_fade_ms": int(end_fade),
            })
        result["ranges"] = ranges
        Lpart = [0.0] * (nseg + 1)
        Rpart = [0.0] * (nseg + 1)
        for j in range(1, nseg):
            if segs[j - 1].enabled and segs[j].enabled:
                Lpart[j] = clamp(pts[j].blend_in, 0.0, 100.0) / 100.0 * span_of(j - 1)
                Rpart[j] = clamp(pts[j].blend_out, 0.0, 100.0) / 100.0 * span_of(j)
        for i in range(nseg):
            a = Rpart[i] if i >= 1 else 0.0
            b = Lpart[i + 1] if i + 1 <= nseg - 1 else 0.0
            ssum = a + b
            sp = span_of(i)
            if ssum > sp and ssum > 1e-9:
                k = sp / ssum
                if i >= 1:
                    Rpart[i] *= k
                if i + 1 <= nseg - 1:
                    Lpart[i + 1] *= k

        def style_at(u):
            si = nseg - 1
            for i in range(nseg):
                if u <= bounds[i + 1]:
                    si = i
                    break
            s = segs[si]
            if not s.enabled:
                return None
            if si >= 1:
                lz = Lpart[si]
                rz = Rpart[si]
                if lz + rz > 1e-9:
                    z0 = bounds[si] - lz
                    z1 = bounds[si] + rz
                    if z0 <= u <= z1:
                        t = (u - z0) / (lz + rz)
                        prev = segs[si - 1]
                        col = lerp_color_hex(prev.colors[-1], s.colors[0], t)
                        w = prev.width + (s.width - prev.width) * t
                        op = prev.opacity + (s.opacity - prev.opacity) * t
                        return col, float(w), float(op)
            if si <= nseg - 2:
                lz = Lpart[si + 1]
                rz = Rpart[si + 1]
                if lz + rz > 1e-9:
                    z0 = bounds[si + 1] - lz
                    z1 = bounds[si + 1] + rz
                    if z0 <= u <= z1:
                        t = (u - z0) / (lz + rz)
                        nxt = segs[si + 1]
                        col = lerp_color_hex(s.colors[-1], nxt.colors[0], t)
                        w = s.width + (nxt.width - s.width) * t
                        op = s.opacity + (nxt.opacity - s.opacity) * t
                        return col, float(w), float(op)
            u0 = bounds[si] + (Rpart[si] if si >= 1 else 0.0)
            u1 = bounds[si + 1] - (Lpart[si + 1] if si <= nseg - 2 else 0.0)
            if u1 - u0 < 1e-9:
                f = 0.5
            else:
                f = clamp01((u - u0) / (u1 - u0))
            f = repeat_f(s, f, u, u0)
            return sample_gradient(s.colors, f), float(s.width), float(s.opacity)

    stops = []
    for k in range(samples + 1):
        u = k / samples
        st = style_at(u)
        if st is None:
            continue
        col, w, op = st
        stops.append({"u": round(u, 5), "color": col,
                      "width": round(float(w), 2), "opacity": int(op)})
    result["stops"] = stops
    return result


@dataclass
class AnimationFile:
    name: str = "new_anim"
    label: str = ""
    version: int = 7
    smoothing: int = 64
    hybrid_weight: float = 0.0
    fixed_deviation: float = 120.0
    hybrid_weight_along: float = 0.0
    fixed_deviation_along: float = 120.0
    brush_mode: bool = False
    brush_unified: bool = False
    brush_global: BrushSegment = field(default_factory=BrushSegment)
    brush_end_fade_ms: int = 0
    brush_afterlife_ms: int = 0
    jitter_enabled: bool = False
    jitter_amp: float = 0.0
    jitter_seed: int = 0
    path_curve: Curve = field(default_factory=lambda: Curve())
    speed_curve: Curve = field(default_factory=lambda: Curve())
    modifiers: List[Modifier] = field(default_factory=list)
    file_path: Optional[object] = None

    def __post_init__(self):
        if not self.path_curve.points:
            self.path_curve.default_for("path")
        if not self.speed_curve.points:
            self.speed_curve.default_for("speed")
        self.path_curve.kind = "path"
        self.speed_curve.kind = "speed"
        self.path_curve.normalize_endpoints("path")
        self.speed_curve.normalize_endpoints("speed")
        self.path_curve.ensure_segments()

    def to_dict(self):
        bd = compute_brush_data(self)
        return {"name": self.name, "label": self.label, "version": self.version,
                "smoothing": self.smoothing,
                "hybrid_weight": self.hybrid_weight,
                "fixed_deviation": self.fixed_deviation,
                "hybrid_weight_along": self.hybrid_weight_along,
                "fixed_deviation_along": self.fixed_deviation_along,
                "brush_mode": self.brush_mode,
                "brush_unified": self.brush_unified,
                "brush_global": self.brush_global.to_dict(),
                "brush_end_fade_ms": int(self.brush_end_fade_ms),
                "brush_afterlife_ms": int(self.brush_afterlife_ms),
                "brush_stops": bd["stops"],
                "brush_ranges": bd["ranges"],
                "hold_ranges": bd["hold_ranges"],
                "jitter_enabled": self.jitter_enabled,
                "jitter_amp": self.jitter_amp,
                "jitter_seed": self.jitter_seed,
                "path_curve": self.path_curve.to_dict(),
                "speed_curve": self.speed_curve.to_dict(),
                "modifiers": [m.to_dict() for m in self.modifiers],
                "created": getattr(self, "_created", ""),
                "modified": ""}

    @staticmethod
    def from_dict(d, path=None):
        a = AnimationFile()
        a.name = d.get("name", "unnamed")
        a.label = d.get("label", "")
        a.version = int(d.get("version", 7))
        a.smoothing = int(d.get("smoothing", 64))
        a.hybrid_weight = clamp(float(d.get("hybrid_weight", 0.0)), 0, 1)
        a.fixed_deviation = float(d.get("fixed_deviation", 120.0))
        a.hybrid_weight_along = clamp(float(d.get("hybrid_weight_along", 0.0)), 0, 1)
        a.fixed_deviation_along = float(d.get("fixed_deviation_along", 120.0))
        a.brush_mode = bool(d.get("brush_mode", False))
        a.brush_unified = bool(d.get("brush_unified", False))
        a.brush_global = BrushSegment.from_dict(d.get("brush_global", {}))
        a.brush_end_fade_ms = int(d.get("brush_end_fade_ms", 0))
        a.brush_afterlife_ms = int(d.get("brush_afterlife_ms", 0))
        a.jitter_enabled = bool(d.get("jitter_enabled", False))
        a.jitter_amp = float(d.get("jitter_amp", 0.0))
        a.jitter_seed = int(d.get("jitter_seed", 0))
        a.path_curve = Curve.from_dict(d.get("path_curve", {}))
        a.speed_curve = Curve.from_dict(d.get("speed_curve", {}))
        if not a.path_curve.points:
            a.path_curve.default_for("path")
        if not a.speed_curve.points:
            a.speed_curve.default_for("speed")
        a.path_curve.kind = "path"
        a.speed_curve.kind = "speed"
        a.path_curve.normalize_endpoints("path")
        a.speed_curve.normalize_endpoints("speed")
        a.path_curve.ensure_segments()
        a.modifiers = [Modifier.from_dict(md) for md in d.get("modifiers", [])]
        a.file_path = path
        a._created = d.get("created", "")
        return a