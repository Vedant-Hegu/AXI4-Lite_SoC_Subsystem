# AXI4-Lite SoC Explorer

I designed and built a 32-bit **AXI4-Lite SoC Subsystem** in Verilog and paired it with an interactive **Cocotb + Icarus Verilog** simulation backend, a **React + TypeScript** web dashboard, and a **PySide6** desktop application. Instead of rewriting hardware behavior in software mocks, both user interfaces talk over REST and WebSocket to a live Verilog simulation of `axi4_lite_soc_top`.

---

## What the Project Does

At the hardware level, the SoC exposes one 5-channel AXI4-Lite slave interface (`axi4_lite_soc_top`) connected to three 256-byte memory-mapped slots: a general-purpose register bank (`reg_bank`), a control/status and hardware timer peripheral (`ctrl_status_regs`), and a 32-bit GPIO peripheral (`gpio_periph`) with two-stage input synchronization. Reads and writes outside mapped slots return `DECERR` (`2'b11`) with deterministic fault data (`32'hDEAD_BEEF`), while misaligned, out-of-range, or read-only write accesses inside mapped slots return `SLVERR` (`2'b10`).

At the software level, a persistent Cocotb + Icarus Verilog subprocess keeps the simulated SoC alive across interactive requests. Any write, masked `WSTRB` transfer, `AW`/`W` skew change, GPIO pin toggle, timer configuration, or reset sent from either GUI drives the actual Verilog top-level signals and streams live results back over FastAPI and `/ws/events`.

---

## Main Features

- **7 synthesizable Verilog modules** (`-g2005 -Wall`, zero compiler warnings, zero inferred latches in Yosys `0.66`).
- **Independent AXI4-Lite channels**: `AW` and `W` channels accept data in either order (`AW`-first, `W`-first, or simultaneous) and read/write channels operate concurrently.
- **Byte-lane `WSTRB` & fault differentiation**: Supports full, zero (`4'b0000` no-op), and partial byte writes, plus distinct `OKAY`, `SLVERR`, and `DECERR` responses (`EXOKAY` sanitized to `SLVERR`).
- **Two-stage GPIO synchronizer**: External `gpio_in[31:0]` passes through `gpio_in_meta` -> `gpio_in_sync` clocked by `aclk` with `ASYNC_REG = "TRUE"`.
- **Programmable counter & W1C interrupts**: Supports threshold matching, one-shot and auto-reload modes, `IRQ_EN` masking, `SOFT_RST`, saturating `MATCH_COUNT`, and write-one-to-clear (`W1C`) status flags.
- **10 self-checking Verilog testbenches**: Includes a passive protocol monitor, 52-bin functional coverage tracker, FIFO-based transaction scoreboard, deterministic seeded randomized stress (`0x20261215`), and a simulation-only wait-state/hang wrapper.
- **Persistent simulation backend**: Keeps one `vvp` + Cocotb process parked between API calls with zero clock drift and single-flight command locking.
- **Two live UI clients**: A React + TypeScript + Vite web dashboard and a PySide6 `QThread`-based desktop explorer sharing the exact same backend.

---

## System Architecture

```text
React Web UI ─────┐
                  ├── FastAPI Backend ── Python Controller
PySide6 Desktop ──┘                         │
                                            v
                                   Cocotb + Icarus (`vvp`)
                                            │
                                            v
                                 Verilog SoC (`axi4_lite_soc_top`)
```

---

## RTL Architecture & Module Descriptions

| Module | Source | Role in the SoC |
| :--- | :--- | :--- |
| `axi4_lite_slave_if` | [axi4_lite_slave_if.v](rtl/axi4_lite_slave_if.v) | Converts 5-channel AXI4-Lite handshakes into separate internal write/read register buses; captures `AW` and `W` independently, holds `reg_wr_*` / `reg_rd_*` steady across peripheral wait states, keeps `B` and `R` outputs stable under `BREADY`/`RREADY` stalls, and turns `EXOKAY` into `SLVERR`. |
| `addr_decoder` | [addr_decoder.v](rtl/addr_decoder.v) | Combinationally decodes write and read addresses independently across Slots 0–2, slices local `[7:0]` byte offsets, gates peripheral enables with `wr_en`/`rd_en`, and asserts `wr_decerr`/`rd_decerr` on unmapped addresses. |
| `reg_bank` | [reg_bank.v](rtl/reg_bank.v) | Implements 8 x 32-bit `RW` registers (`0x00`..`0x1C`) with per-byte `WSTRB`, asynchronous active-low reset (`aresetn`), and `SLVERR` on unaligned or out-of-range offsets. |
| `ctrl_status_regs` | [ctrl_status_regs.v](rtl/ctrl_status_regs.v) | Implements `CTRL`, `STATUS` (`RO`/`W1C`), `THRESHOLD`, `COUNT`, and `PERIPH_ID` (`0xA410_0100`), plus a 32-bit up-counter generating `irq_out`. |
| `gpio_periph` | [gpio_periph.v](rtl/gpio_periph.v) | Implements `GPIO_OUT`, `GPIO_OE`, a 2-stage `aclk` input synchronizer feeding `GPIO_IN`, and `SCRATCH`, returning `SLVERR` on writes to `GPIO_IN`. |
| `resp_router` | [resp_router.v](rtl/resp_router.v) | Multiplexes per-slot `ready`, `resp`, and `rd_data` back to `axi4_lite_slave_if`, injecting `DECERR` (`2'b11`) and `32'hDEAD_BEEF` on unmapped accesses. |
| `axi4_lite_soc_top` | [axi4_lite_soc_top.v](rtl/axi4_lite_soc_top.v) | Wires the slave interface, decoder, response router, and all three peripherals together and exposes `s_axi_*`, `gpio_in/out/oe`, and `irq_out`. |

For full signal definitions and internal bus timing rules, see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and [docs/PROJECT_SHOWCASE.md](docs/PROJECT_SHOWCASE.md).

---

## AXI4-Lite Register Map

| Address Range / Address | Register | Slot / Peripheral | Access | Reset Value | Description |
| :--- | :--- | :---: | :---: | :---: | :--- |
| `0x0000_0000` – `0x0000_001C` | `RB0` – `RB7` | 0 (`reg_bank`) | `RW` | `0x0000_0000` | Eight general-purpose 32-bit registers (`WSTRB` byte-writable) |
| `0x0000_0100` | `CTRL` | 1 (`ctrl_status_regs`) | `RW` | `0x0000_0000` | `[0] ENABLE`, `[1] AUTO_RELOAD`, `[2] IRQ_EN`, `[3] SOFT_RST` (reads `0`) |
| `0x0000_0104` | `STATUS` | 1 (`ctrl_status_regs`) | `RO/W1C` | `0x0000_0000` | `[0] RUNNING`, `[1] OVF_STICKY` (`W1C`), `[2] IRQ_PENDING`, `[15:8] MATCH_COUNT` |
| `0x0000_0108` | `THRESHOLD` | 1 (`ctrl_status_regs`) | `RW` | `0x0000_000F` | 32-bit counter match threshold |
| `0x0000_010C` | `COUNT` | 1 (`ctrl_status_regs`) | `RO` | `0x0000_0000` | Live 32-bit hardware counter (`SLVERR` on write) |
| `0x0000_0110` | `PERIPH_ID` | 1 (`ctrl_status_regs`) | `RO` | `0xA410_0100` | Constant ID register (`SLVERR` on write) |
| `0x0000_0200` | `GPIO_OUT` | 2 (`gpio_periph`) | `RW` | `0x0000_0000` | External `gpio_out[31:0]` output register |
| `0x0000_0204` | `GPIO_OE` | 2 (`gpio_periph`) | `RW` | `0x0000_0000` | Pin direction / output enable (`1` = out, `0` = input) |
| `0x0000_0208` | `GPIO_IN` | 2 (`gpio_periph`) | `RO` | `0x0000_0000` | 2-FF synchronized sample of `gpio_in[31:0]` (`SLVERR` on write) |
| `0x0000_020C` | `SCRATCH` | 2 (`gpio_periph`) | `RW` | `0x0000_0000` | General-purpose 32-bit scratchpad register |
| `0x0000_0300` – `0xFFFF_FFFF` | — | Unmapped | — | `0xDEAD_BEEF` | Returns `DECERR` (`2'b11`) on reads and writes |

---

## Verification Methodology

1. **Passive Protocol Monitor ([axi4_lite_protocol_monitor.v](tb/axi4_lite_protocol_monitor.v))**: Checks `VALID` persistence until handshake, payload stability during wait cycles, `B`/`R` response stability under backpressure, single-outstanding rules, `EXOKAY` absence, reset `VALID=0`, and post-reset X/Z checks.
2. **Independent Transaction-Level Scoreboard ([axi4_lite_soc_ref_model.v](tb/axi4_lite_soc_ref_model.v))**: Observes only top-level pins using separate `AW`, `W`, pending-write, and pending-read FIFOs (`QUEUE_DEPTH = 16`) instead of duplicating the DUT FSM. Verified standalone against pipelined 0-wait, multi-wait, and fault-injected slaves in [tb_axi4_lite_scoreboard.v](tb/tb_axi4_lite_scoreboard.v).
3. **Functional Coverage & Randomized Stress ([axi4_lite_coverage.v](tb/axi4_lite_coverage.v), [tb_axi4_lite_soc_rand_stress.v](tb/tb_axi4_lite_soc_rand_stress.v))**: Tracks `52` simulation bins across channel skew (`AW`-first, `W`-first, simultaneous), simultaneous reads/writes, `BREADY`/`RREADY` stalls, address boundary/error cases, `WSTRB` lanes, resets during idle and active channels, GPIO direction switches, and counter saturation (`MATCH_COUNT = 0xFF`) using deterministic seed `0x20261215`.
4. **Simulation-Only Wait-State Wrapper ([axi4_lite_soc_wait_wrapper.v](tb/axi4_lite_soc_wait_wrapper.v), [tb_axi4_lite_soc_wait.v](tb/tb_axi4_lite_soc_wait.v))**: Inserts configurable per-slot write/read stalls and wait-cycle poison (`0xBAAD_DEAD` / `EXOKAY`) plus hung-slave timeout tests without touching production RTL.

---

## Simulation Backend, Web Dashboard & Desktop App

- **Simulation Backend (`backend/`)**: [axi4_lite_driver.py](backend/axi4_lite_driver.py) drives individual AXI4-Lite transfers with configurable `aw_w_skew`, `wstrb`, `bready_delay`/`rready_delay`, `prot`, and `timeout_cycles`. [sim_worker.py](backend/sim_worker.py) parks inside `cmd_q.get()` between stdio JSON-RPC commands (`@@RPC@@`) so Icarus simulation time freezes cleanly between interactions. [soc_controller.py](backend/soc_controller.py) manages build (`sim/explorer_build/sim.vvp`), subprocess lifecycle, input validation, single-flight locking, and WebSocket event dispatch, exposed by [main.py](backend/main.py). See [docs/EXPLORER_ARCHITECTURE.md](docs/EXPLORER_ARCHITECTURE.md) and [docs/SIMULATION_BACKEND.md](docs/SIMULATION_BACKEND.md).
- **Web Dashboard (`frontend/`)**: Single-page React + TypeScript app proxying `/api/*` and `/ws/events` through Vite (`vite.config.ts`). It includes Simulation Control (Start/Stop/Reset/Step), AXI4-Lite Transaction Driver, 17-register Explorer with hex/grouped-binary display, 32-bit interactive GPIO panel showing 2-FF sync latency, Counter & Interrupt controls with W1C clear, Transaction History, and Live Event Log. See [docs/WEB_DASHBOARD.md](docs/WEB_DASHBOARD.md).
- **Desktop Application (`desktop/`)**: Native PySide6 interface connecting to the same FastAPI server. Interactive REST actions and `2.5 s` `/api/status` heartbeats execute inside `ApiWorkerThread` (`QThread`), and `/ws/events` runs on `WsListenerThread` so the GUI remains responsive during long simulation steps and recovers cleanly from backend restarts. See [docs/DESKTOP_APPLICATION.md](docs/DESKTOP_APPLICATION.md).

---

## Technology Stack

- **HDL & EDA**: IEEE 1364-2001/2005 Verilog, Icarus Verilog `13.0`, GTKWave, Yosys `0.66`
- **Simulation & Backend**: Python `3.13`, Cocotb `2.1.0` (`find_libpython 0.5.1`), FastAPI `0.168`, Uvicorn `0.57`, Pydantic `2.14`, `httpx`, `websockets`, `pytest`
- **Web Frontend**: React `19`, TypeScript `5.8`, Vite `6`, `lucide-react`, Vitest
- **Desktop Client**: PySide6 `6.12` (`QThread` workers + dark QSS styling)

---

## Actual Verification & Synthesis Results

| Layer | Command / Target | Latest Verified Outcome |
| :--- | :--- | :--- |
| Unit & System RTL (Icarus `13.0`) | `scripts/run_regression.ps1` | **`10/10` testbenches PASS**, `0` compile warnings (`-g2005 -Wall`), `0` errors |
| Directed System SoC | `tb_axi4_lite_soc_top` | `14/14` test groups (`111` txns), `493` cycles, `0` protocol violations |
| Randomized & Stress SoC | `tb_axi4_lite_soc_rand_stress` | Seed `0x20261215`: `657` wr + `651` rd txns (`5931` cycles), **`52/52` coverage bins**, `0` mismatches |
| Integrated Wait States | `tb_axi4_lite_soc_wait` | `8/8` tests (`1616` cycles, `wr_wait=391`, `rd_wait=286`, `3` watchdog catches) |
| Generic Synthesis | `yosys -l synth/synth.log -s synth/synth.ys` | **PASS** (`0` problems, `0` inferred latches, `346` RTL -> `2071` generic cells, `644` FFs) |
| Backend REST/WS/Controller | `pytest -v backend\tests` | **`8/8` tests PASS** (persistent PID reuse, WSTRB, skew, 2-FF GPIO, IRQ/W1C, timeouts, `409` lock) |
| Desktop PySide6 Client | `pytest -v desktop\tests` | **`2/2` tests PASS** (live lifecycle, WSTRB, GPIO, IRQ, WS, disconnect/reconnect, GUI responsiveness) |
| Web Frontend | `npm.cmd run build` & `npm.cmd test` | `tsc --noEmit && vite build` **PASS**; Vitest **`4/4` tests PASS** + live browser verification |

---

## Screenshots

### React + TypeScript Web Dashboard
Active simulation showing live Register Explorer updates, `0xCAFE5A5A` GPIO input synchronization, `gpio_out`/`gpio_oe` bit grids, and Counter `IRQ ASSERTED (1)`:
![AXI4-Lite SoC Explorer Web Dashboard Running](docs/screenshots/web_dashboard_running.png)

Stopped state & last `PERIPH_ID` AXI readback (`0xA4100100`, `RRESP: OKAY`):
![AXI4-Lite SoC Explorer Web Dashboard Stopped](docs/screenshots/web_dashboard_stopped.png)

### PySide6 Desktop Application
Active simulation top half (Simulation Control bar, AXI Transaction Driver, and 17-register table):
![AXI4-Lite SoC Explorer Desktop Top](docs/screenshots/desktop_app_running_top.png)

Active simulation lower half (GPIO Panel, Counter & Interrupt Controller, Transaction History, and `/ws/events` log):
![AXI4-Lite SoC Explorer Desktop Lower](docs/screenshots/desktop_app_running_bottom.png)

---

## Installation & Launch Commands

### 1. External Tools
- **Icarus Verilog** (`iverilog` and `vvp` `13.0` on `PATH`; tested via MSYS2 UCRT64 on Windows)
- **Yosys** (`yosys` `0.66` on `PATH` for synthesis regression)
- **Python `3.13+`** and **Node.js `20+` / `npm`** (tested on Node `v26.3.1`, `npm.cmd 11.16.0`)

### 2. Install Python & Node Dependencies
```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt

Set-Location frontend
npm.cmd install --no-audit --no-fund
Set-Location ..
```
*(On Windows systems where PowerShell blocks unsigned `npm.ps1`, invoke `npm.cmd`.)*

### 3. Launch Backend + UIs
```powershell
# Terminal 1: FastAPI simulation backend (OpenAPI docs at http://127.0.0.1:8000/docs)
.\.venv\Scripts\python.exe -m uvicorn backend.main:app --host 127.0.0.1 --port 8000

# Terminal 2a: Web Dashboard (open http://127.0.0.1:5173/)
Set-Location frontend
npm.cmd run dev -- --host 127.0.0.1 --port 5173

# Terminal 2b: PySide6 Desktop App (from repo root)
.\.venv\Scripts\python.exe desktop\main.py --backend-url http://127.0.0.1:8000
```

### 4. Run Automated Tests
```powershell
# All 10 Verilog testbenches + Yosys synthesis
powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1

# Backend & Desktop suites
.\.venv\Scripts\python.exe -m pytest -v backend\tests desktop\tests

# Frontend TypeScript check, production build & Vitest
Set-Location frontend
npm.cmd run build
npm.cmd test
```

See [docs/DEMO_SCRIPT.md](docs/DEMO_SCRIPT.md) for a step-by-step live walkthrough script.

---

## Known Limitations

- **Simulation & generic synthesis only**: Functional coverage (`52/52` bins) and Yosys generic synthesis (`0` latches) do not prove formal correctness (`sby` is not installed), ARM AXI VIP compliance, static timing closure, or FPGA hardware deployment.
- **Non-pipelined slave**: `axi4_lite_slave_if` supports 1 outstanding write and 1 outstanding read at a time (`3`-cycle minimum period per channel); `AWPROT`/`ARPROT` are latched internally but unused downstream.
- **No RTL hardware watchdog**: Integrated peripheral wait states are exercised via the simulation-only `axi4_lite_soc_wait_wrapper`; production peripherals respond in zero wait states and `axi4_lite_slave_if` lacks a hardware timeout timer.
- **Refresh reads advance transaction count**: Clicking refresh in either UI issues live AXI reads across all 17 registers (`23` total reads across `/api/registers`, `/api/gpio`, and `/api/interrupt`), incrementing `txn_count` and emitting `axi_read` frames on `/ws/events`.
- **Sequential RPC locking**: `AXI4LiteSoCController` accepts one active command at a time (`HTTP 409 Conflict` if overlapped), and only one simulator subprocess runs per FastAPI instance.

---

## Project Directory Structure

```text
AXI4_Lite_Project/
├── .gitignore                         # Ignores .venv, node_modules, dist, .vvp/.vcd, caches
├── requirements.txt                   # Combined Python backend + desktop dependencies
├── RELEASE_CHECKLIST.md               # Pre-publish verification checklist
├── rtl/                               # 7 synthesizable Verilog modules (axi4_lite_soc_top, etc.)
├── tb/                                # Protocol monitor, coverage, FIFO scoreboard, wait wrapper & 10 TBs
├── backend/                           # Cocotb AXI driver, stdio RPC worker, controller, FastAPI & pytest
├── frontend/                          # React + TypeScript + Vite web dashboard & Vitest tests
├── desktop/                           # PySide6 desktop GUI (QThread workers, panels A–G) & pytest
├── scripts/
│   └── run_regression.ps1             # Compiles/runs all 10 TBs + Yosys synth -> sim/regression_report.md
├── synth/                             # Yosys synthesis script (`synth.ys`) and saved logs
├── sim/                               # Saved regression report (`regression_report.md`)
├── docs/
│   ├── screenshots/                   # Captured Web & Desktop UI screenshots
│   ├── ARCHITECTURE.md                # SoC hardware specification & memory map
│   ├── PROJECT_SHOWCASE.md            # Engineering case study & architecture walkthrough
│   ├── DEMO_SCRIPT.md                 # 5–7 minute live demonstration guide
│   ├── EXPLORER_ARCHITECTURE.md       # Backend/frontend/desktop layering & RPC architecture
│   ├── SIMULATION_BACKEND.md          # FastAPI endpoints, controller & Cocotb reference
│   ├── WEB_DASHBOARD.md               # React + TypeScript dashboard guide
│   ├── DESKTOP_APPLICATION.md         # PySide6 desktop architecture & launch guide
│   ├── GPIO_SYNCHRONIZATION.md        # 2-FF GPIO input synchronizer notes & results
│   ├── WAIT_STATE_VERIFICATION.md     # Simulation wait-state wrapper report
│   └── ...                            # RTL quality, synthesis, timing & portability reports
├── README.md                          # Project overview, results, screenshots & launch guide
├── PROJECT_PROGRESS.md                # Chronological engineering log
├── FINAL_PROJECT_STATUS.md            # Consolidated subsystem verification & status summary
└── AXI4_Lite_Project_Review.zip       # Source review archive (described in REVIEW_PACKAGE_MANIFEST.md)
```
