"""Section F: AXI4-Lite Transaction History Panel."""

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


class TransactionHistoryPanel(QFrame):
    """Displays completed AXI4-Lite transactions in reverse chronological order."""

    replay_selected = Signal(dict)

    def __init__(self, max_rows: int = 150, parent=None) -> None:
        super().__init__(parent)
        self.setObjectName("SectionCard")
        self._max_rows = max_rows
        self._records: list[dict[str, Any]] = []

        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        hdr = QFrame()
        hdr.setObjectName("SectionHeader")
        hdr.setSizePolicy(QSizePolicy.Policy.Preferred, QSizePolicy.Policy.Fixed)
        hdr_lay = QHBoxLayout(hdr)
        hdr_lay.setContentsMargins(12, 8, 12, 8)
        t_box = QVBoxLayout()
        t_box.setSpacing(1)
        self.title_label = QLabel("Transaction History (0)")
        self.title_label.setObjectName("PanelTitle")
        sub = QLabel("Completed AXI4-Lite read/write transfers (click row to load into AXI Driver)")
        sub.setObjectName("PanelSubtitle")
        t_box.addWidget(self.title_label)
        t_box.addWidget(sub)
        hdr_lay.addLayout(t_box, stretch=1)

        self.clear_btn = QPushButton("Clear")
        self.clear_btn.setEnabled(False)
        self.clear_btn.clicked.connect(self.clear)
        hdr_lay.addWidget(self.clear_btn)
        outer.addWidget(hdr)

        body = QVBoxLayout()
        body.setContentsMargins(12, 10, 12, 12)
        body.setSpacing(6)

        self.table = QTableWidget(0, 8)
        self.table.setHorizontalHeaderLabels(
            ["#", "Type", "Address", "Data", "Params", "Resp", "Cycles", "Sim Time"]
        )
        self.table.setAlternatingRowColors(True)
        self.table.setEditTriggers(QAbstractItemView.EditTrigger.NoEditTriggers)
        self.table.setSelectionBehavior(QAbstractItemView.SelectionBehavior.SelectRows)
        self.table.verticalHeader().setVisible(False)
        self.table.verticalHeader().setDefaultSectionSize(25)
        self.table.setMinimumHeight(210)
        self.table.cellClicked.connect(self._on_row_clicked)

        header = self.table.horizontalHeader()
        for col in range(8):
            header.setSectionResizeMode(
                col,
                QHeaderView.ResizeMode.Stretch if col in (2, 4) else QHeaderView.ResizeMode.Interactive,
            )

        body.addWidget(self.table, stretch=1)
        outer.addLayout(body, stretch=1)

    def append_record(self, record: dict[str, Any]) -> None:
        self._records.insert(0, record)
        if len(self._records) > self._max_rows:
            self._records = self._records[: self._max_rows]
        self._render()

    def clear(self) -> None:
        self._records.clear()
        self._render()

    def count(self) -> int:
        return len(self._records)

    def _on_row_clicked(self, row: int, _col: int) -> None:
        if 0 <= row < len(self._records):
            self.replay_selected.emit(self._records[row])

    def _render(self) -> None:
        self.title_label.setText(f"Transaction History ({len(self._records)})")
        self.clear_btn.setEnabled(len(self._records) > 0)
        self.table.setRowCount(len(self._records))
        mono = QFont("Consolas", 10)

        for r, item in enumerate(self._records):
            direction = str(item["direction"])
            reg = item.get("register")
            addr_text = f"{item['hex_address']} ({reg})" if reg else str(item["hex_address"])
            if direction == "WRITE":
                params = (
                    f"strb=0x{int(item.get('wstrb', 0xF)):X} "
                    f"skew={item.get('aw_w_skew', 0)} bdel={item.get('ready_delay', 0)}"
                )
            else:
                params = f"rdel={item.get('ready_delay', 0)}"

            cells = [
                str(item["id"]),
                direction,
                addr_text,
                str(item["hex_data"]),
                params,
                str(item["resp_name"]),
                str(item["cycles"]),
                f"{item['sim_time_ns']} ns",
            ]
            for c, txt in enumerate(cells):
                twi = QTableWidgetItem(txt)
                twi.setFont(mono)
                if c in (0, 1, 5, 6):
                    twi.setTextAlignment(Qt.AlignmentFlag.AlignCenter)
                self.table.setItem(r, c, twi)

        for col in (0, 1, 3, 5, 6, 7):
            self.table.resizeColumnToContents(col)
            self.table.setColumnWidth(col, self.table.columnWidth(col) + 12)
