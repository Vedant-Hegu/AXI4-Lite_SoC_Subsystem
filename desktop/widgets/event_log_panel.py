"""Section G: Live WebSocket Event Log Panel (/ws/events)."""

from __future__ import annotations

import json
import time
from typing import Any

from PySide6.QtCore import Qt
from PySide6.QtWidgets import (
    QFrame,
    QHBoxLayout,
    QLabel,
    QPlainTextEdit,
    QPushButton,
    QSizePolicy,
    QVBoxLayout,
)

EVENT_FILTERS = ("ALL", "AXI", "REGISTER", "GPIO_IRQ", "LIFECYCLE", "ERROR")


def _matches_filter(evt_name: str, filt: str) -> bool:
    if filt == "ALL":
        return True
    if filt == "AXI":
        return evt_name in ("axi_read", "axi_write")
    if filt == "REGISTER":
        return evt_name == "register_changed"
    if filt == "GPIO_IRQ":
        return evt_name in ("gpio_changed", "interrupt_event")
    if filt == "LIFECYCLE":
        return evt_name in (
            "status_snapshot",
            "simulation_started",
            "simulation_stopped",
            "simulation_reset",
        )
    return evt_name in ("error", "timeout")


class LiveEventLogPanel(QFrame):
    """Displays real-time JSON events pushed by FastAPI /ws/events."""

    def __init__(self, max_events: int = 200, parent=None) -> None:
        super().__init__(parent)
        self.setObjectName("SectionCard")
        self._max_events = max_events
        self._events: list[dict[str, Any]] = []
        self._active_filter = "ALL"
        self._ws_state = "connecting"

        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        hdr = QFrame()
        hdr.setObjectName("SectionHeader")
        hdr.setSizePolicy(QSizePolicy.Policy.Preferred, QSizePolicy.Policy.Fixed)
        hdr_lay = QHBoxLayout(hdr)
        hdr_lay.setContentsMargins(12, 8, 12, 8)
        hdr_lay.setSpacing(5)

        t_box = QVBoxLayout()
        t_box.setSpacing(1)
        self.title_label = QLabel("Live Event Log (/ws/events, 0)")
        self.title_label.setObjectName("PanelTitle")
        self.sub_label = QLabel("Stream status: connecting")
        self.sub_label.setObjectName("PanelSubtitle")
        t_box.addWidget(self.title_label)
        t_box.addWidget(self.sub_label)
        hdr_lay.addLayout(t_box, stretch=1)

        self.clear_btn = QPushButton("Clear")
        self.clear_btn.setEnabled(False)
        self.clear_btn.clicked.connect(self.clear)
        hdr_lay.addWidget(self.clear_btn)
        outer.addWidget(hdr)

        body = QVBoxLayout()
        body.setContentsMargins(12, 10, 12, 12)
        body.setSpacing(8)

        filter_row = QHBoxLayout()
        filter_row.setSpacing(4)
        self.filter_buttons: dict[str, QPushButton] = {}
        for f in EVENT_FILTERS:
            btn = QPushButton(f)
            btn.setObjectName("ToggleTabBtn")
            btn.setCheckable(True)
            btn.setChecked(f == "ALL")
            btn.clicked.connect(lambda _chk, name=f: self._set_filter(name))
            self.filter_buttons[f] = btn
            filter_row.addWidget(btn)
        filter_row.addStretch(1)
        body.addLayout(filter_row)

        self.log_view = QPlainTextEdit()
        self.log_view.setReadOnly(True)
        self.log_view.setMinimumHeight(210)
        self.log_view.setPlaceholderText("Waiting for WebSocket events from /ws/events...")
        body.addWidget(self.log_view, stretch=1)
        outer.addLayout(body, stretch=1)

    def set_ws_state(self, state: str) -> None:
        self._ws_state = state
        self.sub_label.setText(f"Stream status: {state}")

    def append_event(self, payload: dict[str, Any]) -> None:
        entry = {
            "wall_time": time.strftime("%H:%M:%S"),
            "event": str(payload.get("event", "unknown")),
            "sim_time_ns": payload.get("sim_time_ns"),
            "data": payload.get("data", {}),
        }
        self._events.insert(0, entry)
        if len(self._events) > self._max_events:
            self._events = self._events[: self._max_events]
        self._render()

    def clear(self) -> None:
        self._events.clear()
        self._render()

    def event_count(self) -> int:
        return len(self._events)

    def _set_filter(self, filt: str) -> None:
        self._active_filter = filt
        for key, btn in self.filter_buttons.items():
            btn.setChecked(key == filt)
        self._render()

    def _render(self) -> None:
        filtered = [e for e in self._events if _matches_filter(e["event"], self._active_filter)]
        self.title_label.setText(f"Live Event Log (/ws/events, {len(filtered)})")
        self.clear_btn.setEnabled(len(self._events) > 0)

        lines: list[str] = []
        for evt in filtered:
            ns = f"@{evt['sim_time_ns']}ns " if evt.get("sim_time_ns") is not None else ""
            lines.append(
                f"[{evt['wall_time']}] {evt['event']:<18} {ns}{json.dumps(evt['data'], separators=(',', ':'))}"
            )
        self.log_view.setPlainText("\n".join(lines))
        self.log_view.verticalScrollBar().setValue(0)
