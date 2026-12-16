"""Section C: 17-Register Memory-Mapped Explorer Panel."""

from __future__ import annotations

from typing import Any

from PySide6.QtCore import Qt, Signal
from PySide6.QtGui import QFont
from PySide6.QtWidgets import (
    QAbstractItemView,
    QFrame,
    QHBoxLayout,
    QHeaderView,
    QLabel,
    QPushButton,
    QSizePolicy,
    QTableWidget,
    QTableWidgetItem,
    QVBoxLayout,
)

from desktop.formatters import format_bin32_grouped, format_hex32

PERIPH_FILTERS = ("ALL", "reg_bank", "ctrl_status_regs", "gpio_periph")


class RegisterExplorerPanel(QFrame):
    """Displays all 17 architectural registers fetched live via /api/registers."""

    refresh_requested = Signal()
    register_selected = Signal(str, str, str)  # hex_address, hex_value, default_mode

    def __init__(self, parent=None) -> None:
        super().__init__(parent)
        self.setObjectName("SectionCard")

        self._all_registers: list[dict[str, Any]] = []
        self._active_filter = "ALL"
        self._is_running = False
        self._busy = False

        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        hdr = QFrame()
        hdr.setObjectName("SectionHeader")
        hdr.setSizePolicy(QSizePolicy.Policy.Preferred, QSizePolicy.Policy.Fixed)
        hdr_lay = QHBoxLayout(hdr)
        hdr_lay.setContentsMargins(12, 8, 12, 8)
        hdr_lay.setSpacing(6)

        title_box = QVBoxLayout()
        title_box.setSpacing(1)
        self.title_label = QLabel("Register Explorer (0/17)")
        self.title_label.setObjectName("PanelTitle")
        sub = QLabel("Live AXI readback across Slots 0, 1, and 2")
        sub.setObjectName("PanelSubtitle")
        title_box.addWidget(self.title_label)
        title_box.addWidget(sub)
        hdr_lay.addLayout(title_box, stretch=1)

        self.refresh_btn = QPushButton("Refresh")
        self.refresh_btn.clicked.connect(self.refresh_requested.emit)
        hdr_lay.addWidget(self.refresh_btn)

        outer.addWidget(hdr)

        body = QVBoxLayout()
        body.setContentsMargins(12, 10, 12, 12)
        body.setSpacing(8)

        filter_row = QHBoxLayout()
        filter_row.setSpacing(5)
        self.filter_buttons: dict[str, QPushButton] = {}
        for f in PERIPH_FILTERS:
            btn = QPushButton("All Slots" if f == "ALL" else f)
            btn.setObjectName("ToggleTabBtn")
            btn.setCheckable(True)
            btn.setChecked(f == "ALL")
            btn.clicked.connect(lambda _chk, name=f: self._set_filter(name))
            self.filter_buttons[f] = btn
            filter_row.addWidget(btn)
        filter_row.addStretch(1)
        body.addLayout(filter_row)

        self.empty_label = QLabel("Start the simulation to inspect live hardware register values.")
        self.empty_label.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.empty_label.setStyleSheet("color: #98a9c0; padding: 18px;")
        body.addWidget(self.empty_label)

        self.table = QTableWidget(0, 7)
        self.table.setHorizontalHeaderLabels(
            ["Name", "Address", "Peripheral", "Access", "Hex Value", "Binary (31:0)", "Action"]
        )
        self.table.setAlternatingRowColors(True)
        self.table.setEditTriggers(QAbstractItemView.EditTrigger.NoEditTriggers)
        self.table.setSelectionBehavior(QAbstractItemView.SelectionBehavior.SelectRows)
        self.table.verticalHeader().setVisible(False)
        self.table.verticalHeader().setDefaultSectionSize(28)
        self.table.setMinimumHeight(340)

        header = self.table.horizontalHeader()
        for col in (0, 1, 2, 3, 4, 6):
            header.setSectionResizeMode(col, QHeaderView.ResizeMode.Interactive)
        header.setSectionResizeMode(5, QHeaderView.ResizeMode.Stretch)

        self.table.hide()
        body.addWidget(self.table, stretch=1)
        outer.addLayout(body, stretch=1)
        self._sync_enabled()

    def set_running_state(self, is_running: bool, busy: bool) -> None:
        self._is_running = is_running
        self._busy = busy
        if not is_running and not self._all_registers:
            self.empty_label.setText("Start the simulation to inspect live hardware register values.")
        elif is_running and not self._all_registers:
            self.empty_label.setText("Click Refresh to query all 17 registers from the simulator.")
        self._sync_enabled()

    def _sync_enabled(self) -> None:
        self.refresh_btn.setEnabled(self._is_running and not self._busy)

    def _set_filter(self, name: str) -> None:
        self._active_filter = name
        for key, btn in self.filter_buttons.items():
            btn.setChecked(key == name)
        self._rebuild_table()

    def set_registers(self, registers: list[dict[str, Any]]) -> None:
        self._all_registers = list(registers)
        self.title_label.setText(f"Register Explorer ({len(self._all_registers)}/17)")
        self._rebuild_table()

    def _rebuild_table(self) -> None:
        if not self._all_registers:
            self.table.setRowCount(0)
            self.table.hide()
            self.empty_label.show()
            return

        rows = (
            self._all_registers
            if self._active_filter == "ALL"
            else [r for r in self._all_registers if r.get("peripheral") == self._active_filter]
        )

        self.empty_label.hide()
        self.table.show()
        self.table.setRowCount(len(rows))
        mono_font = QFont("Consolas", 9)

        for row_idx, reg in enumerate(rows):
            addr_val = int(reg.get("address", 0))
            val_num = int(reg.get("value", 0))
            hex_addr = str(reg.get("hex_address") or format_hex32(addr_val))
            hex_val = str(reg.get("hex_value") or format_hex32(val_num))
            access = str(reg.get("access", "RW"))
            name = str(reg.get("name", ""))
            periph = str(reg.get("peripheral", ""))

            name_item = QTableWidgetItem(name)
            name_item.setFont(mono_font)
            addr_item = QTableWidgetItem(hex_addr)
            addr_item.setFont(mono_font)
            periph_item = QTableWidgetItem(periph)
            acc_item = QTableWidgetItem(access)
            acc_item.setTextAlignment(Qt.AlignmentFlag.AlignCenter)
            val_item = QTableWidgetItem(hex_val)
            val_item.setFont(mono_font)
            bin_item = QTableWidgetItem(format_bin32_grouped(val_num))
            bin_item.setFont(mono_font)

            self.table.setItem(row_idx, 0, name_item)
            self.table.setItem(row_idx, 1, addr_item)
            self.table.setItem(row_idx, 2, periph_item)
            self.table.setItem(row_idx, 3, acc_item)
            self.table.setItem(row_idx, 4, val_item)
            self.table.setItem(row_idx, 5, bin_item)

            load_btn = QPushButton("Load")
            load_btn.setStyleSheet("padding: 2px 8px; font-size: 11px;")
            default_mode = "READ" if access == "RO" else "WRITE"
            load_btn.clicked.connect(
                lambda _chk=False, a=hex_addr, v=hex_val, m=default_mode: self.register_selected.emit(a, v, m)
            )
            self.table.setCellWidget(row_idx, 6, load_btn)

        for col in (0, 1, 2, 3, 4, 6):
            self.table.resizeColumnToContents(col)
            self.table.setColumnWidth(col, self.table.columnWidth(col) + 12)
