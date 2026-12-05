# -*- coding: utf-8 -*-
"""AnimationEditor.py — точка входа редактора кривых анимации курсора."""
import sys
from pathlib import Path
from PyQt6.QtWidgets import QApplication
from PyQt6.QtGui import QPalette, QColor
from PyQt6.QtCore import Qt

from animation_editor.utils import build_style, set_lang
from animation_editor.services import EditorPrefs, find_settings_ini
from animation_editor.main_window import MainWindow


def main():
    QApplication.setHighDpiScaleFactorRoundingPolicy(
        Qt.HighDpiScaleFactorRoundingPolicy.PassThrough)
    app = QApplication(sys.argv)
    app.setStyle("Fusion")
    app.setStyleSheet(build_style(1.0))
    pal = QPalette()
    pal.setColor(QPalette.ColorRole.Window, QColor("#202124"))
    pal.setColor(QPalette.ColorRole.WindowText, QColor("#DADCE0"))
    pal.setColor(QPalette.ColorRole.Base, QColor("#1B1C1E"))
    pal.setColor(QPalette.ColorRole.AlternateBase, QColor("#26272A"))
    pal.setColor(QPalette.ColorRole.Text, QColor("#DADCE0"))
    pal.setColor(QPalette.ColorRole.Button, QColor("#35363A"))
    pal.setColor(QPalette.ColorRole.ButtonText, QColor("#DADCE0"))
    pal.setColor(QPalette.ColorRole.Highlight, QColor("#1A73E8"))
    pal.setColor(QPalette.ColorRole.HighlightedText, QColor("#FFFFFF"))
    app.setPalette(pal)
    ini_path = find_settings_ini()
    prefs = EditorPrefs(Path(__file__).resolve().parent / "editor_prefs.json")
    set_lang(prefs.get("lang", "ru"))
    window = MainWindow(ini_path, prefs)
    window.show_initial()
    sys.exit(app.exec())


if __name__ == "__main__":
    main()