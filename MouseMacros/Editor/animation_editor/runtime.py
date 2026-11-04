# -*- coding: utf-8 -*-
"""Рантайм: сэмплеры, профиль скорости, вычисление позиций, модификаторы."""
import math, bisect, random, time
from typing import List, Optional, Tuple

from .utils import clamp, clamp01, lerp, smoothstep, hash01, value_noise, endpoint_window
from .models import Curve, Modifier, MODIFIER_TYPES, AnimationFile, evaluate_curve

VEL_SAMPLES = 256    # семплов профиля скорости
PROG_SAMPLES = 512   # семплов таблицы финального прогресса (Поступь)
ALONG_SEED_SHIFT = 77701  # сдвиг сида для продольной составляющей (синхронно с AHK!)


def speed_multiplier(coupling: float, v: float) -> float:
    """Множитель связи параметра со скоростью.

    coupling ∈ [-1, 1]: -1 = сильнее на медленном, 0 = нет связи,
    +1 = сильнее на скорости. v ∈ [0, 1] — нормированная скорость.
    Результат ∈ [0, 1].
    """
    c = clamp(coupling, -1.0, 1.0)
    vv = clamp01(v)
    target = vv if c >= 0 else 1.0 - vv
    return (1.0 - abs(c)) + abs(c) * target


def _interp_table(xs: List[float], ys: List[float], x: float) -> float:
    if not xs:
        return 0.0
    if x <= xs[0]:
        return ys[0]
    if x >= xs[-1]:
        return ys[-1]
    i = bisect.bisect_left(xs, x)
    x0, x1 = xs[i - 1], xs[i]
    y0, y1 = ys[i - 1], ys[i]
    if x1 == x0:
        return y1
    return y0 + (y1 - y0) * (x - x0) / (x1 - x0)


class CurveSampler:
    def __init__(self):
        self.xs = []; self.ys = []; self._rev = -1; self._sm = -1; self._cid = -1

    def invalidate(self):
        self._rev = -1; self._cid = -1; self.xs = []; self.ys = []

    def build(self, curve: Curve, n: int):
        cid = id(curve)
        if self._cid == cid and self._rev == curve.revision and self._sm == n and self.xs:
            return
        pts = evaluate_curve(curve, n)
        xs = []; ys = []
        for x, y in pts:
            if xs and x <= xs[-1]:
                if x == xs[-1]:
                    ys[-1] = y
                continue
            xs.append(x); ys.append(y)
        if len(xs) < 2:
            xs = [0.0, 1.0]; ys = [0.0, 1.0]
        self.xs = xs; self.ys = ys
        self._rev = curve.revision; self._sm = n; self._cid = cid

    def value_at(self, x: float) -> float:
        if not self.xs:
            return 0.0
        if x <= self.xs[0]:
            return self.ys[0]
        if x >= self.xs[-1]:
            return self.ys[-1]
        i = bisect.bisect_left(self.xs, x)
        x0, x1 = self.xs[i - 1], self.xs[i]
        y0, y1 = self.ys[i - 1], self.ys[i]
        if x1 == x0:
            return y1
        return y0 + (y1 - y0) * (x - x0) / (x1 - x0)


class PathParametric:
    def __init__(self):
        self.xs = []; self.ys = []; self.cum = []; self.total = 0.0
        self._rev = -1; self._sm = -1; self._cid = -1

    def invalidate(self):
        self._rev = -1; self._cid = -1
        self.xs = []; self.ys = []; self.cum = []; self.total = 0.0

    def build(self, curve: Curve, smoothing: int):
        cid = id(curve)
        if self._cid == cid and self._rev == curve.revision and self._sm == smoothing and self.xs:
            return
        pts = evaluate_curve(curve, smoothing)
        if len(pts) < 2:
            self.xs = [0.0, 1.0]; self.ys = [0.0, 0.0]
            self.cum = [0.0, 1.0]; self.total = 1.0
            self._rev = curve.revision; self._sm = smoothing; self._cid = cid
            return
        xs = [p[0] for p in pts]; ys = [p[1] for p in pts]
        cum = [0.0]; total = 0.0
        for i in range(1, len(pts)):
            total += math.hypot(xs[i] - xs[i - 1], ys[i] - ys[i - 1])
            cum.append(total)
        if total < 1e-9:
            total = 1e-9
        self.xs = xs; self.ys = ys; self.cum = cum; self.total = total
        self._rev = curve.revision; self._sm = smoothing; self._cid = cid

    def point_at(self, u: float) -> Tuple[float, float]:
        if not self.xs:
            return (0.0, 0.0)
        if self.total < 1e-9:
            return (self.xs[0], self.ys[0])
        target = u * self.total
        if target <= 0:
            if len(self.xs) >= 2:
                dx = self.xs[1] - self.xs[0]; dy = self.ys[1] - self.ys[0]
                seg = math.hypot(dx, dy)
                if seg > 1e-9:
                    return (self.xs[0] + dx / seg * target, self.ys[0] + dy / seg * target)
            return (self.xs[0], self.ys[0])
        if target >= self.total:
            extra = target - self.total
            if len(self.xs) >= 2:
                dx = self.xs[-1] - self.xs[-2]; dy = self.ys[-1] - self.ys[-2]
                seg = math.hypot(dx, dy)
                if seg > 1e-9:
                    return (self.xs[-1] + dx / seg * extra, self.ys[-1] + dy / seg * extra)
            return (self.xs[-1], self.ys[-1])
        i = bisect.bisect_left(self.cum, target)
        if i <= 0:
            i = 1
        if i >= len(self.cum):
            i = len(self.cum) - 1
        seg_len = self.cum[i] - self.cum[i - 1]
        if seg_len < 1e-9:
            return (self.xs[i], self.ys[i])
        t = (target - self.cum[i - 1]) / seg_len
        return (self.xs[i - 1] + (self.xs[i] - self.xs[i - 1]) * t,
                self.ys[i - 1] + (self.ys[i] - self.ys[i - 1]) * t)


class AnimRuntime:
    def __init__(self):
        self.anim: Optional[AnimationFile] = None
        self.seed: int = random.randint(1, 2 ** 31)
        self.speed_sampler = CurveSampler()
        self.path_parametric = PathParametric()
        self.peak_disp = 0.0
        self.peak_along_disp = 0.0
        # размеры экрана (для "Инерции", % от диагонали) — ставит PreviewWidget
        self.screen_w = 2560.0
        self.screen_h = 1440.0
        # опорная дистанция A→B (для оверлея в единицах кривой)
        self.ref_distance = 800.0
        # тайминг (для ограничения частоты Тремора, как в AHK-проигрывателе)
        self.fps = 60.0
        self.duration_ms = 1000
        # id(модификатор) -> позиция среди ВКЛЮЧЁННЫХ в порядке файла (с 1) — как m.idx в AHK
        self._mod_idx = {}
        # профиль скорости (по базовой кривой скорости)
        self._vel_t_xs: List[float] = []
        self._vel_t_ys: List[float] = []
        self._vel_u_xs: List[float] = []
        self._vel_u_ys: List[float] = []
        # таблица финального прогресса (Поступь)
        self._prog_xs: List[float] = []
        self._prog_ys: List[float] = []
        self._prog_active = False

    def set_anim(self, anim: Optional[AnimationFile]):
        self.anim = anim
        self.speed_sampler.invalidate()
        self.path_parametric.invalidate()
        self.rebuild()

    def rebuild(self):
        self._rebuild_mod_index()
        if self.anim is None:
            self._prog_active = False
            self._prog_xs = []; self._prog_ys = []
            return
        n = max(8, self.anim.smoothing) * 2
        self.speed_sampler.build(self.anim.speed_curve, n)
        self.path_parametric.build(self.anim.path_curve, n)
        self._compute_peak_disp()
        self._compute_peak_along_disp()
        self._build_velocity_tables()
        self._build_progress_table()

    # ---------- пики отклонений ----------
    def _compute_peak_disp(self):
        if self.anim is None:
            self.peak_disp = 0.0
            return
        peak = 0.0
        samples = 200
        for i in range(samples + 1):
            u = i / samples
            _, perp_frac = self.path_parametric.point_at(u)
            d = abs(perp_frac)
            if d > peak:
                peak = d
        self.peak_disp = peak

    def _compute_peak_along_disp(self):
        if self.anim is None:
            self.peak_along_disp = 0.0
            return
        peak = 0.0
        samples = 200
        for i in range(samples + 1):
            u = i / samples
            along_frac, _ = self.path_parametric.point_at(u)
            d = abs(along_frac - u)
            if d > peak:
                peak = d
        self.peak_along_disp = peak

    # ---------- профиль скорости ----------
    def _build_velocity_tables(self):
        """Профиль скорости по БАЗОВОЙ кривой скорости (без модификаторов).

        v(t) — нормированная |du/dt| (1 = самый быстрый участок).
        Плюс инверсная таблица v(u) для путевых модификаторов.
        """
        n = VEL_SAMPLES
        ts = [i / n for i in range(n + 1)]
        bases = [self.speed_sampler.value_at(t) for t in ts]
        vs = [0.0] * (n + 1)
        peak = 0.0
        for i in range(n + 1):
            i0 = max(0, i - 1)
            i1 = min(n, i + 1)
            dt = ts[i1] - ts[i0]
            d = abs(bases[i1] - bases[i0]) / dt if dt > 1e-9 else 0.0
            vs[i] = d
            if d > peak:
                peak = d
        if peak < 1e-9:
            vnorm = [0.0] * (n + 1)
        else:
            vnorm = [d / peak for d in vs]
        self._vel_t_xs = ts
        self._vel_t_ys = vnorm
        # u -> v: при неоднозначности (непромонотонная база) берём максимум
        umap = {}
        for i in range(n + 1):
            u = clamp01(bases[i])
            v = vnorm[i]
            if u in umap:
                if v > umap[u]:
                    umap[u] = v
            else:
                umap[u] = v
        items = sorted(umap.items())
        us = [p[0] for p in items]
        uvs = [p[1] for p in items]
        if not us:
            us = [0.0, 1.0]; uvs = [0.0, 0.0]
        else:
            if us[0] > 0.0:
                us.insert(0, 0.0); uvs.insert(0, uvs[0])
            if us[-1] < 1.0:
                us.append(1.0); uvs.append(uvs[-1])
        self._vel_u_xs = us
        self._vel_u_ys = uvs

    def velocity_at_t(self, t: float) -> float:
        return clamp01(_interp_table(self._vel_t_xs, self._vel_t_ys, t))

    def velocity_at_u(self, u: float) -> float:
        return clamp01(_interp_table(self._vel_u_xs, self._vel_u_ys, u))

    # ---------- Поступь: таблица финального прогресса ----------
    def _build_progress_table(self):
        speed_mods = self._mods_for("speed")
        strides = [m for m in speed_mods if m.type == "stride"]
        if not strides:
            self._prog_active = False
            self._prog_xs = []; self._prog_ys = []
            return
        additive = [m for m in speed_mods if m.type != "stride"]
        n = PROG_SAMPLES
        ts = [i / n for i in range(n + 1)]
        bases = [self.speed_sampler.value_at(t) for t in ts]
        cur = [bases[i] + self._speed_mod_adjust(ts[i], bases[i], additive)
               for i in range(n + 1)]
        for smod in strides:
            strength = clamp01(smod.amplitude)
            mods_only = (smod.mode == "mods_only")
            # разрешение "проседать" настолько, насколько проседает сама база
            allow = [0.0] * (n + 1)
            if mods_only:
                peak = -1e18
                for i in range(n + 1):
                    if bases[i] > peak:
                        peak = bases[i]
                    allow[i] = peak - bases[i]
            targets = [0.0] * (n + 1)
            out_peak = cur[0]
            targets[0] = cur[0]
            for i in range(1, n + 1):
                flr = out_peak - allow[i]
                tg = cur[i] if cur[i] > flr else flr
                if tg > out_peak:
                    out_peak = tg
                targets[i] = tg
            if not mods_only:
                # режим "всё": срезать за пределами 0..1
                targets = [clamp01(x) for x in targets]
            coup = smod.amp_coupling
            for i in range(n + 1):
                s = clamp01(strength * speed_multiplier(coup, self.velocity_at_t(ts[i])))
                cur[i] = lerp(cur[i], targets[i], s)
        self._prog_xs = ts
        self._prog_ys = cur
        self._prog_active = True

    def progress_at(self, t: float) -> float:
        """Финальный прогресс u(t): база + скоростные моды + Поступь."""
        t = clamp01(t)
        if self.anim is None:
            return 0.0
        # Концы закреплены (как в AHK): старт строго в A, финиш строго в B,
        # что бы ни делали модификаторы и форма кривой скорости.
        if t <= 0.0:
            return 0.0
        if t >= 1.0:
            return 1.0
        if self._prog_active:
            return _interp_table(self._prog_xs, self._prog_ys, t)
        base = self.speed_sampler.value_at(t)
        return base + self._speed_mod_adjust(t, base, self._mods_for("speed"))

    # ---------- тайминг и индексы (синхронно с AHK-проигрывателем) ----------
    def set_timing(self, duration_ms=None, fps=None):
        if duration_ms is not None:
            self.duration_ms = max(1, int(duration_ms))
        if fps is not None and fps >= 1:
            self.fps = float(fps)

    def _tremor_freq(self, sc: float) -> float:
        """Частота Тремора (периодов на весь путь). Не выше ~0.4 периода на кадр,
        иначе по кадрам получается алиасинг (AHK: velTable.maxCycles)."""
        f = 8 + 30 * sc
        frames = max(2, int(math.floor(self.duration_ms / (1000.0 / max(1.0, self.fps)) + 0.5)))
        return min(f, max(2.0, frames * 0.4))

    def _rebuild_mod_index(self):
        """m.idx как в AHK: позиция среди ВКЛЮЧЁННЫХ модификаторов в порядке файла (с 1).
        Сид не зависит от фильтрации по кривой и от наличия «Поступи»."""
        self._mod_idx = {}
        if self.anim is None:
            return
        k = 0
        for m in self.anim.modifiers:
            if not m.enabled:
                continue
            k += 1
            self._mod_idx[id(m)] = k

    # ---------- seed ----------
    def reroll_seed(self):
        self.seed = (int(time.time() * 1000) + random.randint(0, 999)) & 0x7FFFFFFF
        self.rebuild()

    def _mod_seed(self, m: Modifier, idx: int) -> int:
        base = m.seed_value if m.seed_mode == "fixed" else self.seed
        type_idx = MODIFIER_TYPES.index(m.type) if m.type in MODIFIER_TYPES else 0
        file_idx = self._mod_idx.get(id(m), idx + 1)
        return (int(base) + file_idx * 7919 + type_idx * 104729) % 0x7FFFFFFF

    def _mods_for(self, target: str) -> List[Modifier]:
        if self.anim is None:
            return []
        return [m for m in self.anim.modifiers if m.enabled and m.target == target]

    # ---------- путевые модификаторы ----------
    def _path_mod_offsets(self, u: float, path_mods: List[Modifier]) -> Tuple[float, float, float]:
        """Возвращает (perp, along, extra_px).

        perp/along — доли eff_perp/eff_along (как раньше);
        extra_px — абсолютное смещение вдоль пути в пикселях (Инерция).
        Все параметры модулируются скоростью курсора через *_coupling.
        """
        perp = 0.0
        along = 0.0
        extra_px = 0.0
        u = clamp01(u)
        w = endpoint_window(u)
        v = self.velocity_at_u(u)
        screen_diag = math.hypot(self.screen_w, self.screen_h)
        for idx, m in enumerate(path_mods):
            ms = self._mod_seed(m, idx)
            ms2 = ms + ALONG_SEED_SHIFT
            sc = max(0.01, m.scale * speed_multiplier(m.scale_coupling, v))
            amp = m.amplitude * speed_multiplier(m.amp_coupling, v)
            amp_al = m.amplitude_along * speed_multiplier(m.along_coupling, v)
            sm = clamp01(clamp01(m.smoothness) * speed_multiplier(m.smooth_coupling, v))
            if m.type == "noise":
                perp += amp * 0.5 * value_noise(ms, u * (2 + 6 * sc), sm) * w
                along += amp_al * 0.5 * value_noise(ms2, u * (2 + 6 * sc), sm) * w
            elif m.type == "tremor":
                freq = self._tremor_freq(sc)
                phase = hash01(ms, 0) * math.pi
                sine_val = math.sin(2 * math.pi * u * freq + phase)
                noise_val = value_noise(ms + 31337, u * freq * 0.5, 0.0)
                shape = lerp(noise_val, sine_val, sm)
                perp += amp * 0.12 * shape * w
                phase2 = hash01(ms2, 0) * math.pi
                sine_val2 = math.sin(2 * math.pi * u * freq + phase2)
                noise_val2 = value_noise(ms2 + 31337, u * freq * 0.5, 0.0)
                shape2 = lerp(noise_val2, sine_val2, sm)
                along += amp_al * 0.12 * shape2 * w
            elif m.type == "jerk":
                n = max(1, int(math.floor(sc * 3 + 0.5)))
                width = lerp(0.02, 0.08, sm)
                for j in range(n):
                    pj = 0.1 + 0.8 * (hash01(ms, j * 2 + 1) * 0.5 + 0.5)
                    sg = 1 if hash01(ms, j * 2 + 2) >= 0 else -1
                    perp += sg * amp * 0.36 * math.exp(-(((u - pj) / width) ** 2)) * w
                    pj2 = 0.1 + 0.8 * (hash01(ms2, j * 2 + 1) * 0.5 + 0.5)
                    sg2 = 1 if hash01(ms2, j * 2 + 2) >= 0 else -1
                    along += sg2 * amp_al * 0.36 * math.exp(-(((u - pj2) / width) ** 2)) * w
            elif m.type == "drift":
                direction = 1 if hash01(ms, 3) >= 0 else -1
                exponent = lerp(3.0, 1.0, sm)
                shape = math.sin(math.pi * u) ** exponent
                perp += direction * amp * 1.0 * shape * w
                direction2 = 1 if hash01(ms2, 3) >= 0 else -1
                along += direction2 * amp_al * 1.0 * shape * w
            elif m.type == "overshoot":
                ww = min(0.9, max(0.05, 0.3 * sc))
                if u > 1 - ww:
                    phase = (u - (1 - ww)) / ww
                    smooth_shape = math.sin(math.pi * phase)
                    decay = math.exp(-4.0 * phase)
                    osc_shape = math.sin(2 * math.pi * phase * 2.0) * decay
                    shape = lerp(osc_shape, smooth_shape, sm)
                    along += amp * 0.6 * shape
                    perp += amp_al * 0.36 * shape
            elif m.type == "inertia":
                # Инерционный перескок точки назначения: чем выше скорость,
                # тем дальше пролёт мимо B. Отклонение — % от диагонали экрана.
                ww = min(0.9, max(0.05, 0.3 * sc))
                if u > 1 - ww:
                    phase = (u - (1 - ww)) / ww
                    exponent = lerp(3.0, 1.0, sm)
                    env = math.sin(math.pi * phase) ** exponent
                    # скорость подхода (на входе в окно), а не локальная у самой точки B,
                    # где кривая скорости почти всегда уже затухла (как в AHK)
                    v_app = self.velocity_at_u(1 - ww)
                    dev_pct = m.pct_min + (m.pct_max - m.pct_min) * clamp01(v_app)
                    dev_px = clamp(dev_pct, 0.0, 100.0) / 100.0 * screen_diag
                    extra_px += dev_px * env
        return perp, along, extra_px

    # ---------- скоростные модификаторы ----------
    def _speed_mod_adjust(self, t: float, base_p: float, speed_mods: List[Modifier]) -> float:
        adj = 0.0
        w = endpoint_window(t)
        v = self.velocity_at_t(clamp01(t))
        for idx, m in enumerate(speed_mods):
            if m.type == "stride":
                continue  # Поступь — постпроцесс, не аддитивная добавка
            ms = self._mod_seed(m, idx)
            sc = max(0.01, m.scale * speed_multiplier(m.scale_coupling, v))
            amp = m.amplitude * speed_multiplier(m.amp_coupling, v)
            sm = clamp01(clamp01(m.smoothness) * speed_multiplier(m.smooth_coupling, v))
            if m.type == "hesitation":
                ph = 0.3 + 0.4 * (hash01(ms, 5) * 0.5 + 0.5)
                width = lerp(0.04, 0.3, sm)
                adj -= amp * 0.4 * math.exp(-(((base_p - ph) / width) ** 2)) * w
            elif m.type == "noise":
                adj += amp * 0.08 * value_noise(ms, t * (2 + 6 * sc), sm) * w
            elif m.type == "jerk":
                n = max(1, int(math.floor(sc * 3 + 0.5)))
                width = lerp(0.02, 0.08, sm)
                for j in range(n):
                    pj = 0.1 + 0.8 * (hash01(ms, j * 2 + 1) * 0.5 + 0.5)
                    sg = 1 if hash01(ms, j * 2 + 2) >= 0 else -1
                    adj += sg * amp * 0.06 * math.exp(-(((t - pj) / width) ** 2)) * w
            elif m.type == "tremor":
                freq = self._tremor_freq(sc)
                phase = hash01(ms, 0) * math.pi
                sine_val = math.sin(2 * math.pi * t * freq + phase)
                noise_val = value_noise(ms + 31337, t * freq * 0.5, 0.0)
                shape = lerp(noise_val, sine_val, sm)
                adj += amp * 0.02 * shape * w
            elif m.type == "drift":
                exponent = lerp(3.0, 1.0, sm)
                shape = math.sin(math.pi * t) ** exponent
                adj += amp * 0.1 * shape * w
            elif m.type == "overshoot":
                ww = min(0.9, max(0.05, 0.3 * sc))
                if t > 1 - ww:
                    phase = (t - (1 - ww)) / ww
                    smooth_shape = math.sin(math.pi * phase)
                    decay = math.exp(-4.0 * phase)
                    osc_shape = math.sin(2 * math.pi * phase * 2.0) * decay
                    shape = lerp(osc_shape, smooth_shape, sm)
                    adj += amp * 0.25 * shape
        return adj

    # ---------- позиция ----------
    def pos(self, t: float, ax, ay, bx, by) -> Tuple[float, float]:
        dx = bx - ax
        dy = by - ay
        D = math.hypot(dx, dy)
        if D < 1e-6:
            return (ax, ay)
        u = self.progress_at(clamp01(t))
        along_frac, perp_frac = self.path_parametric.point_at(u)
        perp_mod, along_mod, extra_px = self._path_mod_offsets(clamp01(u), self._mods_for("path"))
        ux = dx / D
        uy = dy / D
        px = uy
        py = -ux
        w_perp = clamp01(self.anim.hybrid_weight) if self.anim else 0.0
        w_along = clamp01(self.anim.hybrid_weight_along) if self.anim else 0.0
        if w_perp <= 0:
            eff_perp = D
        else:
            peak = self.peak_disp
            if peak < 1e-6:
                fixed_eff_perp = self.anim.fixed_deviation if self.anim else 0
            else:
                fixed_eff_perp = (self.anim.fixed_deviation / peak) if self.anim else 0
            eff_perp = lerp(D, fixed_eff_perp, w_perp)
        if w_along <= 0:
            eff_along = D
        else:
            peak_a = self.peak_along_disp
            if peak_a < 1e-6:
                fixed_eff_along = self.anim.fixed_deviation_along if self.anim else 0
            else:
                fixed_eff_along = (self.anim.fixed_deviation_along / peak_a) if self.anim else 0
            eff_along = lerp(D, fixed_eff_along, w_along)
        perp_pos = (perp_frac + perp_mod) * eff_perp
        along_pos = (u * D + (along_frac - u) * eff_along
                     + along_mod * eff_along + extra_px)
        if w_perp > 0 and self.peak_disp < 1e-6 and self.anim:
            perp_pos += w_perp * self.anim.fixed_deviation * math.sin(math.pi * clamp01(u))
        return (ax + ux * along_pos + px * perp_pos,
                ay + uy * along_pos + py * perp_pos)

    # ---------- оверлей для канваса ----------
    def overlay_points(self, editing_curve: int, samples: int = 160) -> List[Tuple[float, float]]:
        pts = []
        if self.anim is None:
            return pts
        if editing_curve == 0:
            mods = self._mods_for("path")
            ref = max(self.ref_distance, 1e-6)
            for i in range(samples + 1):
                u = i / samples
                x, y = self.path_parametric.point_at(u)
                perp, along, extra_px = self._path_mod_offsets(u, mods)
                pts.append((x + along + extra_px / ref, y + perp))
            return pts
        else:
            # финальный прогресс (включая Поступь) — эффект видно глазами
            for i in range(samples + 1):
                t = i / samples
                pts.append((t, clamp(self.progress_at(t), -1.0, 2.0)))
            return pts