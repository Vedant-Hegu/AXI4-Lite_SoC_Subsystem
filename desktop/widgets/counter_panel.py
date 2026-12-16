"""Section E: Counter & Interrupt Controller Panel (ctrl_status_regs)."""

from __future__ import annotations

from typing import Any

from PySide6.QtCore import Signal
from PySide6.QtWidgets import (
    QCheckBox,
    QFrame,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QPushButton,
    QSizePolicy,
    QVBoxLayout,
)

from desktop.formatters import format_hex32, parse_uint32_input
from desktop.theme import badge_stylesheet


class CounterInterruptPanel(QFrame):
    """Configures CSR threshold/mode, steps clocks, reads status/count, and clears sticky IRQ."""

    configure_counter = Signal(dict)
    step_cycles = Signal(int)
    clear_w1c = Signal()
    refresh_requested = Signal()

    def __init__(self, parent=None) -> None:
        super().__init__(parent)
        self.setObjectName("SectionCard")

        self._is_running = False
        self._busy = False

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
        title = QLabel("Counter & Interrupt Controller (ctrl_status_regs)")
        title.setObjectName("PanelTitle")
        sub = QLabel("THRESHOLD @ 0x0108, CTRL @ 0x0100, STATUS @ 0x0104, COUNT @ 0x010C")
        sub.setObjectName("PanelSubtitle")
        t_box.addWidget(title)
        t_box.addWidget(sub)
        hdr_lay.addLayout(t_box, stretch=1)
        self.refresh_btn = QPushButton("Refresh Status")
        self.refresh_btn.clicked.connect(self.refresh_requested.emit)
        hdr_lay.addWidget(self.refresh_btn)
        outer.addWidget(hdr)

        body = QVBoxLayout()
        body.setContentsMargins(12, 10, 12, 12)
        body.setSpacing(10)

        # 3 Summary cards
        cards = QHBoxLayout()
        cards.setSpacing(8)
        self.count_val = self._make_card(cards, "LIVE COUNT (0x010C)", "—")
        self.match_val = self._make_card(cards, "MATCH COUNT (STATUS[15:8])", "—")
        irq_card = QFrame()
        irq_card.setObjectName("SubCard")
        irq_lay = QVBoxLayout(irq_card)
        irq_lay.setContentsMargins(9, 7, 9, 7)
        irq_lay.setSpacing(4)
        irq_lbl = QLabel("TOP-LEVEL irq_out")
        irq_lbl.setObjectName("MetricLabel")
        self.irq_badge = QLabel("IDLE (0)")
        self.irq_badge.setStyleSheet(badge_stylesheet("neutral"))
        irq_lay.addWidget(irq_lbl)
        irq_lay.addWidget(self.irq_badge)
        cards.addWidget(irq_card, stretch=1)
        body.addLayout(cards)

        # Status flag pills
        flags_row = QHBoxLayout()
        flags_row.setSpacing(8)
        self.running_badge = QLabel("RUNNING: —")
        self.running_badge.setStyleSheet(badge_stylesheet("neutral"))
        self.ovf_badge = QLabel("OVF_STICKY: —")
        self.ovf_badge.setStyleSheet(badge_stylesheet("neutral"))
        self.pending_badge = QLabel("IRQ_PENDING: —")
        self.pending_badge.setStyleSheet(badge_stylesheet("neutral"))
        self.status_raw_badge = QLabel("STATUS_RAW: —")
        self.status_raw_badge.setStyleSheet(badge_stylesheet("neutral"))
        for w in (self.running_badge, self.ovf_badge, self.pending_badge, self.status_raw_badge):
            flags_row.addWidget(w)
        flags_row.addStretch(1)
        body.addLayout(flags_row)

        # Configuration controls
        th_lbl = QLabel("Threshold (32-bit hex or dec)")
        th_lbl.setObjectName("PanelSubtitle")
        self.threshold_input = QLineEdit("0x00000004")
        body.addWidget(th_lbl)
        body.addWidget(self.threshold_input)

        chk_grid = QHBoxLayout()
        chk_grid.setSpacing(10)
        self.enable_chk = QCheckBox("ENABLE")
        self.enable_chk.setChecked(True)
        self.autoreload_chk = QCheckBox("AUTO_RELOAD")
        self.irqen_chk = QCheckBox("IRQ_EN")
        self.irqen_chk.setChecked(True)
        self.softrst_chk = QCheckBox("SOFT_RST")
        self.softrst_chk.setChecked(True)
        for chk in (self.enable_chk, self.autoreload_chk, self.irqen_chk, self.softrst_chk):
            chk_grid.addWidget(chk)
        chk_grid.addStretch(1)
        body.addLayout(chk_grid)

        self.local_err_label = QLabel("")
        self.local_err_label.setStyleSheet(
            "color: #fecaca; background-color: rgba(239, 68, 68, 0.16); "
            "border: 1px solid rgba(239, 68, 68, 0.45); border-radius: 6px; padding: 5px 8px;"
        )
        self.local_err_label.hide()
        body.addWidget(self.local_err_label)

        actions = QHBoxLayout()
        actions.setSpacing(8)
        self.apply_btn = QPushButton("Configure Counter")
        self.apply_btn.setObjectName("PrimaryBtn")
        self.apply_btn.clicked.connect(self._on_apply)

        self.step1_btn = QPushButton("+1 clk")
        self.step1_btn.clicked.connect(lambda: self.step_cycles.emit(1))

        self.step5_btn = QPushButton("+5 clks")
        self.step5_btn.clicked.connect(lambda: self.step_cycles.emit(5))

        self.clear_w1c_btn = QPushButton("Clear OVF_STICKY (W1C)")
        self.clear_w1c_btn.clicked.connect(self.clear_w1c.emit)

        for btn in (self.apply_btn, self.step1_btn, self.step5_btn, self.clear_w1c_btn):
            actions.addWidget(btn)
        actions.addStretch(1)
        body.addLayout(actions)

        body.addStretch(1)
        outer.addLayout(body, stretch=1)
        self._sync_enabled()

    def _make_card(self, parent_layout: QHBoxLayout, label_text: str, init_val: str) -> QLabel:
        card = QFrame()
        card.setObjectName("SubCard")
        lay = QVBoxLayout(card)
        lay.setContentsMargins(9, 7, 9, 7)
        lay.setSpacing(2)
        lbl = QLabel(label_text)
        lbl.setObjectName("MetricLabel")
        val = QLabel(init_val)
        val.setObjectName("MonoValue")
        val.setStyleSheet("font-weight: 600; background: transparent;")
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
        for btn in (self.apply_btn, self.step1_btn, self.step5_btn, self.clear_w1c_btn, self.refresh_btn):
            btn.setEnabled(can_act)

    def _on_apply(self) -> None:
        ok, parsed = parse_uint32_input(self.threshold_input.text())
        if not ok:
            self.local_err_label.setText(f"Threshold: {parsed}")
            self.local_err_label.show()
            return
        assert isinstance(parsed, int)
        self.local_err_label.hide()
        self.configure_counter.emit(
            {
                "threshold": format_hex32(parsed),
                "enable": self.enable_chk.isChecked(),
                "auto_reload": self.autoreload_chk.isChecked(),
                "irq_en": self.irqen_chk.isChecked(),
                "soft_rst": self.softrst_chk.isChecked(),
            }
        )

    def update_interrupt_status(self, irq_status: dict[str, Any] | None, irq_pin: int = 0) -> None:
        if irq_status is None:
            self.count_val.setText("—")
            self.match_val.setText("—")
            self.running_badge.setText("RUNNING: —")
            self.running_badge.setStyleSheet(badge_stylesheet("neutral"))
            self.ovf_badge.setText("OVF_STICKY: —")
            self.ovf_badge.setStyleSheet(badge_stylesheet("neutral"))
            self.pending_badge.setText("IRQ_PENDING: —")
            self.pending_badge.setStyleSheet(badge_stylesheet("neutral"))
            self.status_raw_badge.setText("STATUS_RAW: —")
            if irq_pin == 1:
                self.irq_badge.setText("IRQ ASSERTED (1)")
                self.irq_badge.setStyleSheet(badge_stylesheet("err"))
            else:
                self.irq_badge.setText("IDLE (0)")
                self.irq_badge.setStyleSheet(badge_stylesheet("neutral"))
            return

        cnt = int(irq_status.get("count", 0))
        self.count_val.setText(f"{cnt} ({format_hex32(cnt)})")
        self.match_val.setText(str(irq_status.get("match_count", 0)))

        running = bool(irq_status.get("running", False))
        ovf = bool(irq_status.get("ovf_sticky", False))
        pending = bool(irq_status.get("irq_pending", False))
        raw = int(irq_status.get("status_raw", 0))
        irq_out = int(irq_status.get("irq_out", irq_pin)) == 1

        self.running_badge.setText(f"RUNNING: {1 if running else 0}")
        self.running_badge.setStyleSheet(badge_stylesheet("ok" if running else "neutral"))

        self.ovf_badge.setText(f"OVF_STICKY: {1 if ovf else 0}")
        self.ovf_badge.setStyleSheet(badge_stylesheet("warn" if ovf else "neutral"))

        self.pending_badge.setText(f"IRQ_PENDING: {1 if pending else 0}")
        self.pending_badge.setStyleSheet(badge_stylesheet("err" if pending else "neutral"))

        self.status_raw_badge.setText(f"STATUS_RAW: {format_hex32(raw)}")

        if irq_out:
            self.irq_badge.setText("IRQ ASSERTED (1)")
            self.irq_badge.setStyleSheet(badge_stylesheet("err"))
        else:
            self.irq_badge.setText("IDLE (0)")
            self.irq_badge.setStyleSheet(badge_stylesheet("neutral"))
