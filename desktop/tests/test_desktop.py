"""Unit and live FastAPI/Cocotb integration tests for the PySide6 Desktop Application."""

from __future__ import annotations

import os
import socket
import threading
import time
from typing import Callable

import pytest
import uvicorn
from PySide6.QtCore import QElapsedTimer
from PySide6.QtWidgets import QApplication

from backend.main import create_app
from backend.soc_controller import AXI4LiteSoCController
from desktop.formatters import format_bin32_grouped, format_hex32, parse_uint32_input
from desktop.main_window import ExplorerMainWindow


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


class LiveUvicornHandle:
    """Runs FastAPI in a background thread inside the test process for GUI client testing."""

    def __init__(self, port: int) -> None:
        self.port = port
        self.ctrl = AXI4LiteSoCController(rpc_timeout_s=5.0)
        self.app = create_app(self.ctrl)
        self.config = uvicorn.Config(self.app, host="127.0.0.1", port=port, log_level="warning")
        self.server = uvicorn.Server(self.config)
        self.thread = threading.Thread(target=self.server.run, daemon=True)

    def start(self) -> None:
        self.thread.start()
        deadline = time.monotonic() + 8.0
        while not self.server.started and time.monotonic() < deadline:
            time.sleep(0.05)
        if not self.server.started:
            raise RuntimeError("Uvicorn test server failed to start in time")

    def stop(self) -> None:
        self.server.should_exit = True
        self.thread.join(timeout=5.0)
        self.ctrl.shutdown_if_running()


def _pump_until(app: QApplication, pred: Callable[[], bool], timeout_ms: int = 12000) -> None:
    timer = QElapsedTimer()
    timer.start()
    while not pred():
        app.processEvents()
        if timer.elapsed() > timeout_ms:
            raise TimeoutError(f"Condition not met within {timeout_ms} ms")
        time.sleep(0.015)


@pytest.fixture(scope="module")
def qt_app():
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    app = QApplication.instance()
    if app is None:
        app = QApplication(["test-desktop"])
    return app


def test_formatters_and_validation():
    assert format_hex32(0xA4100100) == "0xA4100100"
    assert format_hex32(None) == "—"
    assert format_bin32_grouped(0x0000000F) == "0000 0000 0000 0000 0000 0000 0000 1111"

    assert parse_uint32_input("0xCAFE_BABE") == (True, 0xCAFEBABE)
    assert parse_uint32_input("42") == (True, 42)
    assert parse_uint32_input("-5")[0] is False
    assert parse_uint32_input("0x1_0000_0000")[0] is False
    assert parse_uint32_input("invalid")[0] is False


def test_desktop_full_lifecycle_peripherals_ws_reconnect_and_responsiveness(qt_app: QApplication):
    port = _free_port()
    srv = LiveUvicornHandle(port)
    srv.start()
    base_url = f"http://127.0.0.1:{port}"

    win = ExplorerMainWindow(base_url=base_url)
    win.heartbeat_timer.setInterval(400)
    win.show()
    qt_app.processEvents()
    try:
        # 1. Backend connection + WebSocket connection
        _pump_until(
            qt_app,
            lambda: win._backend_connected and "connected" in win.control_bar.ws_badge.text().lower(),
        )
        assert win.control_bar.sim_badge.text() == "SIM: STOPPED"
        assert win.control_bar.start_btn.isEnabled()
        assert not win.axi_panel.exec_btn.isEnabled()

        # 2. Start Simulation & Register Explorer population
        win.control_bar.start_btn.click()
        _pump_until(qt_app, lambda: win._is_running and not win._busy, timeout_ms=20000)
        assert win.control_bar.sim_badge.text() == "SIM: RUNNING"
        assert win.control_bar.pid_val.text().isdigit()
        assert win.register_panel.table.rowCount() == 17
        assert "17/17" in win.register_panel.title_label.text()

        # 3. AXI Write + WSTRB + Skew + Read
        win.axi_panel.set_mode("WRITE")
        win.axi_panel.addr_input.setText("0x00000000")
        win.axi_panel.data_input.setText("0x11223344")
        win.axi_panel.set_wstrb(0xF)
        win.axi_panel.skew_spin.setValue(2)
        win.axi_panel.exec_btn.click()
        _pump_until(qt_app, lambda: not win._busy)
        assert "BRESP: OKAY" in win.axi_panel.res_badge.text()

        # Partial byte write WSTRB = 0x9 -> expected 0xAA2233BB
        win.axi_panel.data_input.setText("0xAA0000BB")
        win.axi_panel.set_wstrb(0x9)
        win.axi_panel.exec_btn.click()
        _pump_until(qt_app, lambda: not win._busy)

        win.axi_panel.set_mode("READ")
        win.axi_panel.delay_spin.setValue(1)
        win.axi_panel.exec_btn.click()
        _pump_until(qt_app, lambda: not win._busy)
        assert "RRESP: OKAY" in win.axi_panel.res_badge.text()
        assert win.axi_panel.res_data_val.text() == "0xAA2233BB"

        # Invalid unmapped read (DECERR) & RO write (SLVERR)
        win.axi_panel.addr_input.setText("0x00000300")
        win.axi_panel.exec_btn.click()
        _pump_until(qt_app, lambda: not win._busy)
        assert "DECERR" in win.axi_panel.res_badge.text()
        assert win.axi_panel.res_data_val.text() == "0xDEADBEEF"

        win.axi_panel.set_mode("WRITE")
        win.axi_panel.addr_input.setText("0x00000110")
        win.axi_panel.data_input.setText("0xDEAD0001")
        win.axi_panel.set_wstrb(0xF)
        win.axi_panel.exec_btn.click()
        _pump_until(qt_app, lambda: not win._busy)
        assert "SLVERR" in win.axi_panel.res_badge.text()

        # 4. Inline validation error check (must NOT launch request)
        prev_hist = win.history_panel.count()
        win.axi_panel.addr_input.setText("-5")
        win.axi_panel.exec_btn.click()
        assert not win.axi_panel.local_err_label.isHidden()
        assert "Address:" in win.axi_panel.local_err_label.text()
        assert win.history_panel.count() == prev_hist

        # 5. GPIO input synchronization + outputs
        win.gpio_panel.set_draft(0xCAFE5A5A)
        win.gpio_panel.settle_spin.setValue(3)
        win.gpio_panel.apply_btn.click()
        _pump_until(qt_app, lambda: not win._busy)
        assert win.gpio_panel.pin_in_lbl.text() == "0xCAFE5A5A"
        assert win.gpio_panel.reg_in_lbl.text() == "0xCAFE5A5A"

        win.axi_panel.set_mode("WRITE")
        win.axi_panel.addr_input.setText("0x00000200")
        win.axi_panel.data_input.setText("0x12340001")
        win.axi_panel.exec_btn.click()
        _pump_until(qt_app, lambda: not win._busy)

        win.axi_panel.addr_input.setText("0x00000204")
        win.axi_panel.data_input.setText("0xFFFF00FF")
        win.axi_panel.exec_btn.click()
        _pump_until(qt_app, lambda: not win._busy)
        assert win.gpio_panel.out_oe_lbl.text() == "0x12340001 / 0xFFFF00FF"

        # 6. Counter + IRQ + W1C clear
        win.counter_panel.threshold_input.setText("0x00000003")
        win.counter_panel.enable_chk.setChecked(True)
        win.counter_panel.autoreload_chk.setChecked(False)
        win.counter_panel.irqen_chk.setChecked(True)
        win.counter_panel.softrst_chk.setChecked(True)
        win.counter_panel.apply_btn.click()
        _pump_until(qt_app, lambda: not win._busy)

        win.counter_panel.step5_btn.click()
        _pump_until(qt_app, lambda: not win._busy)
        assert "ASSERTED" in win.counter_panel.irq_badge.text()
        assert "1" in win.counter_panel.ovf_badge.text()
        assert "1" in win.counter_panel.pending_badge.text()

        win.counter_panel.clear_w1c_btn.click()
        _pump_until(qt_app, lambda: not win._busy)
        assert "IDLE (0)" in win.counter_panel.irq_badge.text()
        assert "0" in win.counter_panel.ovf_badge.text()

        # 7. Repeated transactions + GUI responsiveness & duplicate-request guard during long step
        win.control_bar.step_spin.setValue(4500)
        win.control_bar.step_btn.click()
        assert win._busy is True
        # Duplicate operation attempt while busy must be blocked
        assert win._run_exclusive("dup", "dup", lambda: None) is False
        # Event loop remains responsive (processes events rapidly while QThread executes)
        ticks = 0
        while win._busy:
            qt_app.processEvents()
            ticks += 1
            time.sleep(0.005)
        assert ticks >= 1

        # 8. Live WebSocket events received & Reset SoC
        assert win.event_log_panel.event_count() > 0
        win.control_bar.reset_btn.click()
        _pump_until(qt_app, lambda: not win._busy)
        # RB0 should now be 0x00000000 in row 0
        assert win.register_panel.table.item(0, 4).text() == "0x00000000"

        # Clear history check
        assert win.history_panel.count() >= 6
        win.history_panel.clear_btn.click()
        assert win.history_panel.count() == 0

        # 9. Backend disconnect & reconnect recovery
        srv.stop()
        _pump_until(
            qt_app,
            lambda: (not win._backend_connected) and win.control_bar.api_badge.text() == "API: Disconnected",
            timeout_ms=10000,
        )

        srv2 = LiveUvicornHandle(port)
        srv2.start()
        try:
            _pump_until(
                qt_app,
                lambda: win._backend_connected and "connected" in win.control_bar.ws_badge.text().lower(),
                timeout_ms=10000,
            )
            assert win.control_bar.api_badge.text() == "API: Connected"
        finally:
            srv2.stop()

    finally:
        win.close()
        qt_app.processEvents()
        srv.stop()
