# -*- coding: utf-8 -*-
"""Сервисы: файлы, настройки, UDP, миниатюры."""
import json, re, sys, math
from pathlib import Path
from typing import Optional, List, Dict
from PyQt6.QtGui import QPixmap, QPainter, QPainterPath, QPen, QColor, QFont, QFontMetrics
from PyQt6.QtCore import QPointF, QRectF, Qt
from .models import AnimationFile, evaluate_curve
from .utils import clamp01

# ---------- настройки ----------
class EditorPrefs:
    def __init__(self, path: Path):
        self.path = path; self.data: Dict = {}; self.load()

    def load(self):
        try:
            if self.path.exists(): self.data = json.loads(self.path.read_text(encoding="utf-8"))
        except Exception: self.data = {}

    def save(self):
        try: self.path.write_text(json.dumps(self.data, ensure_ascii=False, indent=2), encoding="utf-8")
        except Exception: pass

    def get(self, key, default): return self.data.get(key, default)
    def set(self, key, value): self.data[key] = value

# ---------- ini ----------
def read_ini_value(ini_path: Path, section: str, key: str, default: str = "") -> str:
    if not ini_path.exists(): return default
    try: text = ini_path.read_text(encoding="utf-8-sig")
    except Exception: return default
    in_section = False
    for line in text.splitlines():
        stripped = line.strip()
        if re.match(r"^\[.*\]$", stripped):
            in_section = (stripped[1:-1].strip().lower() == section.lower()); continue
        if in_section and "=" in stripped and not stripped.startswith(";"):
            k, v = stripped.split("=", 1)
            if k.strip().lower() == key.lower(): return v.strip()
    return default

def find_settings_ini() -> Path:
    if len(sys.argv) > 1: return Path(sys.argv[1]).resolve()
    script_dir = Path(__file__).resolve().parent.parent
    for c in [script_dir / "settings.ini", script_dir.parent / "settings.ini"]:
        if c.exists(): return c
    return script_dir / "settings.ini"

def get_anim_folder(ini_path: Path, prefs: EditorPrefs) -> Path:
    custom = prefs.get("anim_folder_path", "")
    if custom:
        p = Path(custom)
        if p.is_absolute(): return p
    raw = read_ini_value(ini_path, "Settings", "AnimFolder", "Animations")
    if not raw: raw = "Animations"
    p = Path(raw)
    return p if p.is_absolute() else ini_path.parent / raw

# ---------- файлы анимаций ----------
def load_animation(path: Path) -> Optional[AnimationFile]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return AnimationFile.from_dict(data, path)
    except Exception: return None

def save_animation(anim: AnimationFile, path: Path):
    path.parent.mkdir(parents=True, exist_ok=True)
    anim.file_path = path
    path.write_text(json.dumps(anim.to_dict(), ensure_ascii=False, indent=2), encoding="utf-8")

def scan_anim_files(root: Path) -> List[Path]:
    if not root.exists(): return []
    results = []
    for p in sorted(root.rglob("*.anim"), key=lambda x: str(x).lower()):
        if p.stem.startswith("_udp_"): continue
        results.append(p)
    return results

def cleanup_udp_temp_files(folder: Path):
    if not folder.exists(): return
    for p in folder.rglob("_udp_*.anim"):
        try: p.unlink()
        except Exception: pass

def validate_anim_name(name: str, anim_folder: Path, exclude_path: Optional[Path] = None) -> Optional[str]:
    name = name.strip()
    if not name: return "name_empty"
    invalid_chars = set('\\/:*?"<>|')
    if any(c in invalid_chars for c in name): return "name_invalid"
    for p in scan_anim_files(anim_folder):
        if exclude_path and p == exclude_path: continue
        if p.stem.lower() == name.lower(): return "name_exists"
    return None

# ---------- миниатюры ----------
def create_thumbnail(anim: AnimationFile, size: int = 240, with_name: bool = False) -> QPixmap:
    pm = QPixmap(size, size); pm.fill(QColor("#1B1C1E"))
    painter = QPainter(pm); painter.setRenderHint(QPainter.RenderHint.Antialiasing)
    m = 14; inner = size - 2 * m
    path_pts = evaluate_curve(anim.path_curve, 40) if (anim.path_curve.points and anim.path_curve.visible) else []
    speed_pts = evaluate_curve(anim.speed_curve, 40) if (anim.speed_curve.points and anim.speed_curve.visible) else []
    all_pts = path_pts + speed_pts
    if all_pts:
        xs = [p[0] for p in all_pts]; ys = [p[1] for p in all_pts]
        minx, maxx = min(xs), max(xs)
        miny, maxy = min(ys), max(ys)
        if maxx - minx < 1e-6: maxx = minx + 1.0
        if maxy - miny < 1e-6: maxy = miny + 1.0
        def to_px(x, y):
            nx = (x - minx) / (maxx - minx)
            ny = (y - miny) / (maxy - miny)
            return QPointF(m + nx * inner, m + (1 - ny) * inner)
        if path_pts:
            path = QPainterPath(); path.moveTo(to_px(*path_pts[0]))
            for px, py in path_pts[1:]: path.lineTo(to_px(px, py))
            painter.setPen(QPen(QColor("#4488FF"), 3)); painter.drawPath(path)
        if speed_pts:
            path = QPainterPath(); path.moveTo(to_px(*speed_pts[0]))
            for px, py in speed_pts[1:]: path.lineTo(to_px(px, py))
            painter.setPen(QPen(QColor("#FF4444"), 3)); painter.drawPath(path)
    if with_name:
        painter.setPen(QPen(QColor("#DADCE0"), 1))
        font = QFont("Segoe UI", max(9, size // 18)); font.setBold(True)
        painter.setFont(font)
        name = anim.name or "anim"
        fm = QFontMetrics(font)
        elided = fm.elidedText(name, Qt.TextElideMode.ElideRight, size - 8)
        painter.drawText(QRectF(4, size - fm.height() - 4, size - 8, fm.height()),
                         Qt.AlignmentFlag.AlignHCenter | Qt.AlignmentFlag.AlignVCenter, elided)
    painter.end(); return pm