# AXI4-Lite SoC Explorer — PySide6 Desktop Application

## 1. Overview

Phase 3 adds a native desktop interface in `desktop/` using **PySide6**. Just like the React web dashboard, the desktop client communicates only with the FastAPI backend over HTTP REST and `/ws/events` WebSocket. It never imports `cocotb`, starts a second simulator, or hardcodes register state.

---

## 2. Threading & Client Design

```text
+-------------------------------------------------------------------+
|  ExplorerMainWindow (desktop/main_window.py) — Qt GUI Thread      |
|  - Dark QSS styling (desktop/theme.py)                            |
|  - Modular panels A..G inside QScrollArea                         |
|  - Single-flight `_busy` flag blocks overlapping commands         |
+-------------------------------------------------------------------+
        | Interactive RPCs          | 2.5s Heartbeat       ^ /ws/events
        v (ApiWorkerThread)         v (ApiWorkerThread)    | (WsListenerThread)
+-----------------------------------+   +---------------------------+
| SocApiClient (httpx.Client)       |   | websockets.sync.client    |
| GET/POST /api/*                   |   | Backoff auto-reconnect    |
+-----------------------------------+   +---------------------------+
```

- **Off-thread REST execution**: Every command (`start`, `stop`, `reset`, `step`, `axi_read`, `axi_write`, `set_gpio_inputs`, `configure_counter`, `clear_w1c`, `refresh_all`) runs inside an `ApiWorkerThread` (`QThread`), keeping the UI window responsive during long `4500+`-cycle simulation steps.
- **Non-blocking heartbeat**: Every `2500 ms`, a background `ApiWorkerThread` checks `GET /api/status` to detect backend restarts cleanly.
- **WebSocket thread**: `WsListenerThread` listens on `/ws/events` with a `0.5 s` receive timeout, exponential backoff reconnects, a manual `Reconnect WS` button, and clean thread shutdown in `closeEvent`.

---

## 3. Desktop Files

| File | Responsibility |
| :--- | :--- |
| `desktop/main.py` | CLI entrypoint (`--backend-url` / `AXI_EXPLORER_BACKEND_URL`) applying `DARK_STYLESHEET` and launching `ExplorerMainWindow`. |
| `desktop/main_window.py` | Window layout, worker lifecycle management, `_busy` lock, heartbeat timer, and WebSocket event dispatch. |
| `desktop/api_client.py` | `SocApiClient`, `ApiClientError`, `normalize_base_url()`, `build_ws_url()`, and `ApiWorkerThread`. |
| `desktop/ws_client.py` | Background `WsListenerThread` streaming `/ws/events`. |
| `desktop/formatters.py` | `format_hex32`, `format_bin32_grouped`, `parse_uint32_input`, `format_sim_time`, and `resp_tone`. |
| `desktop/theme.py` | Dark QSS theme (`DARK_STYLESHEET`) and status pill helper (`badge_stylesheet`). |
| `desktop/widgets/control_bar.py` | **Section A**: Start/Stop/Reset/Step/Refresh, backend URL switcher, API/WS/SIM/IRQ badges, metrics, and error banner. |
| `desktop/widgets/axi_panel.py` | **Section B**: Read/Write driver with presets, 32-bit validation, `WSTRB[3:0]`, skew, ready delay, timeout, and result card. |
| `desktop/widgets/register_panel.py` | **Section C**: 17-register table with peripheral filters, hex/binary display, and `Load` action. |
| `desktop/widgets/gpio_panel.py` | **Section D**: Interactive 32-bit `gpio_in` toggles, `settle_cycles`, `gpio_in` vs synchronized `GPIO_IN`, `gpio_out`, and `gpio_oe`. |
| `desktop/widgets/counter_panel.py` | **Section E**: Counter threshold/mode config, `+1`/`+5` clock step, `Clear OVF_STICKY (W1C)`, live `COUNT`, and `irq_out` indicator. |
| `desktop/widgets/history_panel.py` | **Section F**: AXI transaction history table with clear and click-to-load replay. |
| `desktop/widgets/event_log_panel.py` | **Section G**: Live `/ws/events` monitor with category filters (`ALL`, `AXI`, `REGISTER`, `GPIO_IRQ`, `LIFECYCLE`, `ERROR`). |
| `desktop/tests/test_desktop.py` | Unit + live integration tests verifying all sections, WebSocket streaming, disconnect/reconnect recovery, and off-thread GUI responsiveness. |

---

## 4. Launch & Verification Commands

```powershell
# Install desktop packages into .venv
.\.venv\Scripts\python.exe -m pip install -r desktop\requirements.txt

# Launch desktop UI (with FastAPI backend running on port 8000)
.\.venv\Scripts\python.exe desktop\main.py --backend-url http://127.0.0.1:8000

# Run desktop tests
.\.venv\Scripts\python.exe -m pytest -v desktop\tests
```

---

## 5. Known Limitations

- **Live panel refreshes execute AXI reads**: Refreshing invokes `/api/registers`, `/api/gpio`, and `/api/interrupt`, advancing the hardware transaction counter and emitting `axi_read` events on `/ws/events`.
- **In-memory log & history caps**: Up to `200` WebSocket events and `150` transaction history rows are retained in memory.
- **Requires running backend**: The desktop application connects to an externally started FastAPI backend process.
- **Window sizing**: Minimum size is `1024x680` inside a scroll container, designed for laptop/desktop displays (`>= 1280x800`).
