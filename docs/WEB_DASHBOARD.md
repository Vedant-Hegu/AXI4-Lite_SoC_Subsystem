# AXI4-Lite SoC Explorer — Interactive Web Dashboard

## 1. Overview

I built the browser dashboard in `frontend/` using **React 19**, **TypeScript**, and **Vite** to drive the FastAPI backend (`backend/main.py`) visually without duplicating simulator state on the client. All displayed register values, GPIO pins, counter readings, and interrupt flags come directly from live API responses and `/ws/events` WebSocket messages.

---

## 2. Frontend File Structure

| File | Role |
| :--- | :--- |
| `frontend/src/types/api.ts` | TypeScript interfaces matching the FastAPI request and response schemas. |
| `frontend/src/utils/format.ts` | 32-bit hex and grouped binary formatters (`formatHex32`, `formatBin32Grouped`), unsigned 32-bit hex/decimal validation (`parseUint32Input`), and response badges. |
| `frontend/src/api/client.ts` | `socApi` fetch client targeting `/api/*` and `buildEventsWsUrl()` resolving `/ws/events`. |
| `frontend/src/hooks/useEventSocket.ts` | WebSocket hook maintaining live `/ws/events` connection with exponential backoff reconnection and a `200`-entry ring buffer. |
| `frontend/src/components/SimulationControlBar.tsx` | **Section A — Simulation Control**: Start, Stop, Reset SoC, Step clocks, Refresh State, live PID/time/transaction metrics, API/WS/IRQ badges, and dismissible error banner. |
| `frontend/src/components/AxiTransactionPanel.tsx` | **Section B — AXI4-Lite Transaction Driver**: Read/Write toggle, register presets, 32-bit validation, 4-bit `WSTRB` buttons, `aw_w_skew`, `bready_delay`/`rready_delay`, timeout, `prot`, and result summary. |
| `frontend/src/components/RegisterExplorerPanel.tsx` | **Section C — Register Explorer**: Live 17-register table across Slots 0–2 with slot filters, hex + 32-bit grouped binary display, and click-to-load into the AXI Driver. |
| `frontend/src/components/GpioPanel.tsx` | **Section D — GPIO Panel**: 32-bit interactive `gpio_in` pin grid, `settle_cycles` selector (to observe 2-stage synchronizer latency vs `GPIO_IN @ 0x0208`), plus `gpio_out` and `gpio_oe` displays. |
| `frontend/src/components/CounterInterruptPanel.tsx` | **Section E — Counter & Interrupt**: `THRESHOLD` + `ENABLE`/`AUTO_RELOAD`/`IRQ_EN`/`SOFT_RST` configuration, `+1`/`+5` clock stepping, `Clear OVF_STICKY (W1C)`, live `COUNT`, `MATCH_COUNT`, and `irq_out`. |
| `frontend/src/components/TransactionHistoryPanel.tsx` | **Section F — Transaction History**: Completed AXI transfers with parameters, responses, cycle counts, simulation time, Clear button, and click-to-load replay. |
| `frontend/src/components/LiveEventLogPanel.tsx` | **Section G — Live Event Log**: Filtered `/ws/events` stream (`ALL`, `AXI`, `REGISTER`, `GPIO_IRQ`, `LIFECYCLE`, `ERROR`) and Clear button. |
| `frontend/src/App.tsx` | Top-level state coordination, `opLockRef` single-flight guard preventing overlapping `409` calls, and `2500 ms` `/api/status` heartbeat disconnect/reconnect handling. |

---

## 3. Vite Proxy Configuration

`frontend/vite.config.ts` forwards `/api` to `http://127.0.0.1:8000` and `/ws` to `ws://127.0.0.1:8000` (`ws: true`), configurable via `VITE_API_TARGET` or `VITE_API_BASE`. Using single-origin relative URLs keeps development simple and avoids CORS preflight overhead.

---

## 4. Launch & Verification Commands

```powershell
# Install dependencies (run once in frontend/)
Set-Location frontend
npm.cmd install

# Start Vite dev server (requires FastAPI backend on port 8000)
npm.cmd run dev -- --host 127.0.0.1 --port 5173

# Typecheck, production build & Vitest unit tests
npm.cmd run build
npm.cmd test
```

---

## 5. Known Limitations

- **Panel refreshes issue live AXI reads**: Refreshing all panels runs `GET /api/registers` (`17` reads), `GET /api/gpio` (`4` reads), and `GET /api/interrupt` (`2` reads), which increments the hardware transaction counter and pushes `axi_read` events over `/ws/events`.
- **200-event log window**: `useEventSocket` retains the latest `200` events in memory, so heavy register refresh bursts can push earlier startup events out of the log view.
- **No synthetic waveform viewer**: Only real simulation state returned by Cocotb + Icarus Verilog is displayed.
- **Viewport layout**: Multi-column grids stack vertically below `1180px` width and are designed primarily for laptop/desktop screens.
