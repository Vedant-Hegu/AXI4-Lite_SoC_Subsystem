"""Dark engineering QSS theme and shared visual constants."""

from __future__ import annotations

MONO_FAMILY = "'JetBrains Mono', 'Cascadia Code', 'Consolas', monospace"
SANS_FAMILY = "'Segoe UI', 'Inter', Arial, sans-serif"

DARK_STYLESHEET = f"""
QMainWindow, QWidget {{
    background-color: #0b111b;
    color: #e6edf7;
    font-family: {SANS_FAMILY};
    font-size: 12px;
}}

QScrollArea {{
    border: none;
    background-color: #0b111b;
}}

QFrame#ControlBar {{
    background-color: #111a29;
    border: 1px solid #324663;
    border-radius: 10px;
}}

QFrame#SectionCard {{
    background-color: #111927;
    border: 1px solid #243247;
    border-radius: 10px;
}}

QFrame#SectionHeader {{
    background-color: #152032;
    border-top-left-radius: 9px;
    border-top-right-radius: 9px;
    border-bottom: 1px solid #243247;
}}

QFrame#SubCard {{
    background-color: #0d1522;
    border: 1px solid #243247;
    border-radius: 8px;
}}

QFrame#ErrorBanner {{
    background-color: rgba(239, 68, 68, 0.16);
    border: 1px solid rgba(239, 68, 68, 0.55);
    border-radius: 7px;
}}

QLabel#PanelTitle {{
    font-size: 13px;
    font-weight: 600;
    color: #e6edf7;
    background: transparent;
}}

QLabel#PanelSubtitle {{
    font-size: 11px;
    color: #7c90ac;
    background: transparent;
}}

QLabel#MetricLabel {{
    font-size: 10px;
    font-weight: 600;
    color: #6f839f;
    text-transform: uppercase;
    background: transparent;
}}

QLabel#MetricValue {{
    font-family: {MONO_FAMILY};
    font-size: 12px;
    font-weight: 600;
    color: #e6edf7;
    background: transparent;
}}

QLabel#MonoValue {{
    font-family: {MONO_FAMILY};
    font-size: 12px;
    color: #e6edf7;
    background: transparent;
}}

QLineEdit, QSpinBox, QComboBox {{
    background-color: #0d1522;
    border: 1px solid #2a3b55;
    border-radius: 6px;
    padding: 5px 8px;
    color: #e6edf7;
    selection-background-color: #0284c7;
}}

QLineEdit:focus, QSpinBox:focus, QComboBox:focus {{
    border: 1px solid #38bdf8;
}}

QLineEdit:disabled, QSpinBox:disabled, QComboBox:disabled {{
    color: #687b96;
    background-color: #0a101a;
}}

QComboBox QAbstractItemView {{
    background-color: #111927;
    color: #e6edf7;
    border: 1px solid #324663;
    selection-background-color: #0284c7;
}}

QPushButton {{
    background-color: #172233;
    border: 1px solid #324663;
    border-radius: 6px;
    padding: 6px 11px;
    color: #e6edf7;
    font-weight: 500;
}}

QPushButton:hover:enabled {{
    background-color: #203048;
    border-color: #4b678f;
}}

QPushButton:pressed:enabled {{
    background-color: #142030;
}}

QPushButton:disabled {{
    color: #5e708b;
    background-color: #101724;
    border-color: #1e2a3c;
}}

QPushButton#PrimaryBtn {{
    background-color: #0284c7;
    border: 1px solid #38bdf8;
    color: #ffffff;
    font-weight: 600;
}}

QPushButton#PrimaryBtn:hover:enabled {{
    background-color: #0369a1;
}}

QPushButton#PrimaryBtn:disabled {{
    background-color: #102a3c;
    border-color: #1d445d;
    color: #6e8a9c;
}}

QPushButton#StartBtn {{
    background-color: rgba(16, 185, 129, 0.20);
    border: 1px solid rgba(16, 185, 129, 0.55);
    color: #6ee7b7;
    font-weight: 600;
}}

QPushButton#StartBtn:hover:enabled {{
    background-color: rgba(16, 185, 129, 0.30);
}}

QPushButton#StopBtn {{
    background-color: rgba(239, 68, 68, 0.18);
    border: 1px solid rgba(239, 68, 68, 0.50);
    color: #fca5a5;
    font-weight: 600;
}}

QPushButton#StopBtn:hover:enabled {{
    background-color: rgba(239, 68, 68, 0.28);
}}

QPushButton#ToggleTabBtn {{
    background-color: #0d1522;
    border: 1px solid #243247;
    color: #98a9c0;
    padding: 4px 8px;
    font-size: 11px;
}}

QPushButton#ToggleTabBtn:checked {{
    background-color: #0284c7;
    border-color: #38bdf8;
    color: #ffffff;
    font-weight: 600;
}}

QPushButton#StrobeBtn {{
    font-family: {MONO_FAMILY};
    font-size: 11px;
    padding: 5px 6px;
    background-color: #0d1522;
    border: 1px solid #243247;
    color: #8395b0;
}}

QPushButton#StrobeBtn:checked {{
    background-color: rgba(56, 189, 248, 0.18);
    border: 1px solid #38bdf8;
    color: #7dd3fc;
    font-weight: 600;
}}

QPushButton#PinBtn {{
    font-family: {MONO_FAMILY};
    font-size: 9px;
    padding: 1px 0px;
    min-width: 15px;
    max-width: 20px;
    min-height: 20px;
    background-color: #111927;
    border: 1px solid #243247;
    color: #7084a0;
    border-radius: 3px;
}}

QPushButton#PinBtn:checked {{
    background-color: rgba(16, 185, 129, 0.24);
    border: 1px solid #10b981;
    color: #6ee7b7;
    font-weight: 700;
}}

QCheckBox {{
    spacing: 6px;
    color: #c5d2e4;
    background: transparent;
}}

QTableWidget {{
    background-color: #0d1522;
    alternate-background-color: #101a2a;
    gridline-color: #1d2a3d;
    border: 1px solid #243247;
    border-radius: 6px;
    color: #e6edf7;
    selection-background-color: rgba(56, 189, 248, 0.18);
}}

QHeaderView::section {{
    background-color: #141f30;
    color: #98a9c0;
    padding: 6px 8px;
    border: none;
    border-right: 1px solid #1f2e43;
    border-bottom: 1px solid #324663;
    font-weight: 600;
    font-size: 11px;
}}

QPlainTextEdit {{
    background-color: #0d1522;
    border: 1px solid #243247;
    border-radius: 6px;
    color: #cbd5e1;
    font-family: {MONO_FAMILY};
    font-size: 11px;
}}

QScrollBar:vertical {{
    background: #0d1522;
    width: 10px;
    margin: 0px;
}}

QScrollBar::handle:vertical {{
    background: #2b3c56;
    min-height: 24px;
    border-radius: 5px;
}}

QScrollBar::add-line:vertical, QScrollBar::sub-line:vertical {{
    height: 0px;
}}
"""


def badge_stylesheet(tone: str) -> str:
    """Return compact pill badge QSS for tones: neutral, ok, warn, err, accent."""
    styles = {
        "ok": "color: #34d399; background-color: rgba(16, 185, 129, 0.16); border: 1px solid rgba(16, 185, 129, 0.42);",
        "warn": "color: #fbbf24; background-color: rgba(245, 158, 11, 0.16); border: 1px solid rgba(245, 158, 11, 0.42);",
        "err": "color: #f87171; background-color: rgba(239, 68, 68, 0.16); border: 1px solid rgba(239, 68, 68, 0.45);",
        "accent": "color: #38bdf8; background-color: rgba(56, 189, 248, 0.16); border: 1px solid rgba(56, 189, 248, 0.42);",
        "neutral": "color: #98a9c0; background-color: #172233; border: 1px solid #2a3b55;",
    }
    base = styles.get(tone, styles["neutral"])
    return f"QLabel {{ {base} border-radius: 11px; padding: 3px 9px; font-size: 11px; font-weight: 600; }}"
