# AXI4-Lite SoC Explorer — Simulation Backend Reference

## 1. Requirements & Setup

The backend relies on:
- **Icarus Verilog** (`iverilog` / `vvp` `13.0` on `PATH`)
- **Python `3.13`** inside `.venv`

Packages in `backend/requirements.txt`:
`cocotb>=2.1.0`, `find_libpython>=0.5.0`, `fastapi>=0.168.0`, `uvicorn[standard]>=0.57.0`, `httpx>=0.28.0`, `websockets>=15.0.0`, `pytest>=9.0.0`.

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r backend\requirements.txt
```

---

## 2. Backend Modules

| File | What I Implemented |
| :--- | :--- |
| `backend/axi4_lite_driver.py` | Reusable Cocotb `AXI4LiteMaster` coroutine driver supporting `aw_w_skew` (`-32..+32`), `bready_delay`, `rready_delay`, `wstrb`, `prot`, `timeout_cycles`, `reset`, `step`, and `AXITimeoutError`. |
| `backend/sim_worker.py` | Persistent `@cocotb.test()` loop (`explorer_worker`) generating a `10 ns` `aclk` clock and decoding stdin JSON commands (`stop`, `ping`, `reset`, `step`, `write`, `read`, `set_gpio_in`, `pins`), writing `@@RPC@@` responses to stdout. |
| `backend/soc_controller.py` | `AXI4LiteSoCController` compiling `sim/explorer_build/sim.vvp` via `cocotb_tools.runner`, managing child-process lifecycle (`STOPPED`, `STARTING`, `RUNNING`, `ERROR`), validating 32-bit unsigned inputs, enforcing single-flight locking, and publishing WebSocket events. |
| `backend/main.py` | FastAPI server exposing all REST routes, `IntLike` hex/int Pydantic validation, CORS middleware, lifespan process cleanup, and `/ws/events`. |

---

## 3. Launching the Backend

Run from the project root (`AXI4_Lite_Project/`):
```powershell
.\.venv\Scripts\python.exe -m uvicorn backend.main:app --host 127.0.0.1 --port 8000
```

FastAPI interactive docs are served at `http://127.0.0.1:8000/docs` while running.

---

## 4. Python Controller Example (`AXI4LiteSoCController`)

```python
from backend.soc_controller import AXI4LiteSoCController

ctrl = AXI4LiteSoCController()
ctrl.start_simulation()
ctrl.reset_soc(cycles=4)
ctrl.write_register(0x00000000, 0xCAFEBABE, wstrb=0xF, aw_w_skew=2)
res = ctrl.read_register(0x00000000)
ctrl.set_gpio_inputs(0xCAFE5A5A, settle_cycles=3)
gpio = ctrl.read_gpio_outputs()
ctrl.configure_counter(threshold=4, enable=True, auto_reload=False, irq_en=True, soft_rst=True)
irq = ctrl.read_interrupt_status()
ctrl.stop_simulation()
```

---

## 5. REST & WebSocket Endpoints

| Endpoint | Purpose | Payload / Notes |
| :--- | :--- | :--- |
| `GET /api/status` | State, `alive`, `pid`, `sim_time_ns`, `txn_count`, `busy`, `pins`, `last_error` | Lock-free snapshot |
| `POST /api/simulation/start` | Compile if needed & start `vvp` | Returns `SimStatus` |
| `POST /api/simulation/stop` | Cleanly exit simulator | Returns `SimStatus` |
| `POST /api/simulation/reset` | Pulse `aresetn = 0` | `{"cycles": 4}` |
| `POST /api/simulation/step` | Advance rising clocks (`1..100000`) | `{"cycles": 10}` |
| `POST /api/axi/read` | Execute AXI read | `{"address": "0x00000000", "rready_delay": 0, "timeout_cycles": 64, "prot": 0}` |
| `POST /api/axi/write` | Execute AXI write | `{"address": "0x00000000", "data": "0x12345678", "wstrb": 15, "aw_w_skew": 0, "bready_delay": 0, "timeout_cycles": 64, "prot": 0}` |
| `GET /api/registers` | Live AXI readback of all 17 registers | Returns `count`, `registers`, `status` |
| `GET /api/gpio` | External GPIO pins + `GPIO_*` registers | Returns pins and registers |
| `POST /api/gpio/inputs` | Drive `gpio_in` and optionally step clocks | `{"value": "0xCAFE5A5A", "settle_cycles": 3}` |
| `POST /api/counter/configure` | Program `THRESHOLD` + `CTRL` | `{"threshold": 4, "enable": true, "auto_reload": false, "irq_en": true, "soft_rst": true}` |
| `GET /api/interrupt` | Read `STATUS`, `COUNT`, and `irq_out` | Decodes `running`, `ovf_sticky`, `irq_pending`, `match_count` |
| `WS /ws/events` | Real-time simulation event stream | Initial `status_snapshot` + live lifecycle, AXI, GPIO, IRQ, timeout & error events |

### HTTP Error Mapping
- `400`: Invalid integer/hex string or parameter bounds (`ValidationError`)
- `409`: Stopped simulator, already running, or overlapping RPC (`SimulationNotRunningError`, `SimulationAlreadyRunningError`, `ConcurrentCommandError`)
- `504`: Watchdog RPC timeout or AXI bus timeout (`SimulationTimeoutError`)
- `500`: Unexpected `vvp` subprocess exit (`SimulationCrashError`)

---

## 6. Testing

```powershell
.\.venv\Scripts\python.exe -m pytest -v backend\tests
```
