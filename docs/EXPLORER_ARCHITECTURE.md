# AXI4-Lite SoC Explorer — Architecture Overview

## 1. Why I Built the Explorer Layer

Once the 7-module Verilog SoC (`axi4_lite_soc_top`) and its Verilog testbenches were finished, I wanted a way to interact with the hardware design live without rewriting it in Python or building fake software mocks. Every read, write, GPIO pin toggle, and timer tick goes through the real compiled `axi4_lite_soc_top` model running inside Icarus Verilog.

Both user interfaces (Phase 2 React web dashboard and Phase 3 PySide6 desktop app) talk to the same FastAPI server in `backend/`. Production RTL (`rtl/*.v`) and Verilog testbenches (`tb/*.v`) are untouched.

---

## 2. System Architecture

```text
React Web UI (frontend/) ─────┐
                              ├── FastAPI + WebSocket (backend/main.py)
PySide6 Desktop (desktop/) ───┘         │
                                        v
                        AXI4LiteSoCController (backend/soc_controller.py)
                                        │ stdio JSON-RPC (@@RPC@@)
                                        v
                     Cocotb Worker (backend/sim_worker.py) + AXI4LiteMaster
                                        │ VPI (cocotbvpi_icarus.dll)
                                        v
                         Icarus Verilog vvp (rtl/axi4_lite_soc_top.v)
```

---

## 3. Why Cocotb + Icarus Verilog (`vvp`) Was Chosen

During environment checks, I confirmed that **Icarus Verilog `13.0`** was installed while **Verilator** and **GNU Make** were not available. To keep simulation alive between interactive requests, I tested launching `vvp` as a persistent subprocess loading `cocotb 2.1.0` (`cocotbvpi_icarus.dll` and `.venv` Python `3.13.9` via `GPI_USERS`).

The key idea in `backend/sim_worker.py` is pausing inside `cmd_q.get()` (fed by a daemon stdin reader thread) whenever no RPC command is running. While waiting for the next HTTP call, simulation time stays frozen with no unwanted clock ticks and negligible CPU usage, while register contents, GPIO synchronizer flip-flops, counter state, and sticky interrupts remain preserved inside the live `vvp` process.

---

## 4. Exposed Register Map

The controller exposes the 17 architectural registers across the three active 256-byte slots. Reads or writes to Slot 3 (`0x0000_0300`+) or unmapped regions return `DECERR` (`0xDEAD_BEEF` on read):

| Peripheral | Address / Range | Register | Access |
| :--- | :--- | :--- | :--- |
| `reg_bank` | `0x0000_0000` – `0x0000_001C` | `RB0` – `RB7` | `RW` |
| `ctrl_status_regs` | `0x0000_0100` | `CTRL` | `RW` |
| `ctrl_status_regs` | `0x0000_0104` | `STATUS` | `RO/W1C` |
| `ctrl_status_regs` | `0x0000_0108` | `THRESHOLD` | `RW` |
| `ctrl_status_regs` | `0x0000_010C` | `COUNT` | `RO` |
| `ctrl_status_regs` | `0x0000_0110` | `PERIPH_ID` | `RO` |
| `gpio_periph` | `0x0000_0200` | `GPIO_OUT` | `RW` |
| `gpio_periph` | `0x0000_0204` | `GPIO_OE` | `RW` |
| `gpio_periph` | `0x0000_0208` | `GPIO_IN` | `RO` |
| `gpio_periph` | `0x0000_020C` | `SCRATCH` | `RW` |

---

## 5. Locking, Error Recovery, and Live Events

- **Single-flight command lock (`_cmd_lock`)**: Acquired with `blocking=False` so overlapping API calls fail immediately with `ConcurrentCommandError` (HTTP `409 Conflict`) instead of interleaving two AXI bus transactions on the single slave port.
- **Process watchdog & crash detection**: Each command uses a sequence `id` and timeout (`rpc_timeout_s`, default `5.0 s`). Unexpected `vvp` exits raise `SimulationCrashError` (HTTP `500`), and timeouts raise `SimulationTimeoutError` (HTTP `504`), moving state to `ERROR` so the user can restart cleanly.
- **WebSocket stream (`/ws/events`)**: State changes, completed AXI reads/writes, register writes, GPIO pin changes, `irq_out` transitions, timeouts, and crashes are forwarded over `loop.call_soon_threadsafe` to all connected clients.
