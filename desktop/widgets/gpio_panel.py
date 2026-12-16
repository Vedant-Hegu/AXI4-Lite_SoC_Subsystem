"""Section D: 32-bit GPIO Peripheral Panel (Inputs, 2-FF Sync & Outputs)."""

from __future__ import annotations

from typing import Any

from PySide6.QtCore import Qt, Signal
from PySide6.QtWidgets import (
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

from desktop.formatters import format_bin32_grouped, format_hex32, parse_uint32_input
from desktop.theme import badge_stylesheet


class GpioPanel(QFrame):
    """Controls external 32-bit gpio_in pins and displays synchronized GPIO_IN, gpio_out & gpio_oe."""

    apply_inputs = Signal(str, int)
    refresh_requested = Signal()

    def __init__(self, parent=None) -> None:
        super().__init__(parent)
        self.setObjectName("SectionCard")

        self._is_running = False
        self._busy = False
        self._draft_val = 0

        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        # Header
        hdr = QFrame()
        hdr.setObjectName("SectionHeader")
        hdr.setSizePolicy(QSizePolicy.Policy.Preferred, QSizePolicy.Policy.Fixed)
        hdr_lay = QHBoxLayout(hdr)
        hdr_lay.setContentsMargins(12, 8, 12, 8)
        t_box = QVBoxLayout()
        t_box.setSpacing(1)
        title = QLabel("GPIO Peripheral (Inputs, Synchronizer & Outputs)")
        title.setObjectName("PanelTitle")
        sub = QLabel("External gpio_in passes through 2-FF gpio_in_meta -> gpio_in_sync before GPIO_IN")
        sub.setObjectName("PanelSubtitle")
        t_box.addWidget(title)
        t_box.addWidget(sub)
        hdr_lay.addLayout(t_box, stretch=1)
        self.refresh_btn = QPushButton("Refresh GPIO")
        self.refresh_btn.clicked.connect(self.refresh_requested.emit)
        hdr_lay.addWidget(self.refresh_btn)
        outer.addWidget(hdr)

        body = QVBoxLayout()
        body.setContentsMargins(12, 10, 12, 12)
        body.setSpacing(10)

        # Summary 3-column cards
        cards_row = QHBoxLayout()
        cards_row.setSpacing(8)
        self.pin_in_lbl = self._make_kv_card(cards_row, "EXTERNAL INPUT PIN (gpio_in)", "—", "#6ee7b7")
        self.reg_in_lbl = self._make_kv_card(cards_row, "SYNCHRONIZED REG (GPIO_IN @ 0x0208)", "—", "#6ee7b7")
        self.out_oe_lbl = self._make_kv_card(cards_row, "OUTPUT PIN (gpio_out / gpio_oe)", "—", "#7dd3fc")
        body.addLayout(cards_row)

        self.sync_warn_badge = QLabel("2-FF Sync Latency Active: gpio_in pin != GPIO_IN yet (step clocks to settle)")
        self.sync_warn_badge.setStyleSheet(badge_stylesheet("warn"))
        self.sync_warn_badge.hide()
        body.addWidget(self.sync_warn_badge, alignment=Qt.AlignmentFlag.AlignLeft)

        # Input hex + settle cycles
        in_grid = QGridLayout()
        in_grid.setSpacing(8)
        in_lbl = QLabel("Drive External gpio_in[31:0] (hex/dec)")
        in_lbl.setObjectName("PanelSubtitle")
        settle_lbl = QLabel("Settle Clocks (2-FF sync needs >= 2)")
        settle_lbl.setObjectName("PanelSubtitle")

        self.hex_input = QLineEdit("0x00000000")
        self.hex_input.textEdited.connect(self._on_hex_edited)

        self.settle_spin = QSpinBox()
        self.settle_spin.setRange(0, 1000)
        self.settle_spin.setValue(2)

        in_grid.addWidget(in_lbl, 0, 0)
        in_grid.addWidget(settle_lbl, 0, 1)
        in_grid.addWidget(self.hex_input, 1, 0)
        in_grid.addWidget(self.settle_spin, 1, 1)
        body.addLayout(in_grid)

        # Interactive 32-bit pin toggle selector (4 byte groups x 8 bits)
        grid_lbl = QLabel("Interactive Input Pin Selector (gpio_in[31:0] — click bits to toggle before applying)")
        grid_lbl.setObjectName("PanelSubtitle")
        body.addWidget(grid_lbl)

        bytes_container = QGridLayout()
        bytes_container.setSpacing(6)
        self.pin_buttons: dict[int, QPushButton] = {}
        for idx, byte_idx in enumerate((3, 2, 1, 0)):
            box = QFrame()
            box.setObjectName("SubCard")
            b_lay = QVBoxLayout(box)
            b_lay.setContentsMargins(6, 5, 6, 6)
            b_lay.setSpacing(4)
            b_lbl = QLabel(f"Bits [{byte_idx * 8 + 7}:{byte_idx * 8}]")
            b_lbl.setObjectName("PanelSubtitle")
            b_lay.addWidget(b_lbl)

            bits_row = QHBoxLayout()
            bits_row.setSpacing(2)
            for off in (7, 6, 5, 4, 3, 2, 1, 0):
                bit = byte_idx * 8 + off
                pbtn = QPushButton(str(bit))
                pbtn.setObjectName("PinBtn")
                pbtn.setCheckable(True)
                pbtn.toggled.connect(lambda checked, b=bit: self._on_pin_toggled(b, checked))
                self.pin_buttons[bit] = pbtn
                bits_row.addWidget(pbtn)
            b_lay.addLayout(bits_row)
            bytes_container.addWidget(box, idx // 2, idx % 2)
        body.addLayout(bytes_container)

        self.local_err_label = QLabel("")
        self.local_err_label.setStyleSheet(
            "color: #fecaca; background-color: rgba(239, 68, 68, 0.16); "
            "border: 1px solid rgba(239, 68, 68, 0.45); border-radius: 6px; padding: 5px 8px;"
        )
        self.local_err_label.hide()
        body.addWidget(self.local_err_label)

        btn_row = QHBoxLayout()
        btn_row.setSpacing(8)
        self.apply_btn = QPushButton("Apply External gpio_in")
        self.apply_btn.setObjectName("PrimaryBtn")
        self.apply_btn.clicked.connect(self._on_apply)

        self.clear_draft_btn = QPushButton("Clear Draft (0x0)")
        self.clear_draft_btn.clicked.connect(lambda: self.set_draft(0))
        self.pattern_btn = QPushButton("Pattern 0xA5A55A5A")
        self.pattern_btn.clicked.connect(lambda: self.set_draft(0xA5A55A5A))

        btn_row.addWidget(self.apply_btn)
        btn_row.addWidget(self.clear_draft_btn)
        btn_row.addWidget(self.pattern_btn)
        btn_row.addStretch(1)
        body.addLayout(btn_row)

        # Read-only display cards for Output & Direction bit breakdown
        out_card = QFrame()
        out_card.setObjectName("SubCard")
        out_lay = QVBoxLayout(out_card)
        out_lay.setContentsMargins(10, 8, 10, 8)
        out_lay.setSpacing(4)
        self.out_detail_lbl = QLabel("Outputs (gpio_out / GPIO_OUT): —")
        self.out_detail_lbl.setObjectName("MonoValue")
        self.out_bin_lbl = QLabel("BIN: —")
        self.out_bin_lbl.setObjectName("PanelSubtitle")
        self.oe_detail_lbl = QLabel("Direction / OE (gpio_oe, 1=OUT, 0=IN/Hi-Z | SCRATCH): —")
        self.oe_detail_lbl.setObjectName("MonoValue")
        self.oe_bin_lbl = QLabel("BIN: —")
        self.oe_bin_lbl.setObjectName("PanelSubtitle")
        out_lay.addWidget(self.out_detail_lbl)
        out_lay.addWidget(self.out_bin_lbl)
        out_lay.addWidget(self.oe_detail_lbl)
        out_lay.addWidget(self.oe_bin_lbl)
        body.addWidget(out_card)

        outer.addLayout(body, stretch=1)
        self._sync_enabled()

    def _make_kv_card(self, parent_layout: QHBoxLayout, label_text: str, init_val: str, color: str) -> QLabel:
        card = QFrame()
        card.setObjectName("SubCard")
        lay = QVBoxLayout(card)
        lay.setContentsMargins(9, 7, 9, 7)
        lay.setSpacing(2)
        lbl = QLabel(label_text)
        lbl.setObjectName("MetricLabel")
        val = QLabel(init_val)
        val.setObjectName("MonoValue")
        val.setStyleSheet(f"font-weight: 600; color: {color}; background: transparent;")
        lay.addWidget(lbl)
        lay.addWidget(val)
        parent_layout.addWidget(card, stretch=1)
        return val

    def set_running_state(self, is_running: bool, busy: bool) -> None:
        self._is_running = is_running
        self._busy = busy
        self._sync_enabled()

    def _sync_enabled(self) -> None:
        can_act = self._is_running and not self._busy
        self.apply_btn.setEnabled(can_act)
        self.refresh_btn.setEnabled(can_act)

    def set_draft(self, val: int) -> None:
        self._draft_val = val & 0xFFFFFFFF
        self.hex_input.setText(format_hex32(self._draft_val))
        for bit, btn in self.pin_buttons.items():
            btn.blockSignals(True)
            btn.setChecked(bool((self._draft_val >> bit) & 1))
            btn.blockSignals(False)
        self.local_err_label.hide()

    def _on_pin_toggled(self, bit: int, checked: bool) -> None:
        if checked:
            self._draft_val = (self._draft_val | (1 << bit)) & 0xFFFFFFFF
        else:
            self._draft_val = (self._draft_val & ~(1 << bit)) & 0xFFFFFFFF
        self.hex_input.setText(format_hex32(self._draft_val))
        self.local_err_label.hide()

    def _on_hex_edited(self, txt: str) -> None:
        ok, parsed = parse_uint32_input(txt)
        if ok:
            assert isinstance(parsed, int)
            self._draft_val = parsed
            for bit, btn in self.pin_buttons.items():
                btn.blockSignals(True)
                btn.setChecked(bool((parsed >> bit) & 1))
                btn.blockSignals(False)
            self.local_err_label.hide()

    def _on_apply(self) -> None:
        ok, parsed = parse_uint32_input(self.hex_input.text())
        if not ok:
            self.local_err_label.setText(str(parsed))
            self.local_err_label.show()
            return
        assert isinstance(parsed, int)
        self.local_err_label.hide()
        self.apply_inputs.emit(format_hex32(parsed), self.settle_spin.value())

    def update_gpio(self, gpio: dict[str, Any] | None, pins: dict[str, Any] | None) -> None:
        if gpio is None and pins is None:
            self.pin_in_lbl.setText("—")
            self.reg_in_lbl.setText("—")
            self.out_oe_lbl.setText("—")
            self.out_detail_lbl.setText("Outputs (gpio_out / GPIO_OUT): —")
            self.out_bin_lbl.setText("BIN: —")
            self.oe_detail_lbl.setText("Direction / OE (gpio_oe, 1=OUT, 0=IN/Hi-Z | SCRATCH): —")
            self.oe_bin_lbl.setText("BIN: —")
            self.sync_warn_badge.hide()
            return

        pin_in = int(gpio["gpio_in_pin"]) if gpio else int((pins or {}).get("gpio_in", 0))
        pin_out = int(gpio["gpio_out_pin"]) if gpio else int((pins or {}).get("gpio_out", 0))
        pin_oe = int(gpio["gpio_oe_pin"]) if gpio else int((pins or {}).get("gpio_oe", 0))

        self.pin_in_lbl.setText(format_hex32(pin_in))
        self.out_oe_lbl.setText(f"{format_hex32(pin_out)} / {format_hex32(pin_oe)}")

        if gpio:
            regs = gpio.get("registers", {})
            reg_in = int(regs.get("GPIO_IN", 0))
            reg_out = int(regs.get("GPIO_OUT", 0))
            reg_scratch = int(regs.get("SCRATCH", 0))
            self.reg_in_lbl.setText(format_hex32(reg_in))
            self.sync_warn_badge.setVisible((pin_in & 0xFFFFFFFF) != (reg_in & 0xFFFFFFFF))
            self.out_detail_lbl.setText(
                f"Outputs: gpio_out={format_hex32(pin_out)} | GPIO_OUT={format_hex32(reg_out)}"
            )
            self.out_bin_lbl.setText(f"gpio_out BIN: {format_bin32_grouped(pin_out)}")
            self.oe_detail_lbl.setText(
                f"Direction: gpio_oe={format_hex32(pin_oe)} (1=OUT, 0=IN/Hi-Z) | SCRATCH={format_hex32(reg_scratch)}"
            )
            self.oe_bin_lbl.setText(f"gpio_oe  BIN: {format_bin32_grouped(pin_oe)}")
        else:
            self.reg_in_lbl.setText("—")
            self.sync_warn_badge.hide()

        self.set_draft(pin_in)
