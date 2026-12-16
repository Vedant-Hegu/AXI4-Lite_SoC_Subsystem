"""Section B: AXI4-Lite Transaction Driver Panel."""

from __future__ import annotations

from typing import Any

from PySide6.QtCore import Signal
from PySide6.QtWidgets import (
    QComboBox,
    QFrame,
    QGridLayout,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QPushButton,
    QSizePolicy,
    QSpinBox,
    QVBoxLayout,
)

from desktop.formatters import format_bin32_grouped, format_hex32, parse_uint32_input, resp_tone
from desktop.theme import badge_stylesheet

AXI_PRESETS: list[tuple[str, str, str | None]] = [
    ("Select register or address region...", "", None),
    ("RB0 (0x00000000) — RW", "0x00000000", "0x12345678"),
    ("RB3 (0x0000000C) — RW", "0x0000000C", "0xAABBCCDD"),
    ("CTRL (0x00000100) — RW", "0x00000100", "0x0000000D"),
    ("STATUS (0x00000104) — RO/W1C", "0x00000104", "0x00000002"),
    ("THRESHOLD (0x00000108) — RW", "0x00000108", "0x00000004"),
    ("COUNT (0x0000010C) — RO", "0x0000010C", None),
    ("PERIPH_ID (0x00000110) — RO (SLVERR on Wr)", "0x00000110", "0xDEADBEEF"),
    ("GPIO_OUT (0x00000200) — RW", "0x00000200", "0xCAFE0001"),
    ("GPIO_OE (0x00000204) — RW", "0x00000204", "0x0000FFFF"),
    ("GPIO_IN (0x00000208) — RO", "0x00000208", None),
    ("SCRATCH (0x0000020C) — RW", "0x0000020C", "0x5A5A5A5A"),
    ("Unmapped Slot 3 (0x00000300) — DECERR", "0x00000300", "0x11111111"),
]


class AxiTransactionPanel(QFrame):
    """Interactive 5-channel AXI4-Lite transaction builder and result viewer."""

    execute_read = Signal(dict)
    execute_write = Signal(dict)

    def __init__(self, parent=None) -> None:
        super().__init__(parent)
        self.setObjectName("SectionCard")

        self._is_running = False
        self._busy = False
        self._mode = "WRITE"

        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        # Header
        hdr = QFrame()
        hdr.setObjectName("SectionHeader")
        hdr.setSizePolicy(QSizePolicy.Policy.Preferred, QSizePolicy.Policy.Fixed)
        hdr_lay = QHBoxLayout(hdr)
        hdr_lay.setContentsMargins(12, 8, 12, 8)
        title = QLabel("AXI4-Lite Transaction Driver")
        title.setObjectName("PanelTitle")
        sub = QLabel("5-channel master BFM")
        sub.setObjectName("PanelSubtitle")
        hdr_lay.addWidget(title)
        hdr_lay.addStretch(1)
        hdr_lay.addWidget(sub)
        outer.addWidget(hdr)

        body = QVBoxLayout()
        body.setContentsMargins(12, 10, 12, 12)
        body.setSpacing(10)

        # Mode segmented toggle
        mode_row = QHBoxLayout()
        mode_row.setSpacing(4)
        self.write_mode_btn = QPushButton("WRITE (AW + W + B)")
        self.write_mode_btn.setObjectName("ToggleTabBtn")
        self.write_mode_btn.setCheckable(True)
        self.write_mode_btn.setChecked(True)
        self.write_mode_btn.clicked.connect(lambda: self.set_mode("WRITE"))

        self.read_mode_btn = QPushButton("READ (AR + R)")
        self.read_mode_btn.setObjectName("ToggleTabBtn")
        self.read_mode_btn.setCheckable(True)
        self.read_mode_btn.clicked.connect(lambda: self.set_mode("READ"))

        mode_row.addWidget(self.write_mode_btn, stretch=1)
        mode_row.addWidget(self.read_mode_btn, stretch=1)
        body.addLayout(mode_row)

        # Presets
        preset_lbl = QLabel("Quick Address Preset")
        preset_lbl.setObjectName("PanelSubtitle")
        self.preset_combo = QComboBox()
        for label, addr, _ in AXI_PRESETS:
            self.preset_combo.addItem(label, addr)
        self.preset_combo.currentIndexChanged.connect(self._on_preset_selected)
        body.addWidget(preset_lbl)
        body.addWidget(self.preset_combo)

        # Address + Data
        ad_grid = QGridLayout()
        ad_grid.setSpacing(8)
        addr_lbl = QLabel("32-bit Address (hex/dec)")
        addr_lbl.setObjectName("PanelSubtitle")
        self.addr_input = QLineEdit("0x00000000")
        self.data_lbl = QLabel("32-bit Write Data (WDATA)")
        self.data_lbl.setObjectName("PanelSubtitle")
        self.data_input = QLineEdit("0xCAFEBABE")

        ad_grid.addWidget(addr_lbl, 0, 0)
        ad_grid.addWidget(self.data_lbl, 0, 1)
        ad_grid.addWidget(self.addr_input, 1, 0)
        ad_grid.addWidget(self.data_input, 1, 1)
        body.addLayout(ad_grid)

        # WSTRB controls
        self.wstrb_container = QFrame()
        wstrb_lay = QVBoxLayout(self.wstrb_container)
        wstrb_lay.setContentsMargins(0, 0, 0, 0)
        wstrb_lay.setSpacing(5)

        wstrb_top = QHBoxLayout()
        self.wstrb_label = QLabel("Byte Write Strobe (WSTRB): 0xF")
        self.wstrb_label.setObjectName("PanelSubtitle")
        self.strb_all_btn = QPushButton("All (0xF)")
        self.strb_all_btn.clicked.connect(lambda: self.set_wstrb(0xF))
        self.strb_none_btn = QPushButton("None (0x0)")
        self.strb_none_btn.clicked.connect(lambda: self.set_wstrb(0x0))
        wstrb_top.addWidget(self.wstrb_label)
        wstrb_top.addStretch(1)
        wstrb_top.addWidget(self.strb_all_btn)
        wstrb_top.addWidget(self.strb_none_btn)
        wstrb_lay.addLayout(wstrb_top)

        strb_btns_row = QHBoxLayout()
        strb_btns_row.setSpacing(6)
        self.strb_buttons: dict[int, QPushButton] = {}
        for bit in (3, 2, 1, 0):
            btn = QPushButton(f"STRB[{bit}] (B{bit})")
            btn.setObjectName("StrobeBtn")
            btn.setCheckable(True)
            btn.setChecked(True)
            btn.toggled.connect(self._update_wstrb_label)
            self.strb_buttons[bit] = btn
            strb_btns_row.addWidget(btn)
        wstrb_lay.addLayout(strb_btns_row)
        body.addWidget(self.wstrb_container)

        # Skew / Delay / Timeout / Prot
        param_grid = QGridLayout()
        param_grid.setSpacing(8)

        self.skew_lbl = QLabel("AW/W Skew (-32..32)")
        self.skew_lbl.setObjectName("PanelSubtitle")
        self.skew_spin = QSpinBox()
        self.skew_spin.setRange(-32, 32)
        self.skew_spin.setValue(0)

        self.delay_lbl = QLabel("BREADY Delay (cycles)")
        self.delay_lbl.setObjectName("PanelSubtitle")
        self.delay_spin = QSpinBox()
        self.delay_spin.setRange(0, 64)
        self.delay_spin.setValue(0)

        timeout_lbl = QLabel("Timeout (cycles)")
        timeout_lbl.setObjectName("PanelSubtitle")
        self.timeout_spin = QSpinBox()
        self.timeout_spin.setRange(1, 10000)
        self.timeout_spin.setValue(64)

        prot_lbl = QLabel("AWPROT / ARPROT")
        prot_lbl.setObjectName("PanelSubtitle")
        self.prot_spin = QSpinBox()
        self.prot_spin.setRange(0, 7)
        self.prot_spin.setValue(0)

        param_grid.addWidget(self.skew_lbl, 0, 0)
        param_grid.addWidget(self.delay_lbl, 0, 1)
        param_grid.addWidget(self.skew_spin, 1, 0)
        param_grid.addWidget(self.delay_spin, 1, 1)
        param_grid.addWidget(timeout_lbl, 2, 0)
        param_grid.addWidget(prot_lbl, 2, 1)
        param_grid.addWidget(self.timeout_spin, 3, 0)
        param_grid.addWidget(self.prot_spin, 3, 1)
        body.addLayout(param_grid)

        # Inline Validation Error
        self.local_err_label = QLabel("")
        self.local_err_label.setWordWrap(True)
        self.local_err_label.setStyleSheet(
            "color: #fecaca; background-color: rgba(239, 68, 68, 0.16); "
            "border: 1px solid rgba(239, 68, 68, 0.45); border-radius: 6px; padding: 6px 8px;"
        )
        self.local_err_label.hide()
        body.addWidget(self.local_err_label)

        # Execute Button
        self.exec_btn = QPushButton("Execute AXI WRITE")
        self.exec_btn.setObjectName("PrimaryBtn")
        self.exec_btn.clicked.connect(self._on_execute)
        body.addWidget(self.exec_btn)

        # Result Card
        self.result_card = QFrame()
        self.result_card.setObjectName("SubCard")
        res_lay = QVBoxLayout(self.result_card)
        res_lay.setContentsMargins(10, 8, 10, 8)
        res_lay.setSpacing(6)

        res_top = QHBoxLayout()
        self.res_title = QLabel("No transaction executed yet")
        self.res_title.setStyleSheet("font-weight: 600; background: transparent;")
        self.res_badge = QLabel("IDLE")
        self.res_badge.setStyleSheet(badge_stylesheet("neutral"))
        res_top.addWidget(self.res_title)
        res_top.addStretch(1)
        res_top.addWidget(self.res_badge)
        res_lay.addLayout(res_top)

        res_vals = QGridLayout()
        res_vals.setSpacing(6)
        lbl_a = QLabel("ADDRESS")
        lbl_a.setObjectName("MetricLabel")
        self.res_data_lbl = QLabel("DATA")
        self.res_data_lbl.setObjectName("MetricLabel")
        self.res_addr_val = QLabel("—")
        self.res_addr_val.setObjectName("MonoValue")
        self.res_data_val = QLabel("—")
        self.res_data_val.setObjectName("MonoValue")
        res_vals.addWidget(lbl_a, 0, 0)
        res_vals.addWidget(self.res_data_lbl, 0, 1)
        res_vals.addWidget(self.res_addr_val, 1, 0)
        res_vals.addWidget(self.res_data_val, 1, 1)
        res_lay.addLayout(res_vals)

        self.res_bin_val = QLabel("BIN: —")
        self.res_bin_val.setObjectName("PanelSubtitle")
        self.res_meta_val = QLabel("")
        self.res_meta_val.setObjectName("PanelSubtitle")
        res_lay.addWidget(self.res_bin_val)
        res_lay.addWidget(self.res_meta_val)
        body.addWidget(self.result_card)

        outer.addLayout(body, stretch=1)
        self._sync_exec_enabled()

    def set_mode(self, mode: str) -> None:
        self._mode = "READ" if mode == "READ" else "WRITE"
        is_write = self._mode == "WRITE"
        self.write_mode_btn.setChecked(is_write)
        self.read_mode_btn.setChecked(not is_write)
        self.data_input.setEnabled(is_write)
        self.data_lbl.setText("32-bit Write Data (WDATA)" if is_write else "Write Data (unused on READ)")
        self.wstrb_container.setVisible(is_write)
        self.skew_lbl.setVisible(is_write)
        self.skew_spin.setVisible(is_write)
        self.delay_lbl.setText("BREADY Delay (cycles)" if is_write else "RREADY Delay (cycles)")
        self.exec_btn.setText("Execute AXI WRITE" if is_write else "Execute AXI READ")
        self.local_err_label.hide()

    def set_wstrb(self, value: int) -> None:
        for bit, btn in self.strb_buttons.items():
            btn.setChecked(bool((value >> bit) & 1))
        self._update_wstrb_label()

    def current_wstrb(self) -> int:
        mask = 0
        for bit, btn in self.strb_buttons.items():
            if btn.isChecked():
                mask |= 1 << bit
        return mask

    def _update_wstrb_label(self) -> None:
        self.wstrb_label.setText(f"Byte Write Strobe (WSTRB): 0x{self.current_wstrb():X}")

    def load_selection(self, address: str, data: str | None = None, mode: str | None = None) -> None:
        self.addr_input.setText(address)
        if data is not None:
            self.data_input.setText(data)
        if mode in ("READ", "WRITE"):
            self.set_mode(mode)
        self.local_err_label.hide()

    def set_running_state(self, is_running: bool, busy: bool) -> None:
        self._is_running = is_running
        self._busy = busy
        self._sync_exec_enabled()

    def _sync_exec_enabled(self) -> None:
        self.exec_btn.setEnabled(self._is_running and not self._busy)

    def _on_preset_selected(self, idx: int) -> None:
        if idx <= 0:
            return
        _, addr, default_data = AXI_PRESETS[idx]
        if addr:
            self.addr_input.setText(addr)
        if default_data:
            self.data_input.setText(default_data)
        self.local_err_label.hide()
        self.preset_combo.setCurrentIndex(0)

    def _on_execute(self) -> None:
        self.local_err_label.hide()
        ok_addr, parsed_addr = parse_uint32_input(self.addr_input.text())
        if not ok_addr:
            self.local_err_label.setText(f"Address: {parsed_addr}")
            self.local_err_label.show()
            return

        assert isinstance(parsed_addr, int)
        hex_addr = format_hex32(parsed_addr)

        if self._mode == "WRITE":
            ok_data, parsed_data = parse_uint32_input(self.data_input.text())
            if not ok_data:
                self.local_err_label.setText(f"Write Data: {parsed_data}")
                self.local_err_label.show()
                return
            assert isinstance(parsed_data, int)
            self.execute_write.emit(
                {
                    "address": hex_addr,
                    "data": format_hex32(parsed_data),
                    "wstrb": self.current_wstrb(),
                    "aw_w_skew": self.skew_spin.value(),
                    "bready_delay": self.delay_spin.value(),
                    "timeout_cycles": self.timeout_spin.value(),
                    "prot": self.prot_spin.value(),
                }
            )
        else:
            self.execute_read.emit(
                {
                    "address": hex_addr,
                    "rready_delay": self.delay_spin.value(),
                    "timeout_cycles": self.timeout_spin.value(),
                    "prot": self.prot_spin.value(),
                }
            )

    def show_transaction_result(self, record: dict[str, Any]) -> None:
        direction = record["direction"]
        reg = record.get("register") or "Unmapped"
        resp_name = record["resp_name"]
        tone = resp_tone(resp_name)

        self.res_title.setText(f"Last {direction} ({reg})")
        prefix = "BRESP" if direction == "WRITE" else "RRESP"
        self.res_badge.setText(f"{prefix}: {resp_name}")
        self.res_badge.setStyleSheet(badge_stylesheet(tone))
        self.res_addr_val.setText(record["hex_address"])
        self.res_data_lbl.setText("WDATA (HEX)" if direction == "WRITE" else "RDATA (HEX)")
        self.res_data_val.setText(record["hex_data"])
        self.res_bin_val.setText(f"BIN: {format_bin32_grouped(record['data'])}")
        self.res_meta_val.setText(
            f"Completed in {record['cycles']} cycles @ {record['sim_time_ns']} ns"
        )
