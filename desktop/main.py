"""Entrypoint for launching the AXI4-Lite SoC Explorer PySide6 Desktop Application."""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

from PySide6.QtWidgets import QApplication

# Ensure project root is importable when invoked as `python desktop/main.py`
_ROOT = str(Path(__file__).resolve().parent.parent)
if _ROOT not in sys.path:
    sys.path.insert(0, _ROOT)

from desktop.main_window import ExplorerMainWindow
from desktop.theme import DARK_STYLESHEET


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="AXI4-Lite SoC Explorer Desktop Application")
    parser.add_argument(
        "--backend-url",
        default=os.environ.get("AXI_EXPLORER_BACKEND_URL", "http://127.0.0.1:8000"),
        help="FastAPI backend base URL (default: http://127.0.0.1:8000)",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    app = QApplication(sys.argv if argv is None else ["axi4-lite-explorer", *argv])
    app.setApplicationName("AXI4-Lite SoC Explorer")
    app.setStyleSheet(DARK_STYLESHEET)

    window = ExplorerMainWindow(base_url=args.backend_url)
    window.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
