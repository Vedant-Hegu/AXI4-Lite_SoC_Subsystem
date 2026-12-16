"""Section A: Simulation Control & Connection Status Header Bar."""

from __future__ import annotations

from typing import Any

from PySide6.QtCore import Signal
from PySide6.QtWidgets import (
    QFrame,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QPushButton,
    QSpinBox,
    QVBoxLayout,
)

from desktop.formatters import format_sim_time
from desktop.theme import badge_stylesheet


class SimulationControlBar(QFrame):
    """Top control bar for simulation lifecycle, status metrics, backend URL, and errors."""

    start_clicked = Signal()
    stop_clicked = Signal()
    reset_clicked = Signal(int)
    step_clicked = Signal(int)
    refresh_clicked = Signal()
    reconnect_ws_clicked = Signal()
    backend_url_changed = Signal(str)

    def __init__(self, initial_base_url: str = "http://127.0.0.1:8000", parent=None) -> None:
        super().__init__(parent)
        self.setObjectName("ControlBar")

        root = QVBoxLayout(self)
        root.setContentsMargins(14, 12, 14, 12)
        root.setSpacing(10)

        # Top row: Brand + Status Badges
        top_row = QHBoxLayout()
        top_row.setSpacing(10)

        brand_box = QVBoxLayout()
        brand_box.setSpacing(1)
        title = QLabel("AXI4-Lite SoC Explorer")
        title.setStyleSheet("font-size: 16px; font-weight: 700; color: #e6edf7; background: transparent;")
        subtitle = QLabel("PySide6 Desktop Client -> FastAPI + Persistent Cocotb/Icarus Verilog (axi4_lite_soc_top)")
        subtitle.setObjectName("PanelSubtitle")
        brand_box.addWidget(title)
        brand_box.addWidget(subtitle)
        top_row.addLayout(brand_box, stretch=1)

        self.api_badge = QLabel("API: Connecting")
        self.api_badge.setStyleSheet(badge_stylesheet("warn"))
        self.ws_badge = QLabel("WS: connecting")
        self.ws_badge.setStyleSheet(badge_stylesheet("warn"))
        self.reconnect_ws_btn = QPushButton("Reconnect WS")
        self.reconnect_ws_btn.clicked.connect(self.reconnect_ws_clicked.emit)
        self.reconnect_ws_btn.hide()

        self.sim_badge = QLabel("SIM: STOPPED")
        self.sim_badge.setStyleSheet(badge_stylesheet("neutral"))
        self.irq_badge = QLabel("IRQ_OUT: 0")
        self.irq_badge.setStyleSheet(badge_stylesheet("neutral"))
        self.busy_badge = QLabel("Working...")
        self.busy_badge.setStyleSheet(badge_stylesheet("accent"))
        self.busy_badge.hide()

        for w in (
            self.api_badge,
            self.ws_badge,
            self.reconnect_ws_btn,
            self.sim_badge,
            self.irq_badge,
            self.busy_badge,
        ):
            top_row.addWidget(w)

        root.addLayout(top_row)

        # Divider
        div = QFrame()
        div.setFrameShape(QFrame.Shape.HLine)
        div.setStyleSheet("color: #243247;")
        root.addWidget(div)

        # Middle row: Metrics + Backend URL
        mid_row = QHBoxLayout()
        mid_row.setSpacing(18)

        self.pid_val = self._add_metric(mid_row, "Simulator PID", "—")
        self.time_val = self._add_metric(mid_row, "Simulation Time", "0 ns")
        self.txn_val = self._add_metric(mid_row, "AXI Transactions", "0")
        mid_row.addStretch(1)

        url_lbl = QLabel("BACKEND:")
        url_lbl.setObjectName("MetricLabel")
        self.url_input = QLineEdit(initial_base_url)
        self.url_input.setFixedWidth(185)
        self.apply_url_btn = QPushButton("Connect")
        self.apply_url_btn.clicked.connect(lambda: self.backend_url_changed.emit(self.url_input.text()))
        mid_row.addWidget(url_lbl)
        mid_row.addWidget(self.url_input)
        mid_row.addWidget(self.apply_url_btn)
        root.addLayout(mid_row)

        # Bottom row: Simulation Action Controls
        bottom_row = QHBoxLayout()
        bottom_row.setSpacing(8)

        self.start_btn = QPushButton("Start Simulation")
        self.start_btn.setObjectName("StartBtn")
        self.start_btn.clicked.connect(self.start_clicked.emit)

        self.stop_btn = QPushButton("Stop")
        self.stop_btn.setObjectName("StopBtn")
        self.stop_btn.clicked.connect(self.stop_clicked.emit)

        rst_lbl = QLabel("rst:")
        rst_lbl.setObjectName("PanelSubtitle")
        self.reset_spin = QSpinBox()
        self.reset_spin.setRange(1, 1000)
        self.reset_spin.setValue(4)
        self.reset_spin.setFixedWidth(60)
        self.reset_btn = QPushButton("Reset SoC")
        self.reset_btn.clicked.connect(lambda: self.reset_clicked.emit(self.reset_spin.value()))

        step_lbl = QLabel("step:")
        step_lbl.setObjectName("PanelSubtitle")
        self.step_spin = QSpinBox()
        self.step_spin.setRange(1, 100000)
        self.step_spin.setValue(4)
        self.step_spin.setFixedWidth(68)
        self.step_btn = QPushButton("Step")
        self.step_btn.clicked.connect(lambda: self.step_clicked.emit(self.step_spin.value()))

        self.refresh_btn = QPushButton("Refresh State")
        self.refresh_btn.clicked.connect(self.refresh_clicked.emit)

        for w in (
            self.start_btn,
            self.stop_btn,
            rst_lbl,
            self.reset_spin,
            self.reset_btn,
            step_lbl,
            self.step_spin,
            self.step_btn,
        ):
            bottom_row.addWidget(w)
        bottom_row.addStretch(1)
        bottom_row.addWidget(self.refresh_btn)

        root.addLayout(bottom_row)

        # Error Banner
        self.error_banner = QFrame()
        self.error_banner.setObjectName("ErrorBanner")
        err_layout = QHBoxLayout(self.error_banner)
        err_layout.setContentsMargins(10, 6, 10, 6)
        self.error_label = QLabel("")
        self.error_label.setWordWrap(True)
        self.error_label.setStyleSheet("color: #fecaca; background: transparent;")
        self.dismiss_err_btn = QPushButton("Dismiss")
        self.dismiss_err_btn.clicked.connect(self.clear_error)
        err_layout.addWidget(self.error_label, stretch=1)
        err_layout.addWidget(self.dismiss_err_btn)
        self.error_banner.hide()
        root.addWidget(self.error_banner)

        self._sim_state = "STOPPED"
        self._busy = False
        self._backend_ok = False
        self._sync_button_states()

    def _add_metric(self, parent_layout: QHBoxLayout, label_text: str, initial: str) -> QLabel:
        box = QVBoxLayout()
        box.setSpacing(1)
        lbl = QLabel(label_text)
        lbl.setObjectName("MetricLabel")
        val = QLabel(initial)
        val.setObjectName("MetricValue")
        box.addWidget(lbl)
        box.addWidget(val)
        parent_layout.addLayout(box)
        return val

    def set_backend_connected(self, connected: bool) -> None:
        self._backend_ok = connected
        if connected:
            self.api_badge.setText("API: Connected")
            self.api_badge.setStyleSheet(badge_stylesheet("ok"))
        else:
            self.api_badge.setText("API: Disconnected")
            self.api_badge.setStyleSheet(badge_stylesheet("err"))
        self._sync_button_states()

    def set_ws_state(self, state: str) -> None:
        self.ws_badge.setText(f"WS: {state}")
        if state == "connected":
            self.ws_badge.setStyleSheet(badge_stylesheet("ok"))
            self.reconnect_ws_btn.hide()
        elif state in ("connecting", "reconnecting"):
            self.ws_badge.setStyleSheet(badge_stylesheet("warn"))
            self.reconnect_ws_btn.show()
        else:
            self.ws_badge.setStyleSheet(badge_stylesheet("err"))
            self.reconnect_ws_btn.show()

    def set_busy(self, busy: bool, label: str | None = None) -> None:
        self._busy = busy
        if busy and label:
            self.busy_badge.setText(f"Working: {label}...")
            self.busy_badge.show()
        else:
            self.busy_badge.hide()
        self._sync_button_states()

    def update_status(self, status: dict[str, Any] | None) -> None:
        if status is None:
            return
        state = str(status.get("state", "STOPPED"))
        self._sim_state = state
        self.sim_badge.setText(f"SIM: {state}")
        if state == "RUNNING":
            self.sim_badge.setStyleSheet(badge_stylesheet("ok"))
        elif state == "ERROR":
            self.sim_badge.setStyleSheet(badge_stylesheet("err"))
        elif state == "STARTING":
            self.sim_badge.setStyleSheet(badge_stylesheet("warn"))
        else:
            self.sim_badge.setStyleSheet(badge_stylesheet("neutral"))

        pid = status.get("pid")
        self.pid_val.setText(str(pid) if pid is not None else "—")
        self.time_val.setText(format_sim_time(status.get("sim_time_ns")))
        self.txn_val.setText(str(status.get("txn_count", 0)))

        pins = status.get("pins") or {}
        irq_high = int(pins.get("irq_out", 0)) == 1
        if irq_high:
            self.irq_badge.setText("IRQ_OUT: 1 (ASSERTED)")
            self.irq_badge.setStyleSheet(badge_stylesheet("err"))
        else:
            self.irq_badge.setText("IRQ_OUT: 0")
            self.irq_badge.setStyleSheet(badge_stylesheet("neutral"))

        last_err = status.get("last_error")
        if isinstance(last_err, str) and last_err.strip() and not self.error_banner.isVisible():
            self.show_error(last_err)

        self._sync_button_states()

    def show_error(self, text: str) -> None:
        self.error_label.setText(text)
        self.error_banner.show()

    def clear_error(self) -> None:
        self.error_label.setText("")
        self.error_banner.hide()

    def _sync_button_states(self) -> None:
        running = self._sim_state == "RUNNING"
        starting = self._sim_state == "STARTING"
        can_act = self._backend_ok and not self._busy

        self.start_btn.setEnabled(can_act and not running and not starting)
        self.stop_btn.setEnabled(can_act and (running or starting))
        self.reset_btn.setEnabled(can_act and running)
        self.step_btn.setEnabled(can_act and running)
        self.refresh_btn.setEnabled(can_act and running)
        self.apply_url_btn.setEnabled(not self._busy)
