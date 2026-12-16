"""Main QMainWindow orchestrating PySide6 panels, REST QThread workers & WebSocket stream."""

from __future__ import annotations

from typing import Any, Callable

from PySide6.QtCore import Qt, QTimer
from PySide6.QtGui import QCloseEvent
from PySide6.QtWidgets import (
    QGridLayout,
    QMainWindow,
    QScrollArea,
    QVBoxLayout,
    QWidget,
)

from desktop.api_client import (
    ApiWorkerThread,
    SocApiClient,
    WorkerResult,
    build_ws_url,
    normalize_base_url,
)
from desktop.widgets.axi_panel import AxiTransactionPanel
from desktop.widgets.control_bar import SimulationControlBar
from desktop.widgets.counter_panel import CounterInterruptPanel
from desktop.widgets.event_log_panel import LiveEventLogPanel
from desktop.widgets.gpio_panel import GpioPanel
from desktop.widgets.history_panel import TransactionHistoryPanel
from desktop.widgets.register_panel import RegisterExplorerPanel
from desktop.ws_client import WsListenerThread


class ExplorerMainWindow(QMainWindow):
    """Main desktop window for AXI4-Lite SoC Explorer."""

    def __init__(self, base_url: str = "http://127.0.0.1:8000", parent=None) -> None:
        super().__init__(parent)
        self.setWindowTitle("AXI4-Lite SoC Explorer — Desktop")
        self.resize(1460, 920)
        self.setMinimumSize(1024, 680)

        self.api = SocApiClient(base_url=base_url)
        self._busy = False
        self._is_running = False
        self._backend_connected = False
        self._txn_seq = 1

        self._active_worker: ApiWorkerThread | None = None
        self._hb_worker: ApiWorkerThread | None = None
        self._closing = False

        self._build_ui()
        self._connect_signals()

        # Background WebSocket event stream thread
        self.ws_thread = WsListenerThread(build_ws_url(self.api.base_url), parent=self)
        self.ws_thread.state_changed.connect(self._on_ws_state_changed)
        self.ws_thread.event_received.connect(self._on_ws_event)
        self.ws_thread.start()

        # Non-blocking periodic /api/status heartbeat timer
        self.heartbeat_timer = QTimer(self)
        self.heartbeat_timer.setInterval(2500)
        self.heartbeat_timer.timeout.connect(self.poll_heartbeat)
        self.heartbeat_timer.start()

        # Trigger initial status check once Qt event loop starts
        QTimer.singleShot(20, self.poll_heartbeat)

    def _build_ui(self) -> None:
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        container = QWidget()
        root = QVBoxLayout(container)
        root.setContentsMargins(14, 14, 14, 18)
        root.setSpacing(14)

        self.control_bar = SimulationControlBar(initial_base_url=self.api.base_url)
        root.addWidget(self.control_bar)

        # Row 1: AXI Transaction Driver + Register Explorer
        row1 = QGridLayout()
        row1.setSpacing(14)
        self.axi_panel = AxiTransactionPanel()
        self.register_panel = RegisterExplorerPanel()
        row1.addWidget(self.axi_panel, 0, 0)
        row1.addWidget(self.register_panel, 0, 1)
        row1.setColumnStretch(0, 4)
        row1.setColumnStretch(1, 6)
        root.addLayout(row1)

        # Row 2: GPIO + Counter/Interrupt
        row2 = QGridLayout()
        row2.setSpacing(14)
        self.gpio_panel = GpioPanel()
        self.counter_panel = CounterInterruptPanel()
        row2.addWidget(self.gpio_panel, 0, 0)
        row2.addWidget(self.counter_panel, 0, 1)
        row2.setColumnStretch(0, 1)
        row2.setColumnStretch(1, 1)
        root.addLayout(row2)

        # Row 3: Transaction History + Live Event Log
        row3 = QGridLayout()
        row3.setSpacing(14)
        self.history_panel = TransactionHistoryPanel()
        self.event_log_panel = LiveEventLogPanel()
        row3.addWidget(self.history_panel, 0, 0)
        row3.addWidget(self.event_log_panel, 0, 1)
        row3.setColumnStretch(0, 11)
        row3.setColumnStretch(1, 9)
        root.addLayout(row3)

        root.addStretch(1)
        scroll.setWidget(container)
        self.setCentralWidget(scroll)

    def _connect_signals(self) -> None:
        self.control_bar.start_clicked.connect(self.start_simulation)
        self.control_bar.stop_clicked.connect(self.stop_simulation)
        self.control_bar.reset_clicked.connect(self.reset_soc)
        self.control_bar.step_clicked.connect(self.step_cycles)
        self.control_bar.refresh_clicked.connect(self.refresh_all)
        self.control_bar.reconnect_ws_clicked.connect(self._reconnect_ws)
        self.control_bar.backend_url_changed.connect(self.set_backend_url)

        self.axi_panel.execute_read.connect(self.execute_axi_read)
        self.axi_panel.execute_write.connect(self.execute_axi_write)

        self.register_panel.refresh_requested.connect(self.refresh_all)
        self.register_panel.register_selected.connect(self.axi_panel.load_selection)

        self.gpio_panel.apply_inputs.connect(self.apply_gpio_inputs)
        self.gpio_panel.refresh_requested.connect(self.refresh_all)

        self.counter_panel.configure_counter.connect(self.configure_counter)
        self.counter_panel.step_cycles.connect(self.step_cycles)
        self.counter_panel.clear_w1c.connect(self.clear_counter_w1c)
        self.counter_panel.refresh_requested.connect(self.refresh_all)

        self.history_panel.replay_selected.connect(self._on_replay_history)

    # ------------------------------------------------------------------
    # Exclusive Operation Execution (Off-Thread QThread)
    # ------------------------------------------------------------------
    def _set_busy(self, busy: bool, label: str | None = None) -> None:
        self._busy = busy
        self.control_bar.set_busy(busy, label)
        self.axi_panel.set_running_state(self._is_running, busy)
        self.register_panel.set_running_state(self._is_running, busy)
        self.gpio_panel.set_running_state(self._is_running, busy)
        self.counter_panel.set_running_state(self._is_running, busy)

    def _run_exclusive(self, op_name: str, label: str, fn: Callable[[], Any]) -> bool:
        if self._busy or self._closing:
            return False
        self.control_bar.clear_error()
        self._set_busy(True, label)

        worker = ApiWorkerThread(op_name, fn, parent=self)
        self._active_worker = worker
        worker.succeeded.connect(self._on_op_succeeded)
        worker.failed.connect(self._on_op_failed)
        worker.finished.connect(worker.deleteLater)
        worker.start()
        return True

    def _on_op_succeeded(self, res: WorkerResult) -> None:
        self._active_worker = None
        self._set_backend_connected(True)
        payload = res.payload

        if res.op_name == "stop":
            self._apply_status(payload)
            self._clear_live_data()
        elif isinstance(payload, dict):
            if "snapshot" in payload:
                self._apply_snapshot(payload["snapshot"])
            if "record" in payload:
                rec = payload["record"]
                self.axi_panel.show_transaction_result(rec)
                self.history_panel.append_record(rec)
            if "registers" in payload and "snapshot" not in payload:
                self._apply_snapshot(payload)

        self._set_busy(False, None)

    def _on_op_failed(self, _op_name: str, status_code: int, detail: str) -> None:
        self._active_worker = None
        if status_code in (0, 502):
            self._set_backend_connected(False)
            self.control_bar.show_error(detail)
        else:
            prefix = f"HTTP {status_code}: " if status_code > 0 else ""
            self.control_bar.show_error(f"{prefix}{detail}")
        self._set_busy(False, None)

    # ------------------------------------------------------------------
    # Heartbeat Status Polling (Non-blocking QThread)
    # ------------------------------------------------------------------
    def poll_heartbeat(self) -> None:
        if self._closing or self._hb_worker is not None:
            return
        client_snapshot = SocApiClient(base_url=self.api.base_url, timeout_s=2.0)
        worker = ApiWorkerThread("heartbeat", client_snapshot.get_status, parent=self)
        self._hb_worker = worker
        worker.succeeded.connect(self._on_heartbeat_ok)
        worker.failed.connect(self._on_heartbeat_err)
        worker.finished.connect(worker.deleteLater)
        worker.start()

    def _on_heartbeat_ok(self, res: WorkerResult) -> None:
        self._hb_worker = None
        was_connected = self._backend_connected
        self._set_backend_connected(True)
        status = res.payload
        self._apply_status(status)

        if isinstance(status, dict) and status.get("state") == "STOPPED":
            self._clear_live_data()
        elif (
            isinstance(status, dict)
            and status.get("state") == "RUNNING"
            and not was_connected
            and not self._busy
        ):
            self.refresh_all()

    def _on_heartbeat_err(self, _op: str, status_code: int, detail: str) -> None:
        self._hb_worker = None
        if status_code in (0, 502):
            self._set_backend_connected(False)
        else:
            self.control_bar.show_error(f"Status poll HTTP {status_code}: {detail}")

    def _set_backend_connected(self, connected: bool) -> None:
        self._backend_connected = connected
        self.control_bar.set_backend_connected(connected)

    # ------------------------------------------------------------------
    # WebSocket Handlers
    # ------------------------------------------------------------------
    def _on_ws_state_changed(self, state: str) -> None:
        self.control_bar.set_ws_state(state)
        self.event_log_panel.set_ws_state(state)

    def _on_ws_event(self, msg: dict[str, Any]) -> None:
        self.event_log_panel.append_event(msg)
        evt = msg.get("event")
        data = msg.get("data")

        if evt == "status_snapshot" and isinstance(data, dict):
            self._set_backend_connected(True)
            self._apply_status(data)
            if data.get("state") == "RUNNING" and not self._busy and not self.register_panel._all_registers:
                self.refresh_all()
        elif evt == "simulation_stopped":
            self._apply_status({"state": "STOPPED", "pid": None, "sim_time_ns": msg.get("sim_time_ns", 0.0), "txn_count": (data or {}).get("txn_count", 0), "pins": {}})
            self._clear_live_data()
        elif evt in ("error", "timeout") and isinstance(data, dict):
            err_msg = data.get("error")
            if isinstance(err_msg, str):
                self.control_bar.show_error(err_msg)

    def _reconnect_ws(self) -> None:
        self.ws_thread.trigger_reconnect()

    def set_backend_url(self, raw_url: str) -> None:
        norm = normalize_base_url(raw_url)
        self.api = SocApiClient(base_url=norm)
        self.control_bar.url_input.setText(norm)
        self.ws_thread.set_url(build_ws_url(norm))
        self.poll_heartbeat()

    # ------------------------------------------------------------------
    # State Application Helpers
    # ------------------------------------------------------------------
    def _apply_status(self, status: dict[str, Any] | None) -> None:
        if not isinstance(status, dict):
            return
        self._is_running = status.get("state") == "RUNNING"
        self.control_bar.update_status(status)
        self.axi_panel.set_running_state(self._is_running, self._busy)
        self.register_panel.set_running_state(self._is_running, self._busy)
        self.gpio_panel.set_running_state(self._is_running, self._busy)
        self.counter_panel.set_running_state(self._is_running, self._busy)

    def _apply_snapshot(self, snap: dict[str, Any]) -> None:
        status = snap.get("status")
        if isinstance(status, dict):
            self._apply_status(status)
        self.register_panel.set_registers(snap.get("registers", []))
        gpio = snap.get("gpio")
        pins = status.get("pins") if isinstance(status, dict) else None
        self.gpio_panel.update_gpio(gpio, pins)
        irq = snap.get("interrupt")
        irq_pin = int((pins or {}).get("irq_out", 0))
        self.counter_panel.update_interrupt_status(irq, irq_pin=irq_pin)

    def _clear_live_data(self) -> None:
        self.register_panel.set_registers([])
        self.gpio_panel.update_gpio(None, None)
        self.counter_panel.update_interrupt_status(None, irq_pin=0)

    def _build_record(
        self,
        direction: str,
        res: dict[str, Any],
        ready_delay: int = 0,
    ) -> dict[str, Any]:
        seq = self._txn_seq
        self._txn_seq += 1
        return {
            "id": seq,
            "direction": direction,
            "addr": res["addr"],
            "hex_address": res["hex_address"],
            "register": res.get("register"),
            "data": res["data"],
            "hex_data": res["hex_data"],
            "wstrb": res.get("wstrb"),
            "aw_w_skew": res.get("aw_w_skew"),
            "ready_delay": ready_delay,
            "resp": res["bresp"] if direction == "WRITE" else res["rresp"],
            "resp_name": res["bresp_name"] if direction == "WRITE" else res["rresp_name"],
            "cycles": res["cycles"],
            "sim_time_ns": res["sim_time_ns"],
        }

    # ------------------------------------------------------------------
    # Interactive User Operations
    # ------------------------------------------------------------------
    def start_simulation(self) -> None:
        def _task() -> dict[str, Any]:
            self.api.start_simulation()
            return {"snapshot": self.api.fetch_live_snapshot()}

        self._run_exclusive("start", "Starting simulation", _task)

    def stop_simulation(self) -> None:
        self._run_exclusive("stop", "Stopping simulation", self.api.stop_simulation)

    def reset_soc(self, cycles: int = 4) -> None:
        def _task() -> dict[str, Any]:
            self.api.reset_soc(cycles=cycles)
            return {"snapshot": self.api.fetch_live_snapshot()}

        self._run_exclusive("reset", f"Resetting ({cycles} clks)", _task)

    def step_cycles(self, cycles: int = 1) -> None:
        def _task() -> dict[str, Any]:
            self.api.step_cycles(cycles=cycles)
            return {"snapshot": self.api.fetch_live_snapshot()}

        self._run_exclusive("step", f"Stepping {cycles} clks", _task)

    def refresh_all(self) -> None:
        self._run_exclusive("refresh", "Refreshing SoC state", self.api.fetch_live_snapshot)

    def execute_axi_read(self, req: dict[str, Any]) -> None:
        def _task() -> dict[str, Any]:
            res = self.api.axi_read(
                address=req["address"],
                rready_delay=req.get("rready_delay", 0),
                timeout_cycles=req.get("timeout_cycles", 64),
                prot=req.get("prot", 0),
            )
            snap = self.api.fetch_live_snapshot()
            return {
                "record": self._build_record("READ", res, ready_delay=req.get("rready_delay", 0)),
                "snapshot": snap,
            }

        self._run_exclusive("axi_read", "AXI Read", _task)

    def execute_axi_write(self, req: dict[str, Any]) -> None:
        def _task() -> dict[str, Any]:
            res = self.api.axi_write(
                address=req["address"],
                data=req["data"],
                wstrb=req.get("wstrb", 0xF),
                aw_w_skew=req.get("aw_w_skew", 0),
                bready_delay=req.get("bready_delay", 0),
                timeout_cycles=req.get("timeout_cycles", 64),
                prot=req.get("prot", 0),
            )
            snap = self.api.fetch_live_snapshot()
            return {
                "record": self._build_record("WRITE", res, ready_delay=req.get("bready_delay", 0)),
                "snapshot": snap,
            }

        self._run_exclusive("axi_write", "AXI Write", _task)

    def apply_gpio_inputs(self, hex_value: str, settle_cycles: int) -> None:
        def _task() -> dict[str, Any]:
            self.api.set_gpio_inputs(hex_value, settle_cycles=settle_cycles)
            return {"snapshot": self.api.fetch_live_snapshot()}

        self._run_exclusive("gpio_in", "Applying GPIO inputs", _task)

    def configure_counter(self, cfg: dict[str, Any]) -> None:
        def _task() -> dict[str, Any]:
            self.api.configure_counter(
                threshold=cfg["threshold"],
                enable=cfg["enable"],
                auto_reload=cfg["auto_reload"],
                irq_en=cfg["irq_en"],
                soft_rst=cfg["soft_rst"],
            )
            return {"snapshot": self.api.fetch_live_snapshot()}

        self._run_exclusive("counter_cfg", "Configuring counter", _task)

    def clear_counter_w1c(self) -> None:
        def _task() -> dict[str, Any]:
            res = self.api.axi_write(address="0x00000104", data="0x00000002", wstrb=0x1)
            snap = self.api.fetch_live_snapshot()
            return {"record": self._build_record("WRITE", res, ready_delay=0), "snapshot": snap}

        self._run_exclusive("clear_w1c", "Clearing OVF_STICKY (W1C)", _task)

    def _on_replay_history(self, item: dict[str, Any]) -> None:
        self.axi_panel.load_selection(
            address=str(item["hex_address"]),
            data=str(item["hex_data"]),
            mode=str(item["direction"]),
        )

    def closeEvent(self, event: QCloseEvent) -> None:
        self._closing = True
        self.heartbeat_timer.stop()
        self.ws_thread.stop()
        self.ws_thread.wait(2500)
        if self._active_worker is not None:
            self._active_worker.wait(2500)
        if self._hb_worker is not None:
            self._hb_worker.wait(2500)
        super().closeEvent(event)
