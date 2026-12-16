"""Background QThread WebSocket listener for FastAPI /ws/events."""

from __future__ import annotations

import json
import threading
import time
from typing import Any

from PySide6.QtCore import QObject, QThread, Signal
from websockets.sync.client import connect as ws_connect


class WsListenerThread(QThread):
    """Maintains a persistent WebSocket subscription with backoff reconnection."""

    state_changed = Signal(str)  # connecting | connected | reconnecting | disconnected
    event_received = Signal(dict)

    def __init__(self, ws_url: str, parent: QObject | None = None) -> None:
        super().__init__(parent)
        self._ws_url = ws_url
        self._stop_event = threading.Event()
        self._reconnect_event = threading.Event()
        self._url_lock = threading.Lock()
        self._active_ws: Any = None

    def set_url(self, ws_url: str) -> None:
        with self._url_lock:
            self._ws_url = ws_url
        self.trigger_reconnect()

    def trigger_reconnect(self) -> None:
        ws = self._active_ws
        if ws is not None:
            try:
                ws.close()
            except Exception:
                pass
        self._reconnect_event.set()

    def stop(self) -> None:
        self._stop_event.set()
        self._reconnect_event.set()
        ws = self._active_ws
        if ws is not None:
            try:
                ws.close()
            except Exception:
                pass

    def run(self) -> None:
        attempts = 0
        while not self._stop_event.is_set():
            with self._url_lock:
                url = self._ws_url

            self.state_changed.emit("reconnecting" if attempts > 0 else "connecting")
            try:
                with ws_connect(url, open_timeout=3.0, close_timeout=1.0) as ws:
                    self._active_ws = ws
                    attempts = 0
                    self.state_changed.emit("connected")

                    while not self._stop_event.is_set() and not self._reconnect_event.is_set():
                        try:
                            raw = ws.recv(timeout=0.5)
                        except TimeoutError:
                            continue
                        if raw is None:
                            break
                        try:
                            payload = json.loads(raw)
                            if isinstance(payload, dict):
                                self.event_received.emit(payload)
                        except json.JSONDecodeError:
                            continue
            except Exception:
                pass
            finally:
                self._active_ws = None

            if self._stop_event.is_set():
                break

            self.state_changed.emit("disconnected")
            if self._reconnect_event.is_set():
                self._reconnect_event.clear()
                attempts = 0
                continue

            delay_s = min(4.0, 0.6 + attempts * 0.5)
            attempts += 1
            deadline = time.monotonic() + delay_s
            while not self._stop_event.is_set() and not self._reconnect_event.is_set():
                if time.monotonic() >= deadline:
                    break
                time.sleep(0.1)
