"""REST API client and QThread workers for talking to the FastAPI SoC backend."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Callable
from urllib.parse import urlparse

import httpx
from PySide6.QtCore import QObject, QThread, Signal


class ApiClientError(RuntimeError):
    """Raised on HTTP errors or unreachable FastAPI backend."""

    def __init__(self, status_code: int, detail: str) -> None:
        super().__init__(detail)
        self.status_code = status_code
        self.detail = detail

    @property
    def is_connection_error(self) -> bool:
        return self.status_code == 0 or self.status_code == 502


def normalize_base_url(base_url: str) -> str:
    cleaned = base_url.strip().rstrip("/")
    if not cleaned:
        return "http://127.0.0.1:8000"
    if "://" not in cleaned:
        cleaned = f"http://{cleaned}"
    return cleaned


def build_ws_url(base_url: str) -> str:
    parsed = urlparse(normalize_base_url(base_url))
    scheme = "wss" if parsed.scheme == "https" else "ws"
    return f"{scheme}://{parsed.netloc}/ws/events"


class SocApiClient:
    """Synchronous HTTP client backed by httpx.Client; run inside QThread workers."""

    def __init__(self, base_url: str = "http://127.0.0.1:8000", timeout_s: float = 15.0) -> None:
        self.base_url = normalize_base_url(base_url)
        self.timeout_s = float(timeout_s)

    def _request(self, method: str, path: str, json_body: dict[str, Any] | None = None) -> dict[str, Any]:
        url = f"{self.base_url}{path}"
        try:
            with httpx.Client(timeout=self.timeout_s) as client:
                resp = client.request(method, url, json=json_body)
        except httpx.RequestError as exc:
            raise ApiClientError(0, f"Backend unreachable ({self.base_url}): {exc}") from exc

        try:
            payload = resp.json()
        except ValueError:
            payload = None

        if not resp.is_success:
            if isinstance(payload, dict) and isinstance(payload.get("detail"), str):
                detail = payload["detail"]
            else:
                detail = f"HTTP {resp.status_code} {resp.reason_phrase}"
            raise ApiClientError(resp.status_code, detail)

        if not isinstance(payload, dict):
            raise ApiClientError(resp.status_code, "Unexpected non-JSON object response")
        return payload

    def get_status(self) -> dict[str, Any]:
        return self._request("GET", "/api/status")

    def start_simulation(self) -> dict[str, Any]:
        return self._request("POST", "/api/simulation/start")

    def stop_simulation(self) -> dict[str, Any]:
        return self._request("POST", "/api/simulation/stop")

    def reset_soc(self, cycles: int = 4) -> dict[str, Any]:
        return self._request("POST", "/api/simulation/reset", {"cycles": cycles})

    def step_cycles(self, cycles: int = 1) -> dict[str, Any]:
        return self._request("POST", "/api/simulation/step", {"cycles": cycles})

    def axi_read(
        self,
        address: str | int,
        rready_delay: int = 0,
        timeout_cycles: int = 64,
        prot: int = 0,
    ) -> dict[str, Any]:
        return self._request(
            "POST",
            "/api/axi/read",
            {
                "address": address,
                "rready_delay": rready_delay,
                "timeout_cycles": timeout_cycles,
                "prot": prot,
            },
        )

    def axi_write(
        self,
        address: str | int,
        data: str | int,
        wstrb: int = 0xF,
        aw_w_skew: int = 0,
        bready_delay: int = 0,
        timeout_cycles: int = 64,
        prot: int = 0,
    ) -> dict[str, Any]:
        return self._request(
            "POST",
            "/api/axi/write",
            {
                "address": address,
                "data": data,
                "wstrb": wstrb,
                "aw_w_skew": aw_w_skew,
                "bready_delay": bready_delay,
                "timeout_cycles": timeout_cycles,
                "prot": prot,
            },
        )

    def get_registers(self) -> dict[str, Any]:
        return self._request("GET", "/api/registers")

    def get_gpio(self) -> dict[str, Any]:
        return self._request("GET", "/api/gpio")

    def set_gpio_inputs(self, value: str | int, settle_cycles: int = 2) -> dict[str, Any]:
        return self._request(
            "POST",
            "/api/gpio/inputs",
            {"value": value, "settle_cycles": settle_cycles},
        )

    def configure_counter(
        self,
        threshold: str | int,
        enable: bool = True,
        auto_reload: bool = False,
        irq_en: bool = True,
        soft_rst: bool = True,
    ) -> dict[str, Any]:
        return self._request(
            "POST",
            "/api/counter/configure",
            {
                "threshold": threshold,
                "enable": enable,
                "auto_reload": auto_reload,
                "irq_en": irq_en,
                "soft_rst": soft_rst,
            },
        )

    def get_interrupt_status(self) -> dict[str, Any]:
        return self._request("GET", "/api/interrupt")

    def fetch_live_snapshot(self) -> dict[str, Any]:
        """Sequentially query registers, GPIO, and interrupt status via backend."""
        regs = self.get_registers()
        gpio = self.get_gpio()
        irq = self.get_interrupt_status()
        return {
            "status": regs.get("status"),
            "registers": regs.get("registers", []),
            "gpio": gpio,
            "interrupt": irq,
        }


@dataclass
class WorkerResult:
    op_name: str
    payload: Any


class ApiWorkerThread(QThread):
    """Runs a single blocking API workflow off the Qt GUI thread."""

    succeeded = Signal(object)
    failed = Signal(str, int, str)  # op_name, status_code, detail

    def __init__(
        self,
        op_name: str,
        fn: Callable[[], Any],
        parent: QObject | None = None,
    ) -> None:
        super().__init__(parent)
        self._op_name = op_name
        self._fn = fn

    def run(self) -> None:
        try:
            result = self._fn()
            self.succeeded.emit(WorkerResult(self._op_name, result))
        except ApiClientError as exc:
            self.failed.emit(self._op_name, exc.status_code, exc.detail)
        except Exception as exc:  # pragma: no cover - defensive fallback
            self.failed.emit(self._op_name, -1, str(exc))
