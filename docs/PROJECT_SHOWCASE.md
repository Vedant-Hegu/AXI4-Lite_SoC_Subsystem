# Technical Showcase: AXI4-Lite SoC Explorer

## 1. Problem and Project Objective

When learning bus protocols like AMBA AXI4-Lite, textbook timing diagrams rarely force you to handle corner cases like out-of-order channel arrivals, downstream wait states, masked byte lanes, or asynchronous pin crossings. Even after writing Verilog testbenches and inspecting VCD files, it helps to be able to poke individual registers, flip external GPIO bits, step the clock by a few cycles, and watch interrupt flags react in real time.

My objective in this project was twofold:
1. Build a clean, synthesizable 32-bit AXI4-Lite SoC subsystem from scratch in Verilog and test it using an independent verification environment.
2. Wrap that compiled Verilog design—not a Python behavioral model—inside a persistent simulation server so both a React web dashboard and a PySide6 desktop application can drive real hardware pins and examine the response interactively.

---

## 2. System Architecture

The hardware core sits underneath a shared Python control plane so both UIs observe the exact same hardware state:

```text
React Web UI (frontend/) ─────┐
                              ├── FastAPI + /ws/events (backend/main.py)
PySide6 Desktop (desktop/) ───┘         │
                                        v
                        AXI4LiteSoCController (backend/soc_controller.py)
                                        │ stdio JSON-RPC (@@RPC@@)
                                        v
                     Cocotb Worker (backend/sim_worker.py) + AXI4LiteMaster
                                        │ VPI (cocotbvpi_icarus.dll)
                                        v
                         Icarus Verilog vvp (`axi4_lite_soc_top`)
```

Keeping the hardware single-sourced in `rtl/` avoids state drift between hardware verification and software exploration.

---

## 3. RTL Module Responsibilities

I split the SoC subsystem across seven Verilog-2001/2005 modules under `rtl/`:

1. **`axi4_lite_slave_if.v`**: Front-end slave protocol bridge. It translates the 5 AXI4-Lite channels (`AW`, `W`, `B`, `AR`, `R`) onto separate internal write and read buses (`reg_wr_*`, `reg_rd_*`).
2. **`addr_decoder.v`**: Dual-channel combinational decoder. It inspects the upper address bits `[31:8]` independently for writes and reads, selects Slot `0`, `1`, or `2`, passes `[7:0]` local byte offsets downstream, and flags unmapped accesses (`wr_decerr`, `rd_decerr`) while gating peripheral enables low.
3. **`reg_bank.v`**: Slot `0` memory bank (`0x0000_0000`–`0x0000_00FF`) containing eight 32-bit `RW` registers (`RB0`–`RB7`) built with per-byte `wr_strb` flip-flop enables.
4. **`ctrl_status_regs.v`**: Slot `1` control and status block (`0x0000_0100`–`0x0000_01FF`). It holds `CTRL`, `STATUS`, `THRESHOLD`, `COUNT`, and `PERIPH_ID` (`0xA410_0100`), plus a 32-bit up-counter driving `irq_out`.
5. **`gpio_periph.v`**: Slot `2` peripheral (`0x0000_0200`–`0x0000_02FF`) containing `GPIO_OUT`, `GPIO_OE`, a 2-stage synchronized `GPIO_IN` register, and `SCRATCH`.
6. **`resp_router.v`**: Combinational response multiplexer returning `ready`, `resp`, and `rd_data` from the addressed slot, or injecting `DECERR` (`2'b11`) and `32'hDEAD_BEEF` on unmapped accesses.
7. **`axi4_lite_soc_top.v`**: Top-level wiring module exposing the external AXI4-Lite slave interface, `gpio_in`, `gpio_out`, `gpio_oe`, and `irq_out`.

---

## 4. AXI4-Lite Read/Write Transaction Flow

In AXI4-Lite, the master can assert `AWVALID` before `WVALID`, `WVALID` before `AWVALID`, or both on the same clock edge without creating combinational `VALID -> READY` loops.

Inside `axi4_lite_slave_if`:
- **Write capture**: Two independent flags (`aw_captured`, `w_captured`) record channel handshakes (`aw_hs = s_axi_awvalid && s_axi_awready`, `w_hs = s_axi_wvalid && s_axi_wready`). Once both `aw_have` and `w_have` are true, the module lowers `s_axi_awready` and `s_axi_wready`, asserts `reg_wr_en = 1`, and holds `reg_wr_addr`, `reg_wr_data`, `reg_wr_strb`, and `reg_wr_prot` completely stable until `reg_wr_ready` goes high.
- **Write response**: When `reg_wr_ready` accepts the write, `reg_wr_en` drops, `s_axi_bvalid` asserts, and `s_axi_bresp` registers the response (converting illegal AXI4-Lite `EXOKAY` `2'b01` into `SLVERR` `2'b10`). `s_axi_bvalid` and `s_axi_bresp` remain held until `s_axi_bvalid && s_axi_bready`.
- **Read path**: The read machine tracks `s_axi_arvalid && s_axi_arready` independently of the write path, asserts `reg_rd_en`, waits for `reg_rd_ready`, registers `s_axi_rdata` and `s_axi_rresp` when accepted, and holds `s_axi_rvalid` until `s_axi_rready` is asserted.

Because the read and write paths have separate flip-flops and combinational mux chains, a read and write can progress concurrently.

---

## 5. Register Map & Fault Handling

| Address | Name | Slot | Access | Behavior |
| :--- | :--- | :---: | :---: | :--- |
| `0x0000_0000`–`0x0000_001C` | `RB0`–`RB7` | 0 | `RW` | Byte-writable via `WSTRB`; offsets `>= 0x20` or `addr[1:0] != 0` return `SLVERR` |
| `0x0000_0100` | `CTRL` | 1 | `RW` | `[0] ENABLE`, `[1] AUTO_RELOAD`, `[2] IRQ_EN`, `[3] SOFT_RST` (self-clearing pulse, reads `0`) |
| `0x0000_0104` | `STATUS` | 1 | `RO/W1C` | `[0] RUNNING` (`RO`), `[1] OVF_STICKY` (`W1C`), `[2] IRQ_PENDING` (`RO`), `[15:8] MATCH_COUNT` (saturates at `0xFF`) |
| `0x0000_0108` | `THRESHOLD` | 1 | `RW` | 32-bit threshold value (resets to `0x0000_000F`) |
| `0x0000_010C` | `COUNT` | 1 | `RO` | Live 32-bit counter; write attempts return `SLVERR` |
| `0x0000_0110` | `PERIPH_ID` | 1 | `RO` | Fixed `0xA410_0100`; write attempts return `SLVERR` |
| `0x0000_0200` | `GPIO_OUT` | 2 | `RW` | Drives `gpio_out[31:0]` |
| `0x0000_0204` | `GPIO_OE` | 2 | `RW` | Drives `gpio_oe[31:0]` (`1` = output enabled, `0` = input mode) |
| `0x0000_0208` | `GPIO_IN` | 2 | `RO` | Returns `gpio_in_sync`; write attempts return `SLVERR` |
| `0x0000_020C` | `SCRATCH` | 2 | `RW` | 32-bit general-purpose scratch register |
| `0x0000_0300`+ | Unmapped | — | — | `resp_router` injects `DECERR` (`2'b11`) and reads `32'hDEAD_BEEF` |

---

## 6. GPIO Input Synchronization

Initially, `gpio_periph` sampled `gpio_in` in a single register stage. During an independent code audit, I hardened `gpio_periph.v` by inserting a two-stage flip-flop synchronizer clocked by `aclk` with asynchronous active-low reset (`aresetn`):

```text
gpio_in[31:0] ---> [ gpio_in_meta ] ---> [ gpio_in_sync ] ---> GPIO_IN readback
                     (ASYNC_REG)           (ASYNC_REG)
```

Both stages carry `(* ASYNC_REG = "TRUE" *)` attributes and remain preserved in the synthesized Yosys netlist (`+32 $_DFF_PN0_` flip-flops, `64` total input-stage FFs). Downstream logic only reads `gpio_in_sync`. A two-stage synchronizer does not eliminate physical metastability or prove metastability immunity in RTL simulation—it reduces the probability of metastable transitions propagating into synchronous bus reads at the cost of a two-cycle input sampling latency.

---

## 7. Verification Architecture, Scoreboard, Randomization & Wait States

To avoid weak "self-confirming" tests, I structured verification in layers inside `tb/`:

- **Protocol Monitor (`axi4_lite_protocol_monitor.v`)**: Passive checker instantiated on the AXI4-Lite interface verifying `VALID` stability before handshake, payload immutability while waiting on `READY`, reset `VALID=0`, post-reset X/Z absence, `EXOKAY` disallowance, and no duplicate acceptance.
- **Independent FIFO Scoreboard (`axi4_lite_soc_ref_model.v`)**: Early on, the reference model mirrored internal DUT timing cycles. I replaced it with a pin-only transaction-level scoreboard using separate `QUEUE_DEPTH = 16` FIFOs for `AW`, `W`, pending writes, and pending reads, plus a `256`-cycle response watchdog (`missing_txn_count`) and end-of-test `check_quiescent` verification. Its standalone suite (`tb_axi4_lite_scoreboard.v`) runs 8 tests covering 0-wait pipelined slaves, multi-cycle wait-state slaves, reset-during-flight flushes, and intentional fault injection.
- **Randomized & Stress Testing (`tb_axi4_lite_soc_rand_stress.v`)**: Using deterministic seed `0x20261215`, Phase A drives `600` randomized writes and `600` randomized reads concurrently across independent channel drivers (`aw_w_skew`, random `WSTRB`, random `READY` backpressure). Phase B exercises `25`-cycle stalls, `20`-cycle skew, `32`-deep consecutive bursts, `MATCH_COUNT = 0xFF` saturation with repeated `W1C`, dynamic GPIO direction changes, and mid-transaction resets. All `52/52` functional coverage bins (`axi4_lite_coverage.v`) pass with `0` scoreboard mismatches.
- **Simulation-Only Wait-State Injection (`axi4_lite_soc_wait_wrapper.v`, `tb_axi4_lite_soc_wait.v`)**: Because all three production peripherals respond in `0` wait states (`wr_ready=1`, `rd_ready=1`), wait-state holding inside `axi4_lite_slave_if` would otherwise go untested at the SoC level. I built a test-only wrapper around the six unmodified RTL submodules that stalls `periph_wr_ready`/`periph_rd_ready` per slot for configurable cycles, drives `0xBAAD_DEAD` / `EXOKAY` garbage onto internal buses during waits to prove `axi4_lite_slave_if` ignores pre-ready data, and tests hung-slave detection (`wr_wait=391`, `rd_wait=286`, `3` watchdog catches across `1616` cycles).

---

## 8. Persistent Cocotb + FastAPI Backend

Launching a fresh `iverilog`/`vvp` process per button click would reset all SoC state every time. Because Verilator and GNU Make were not available in this Windows MSYS2 setup, I embedded `.venv` Python `3.13.9` directly into `vvp` via `GPI_USERS` (`cocotbvpi_icarus.dll` + `find_libpython`).

Inside `backend/sim_worker.py`, the Cocotb `@cocotb.test()` coroutine runs a `10 ns` `aclk` generator and reads JSON commands from a `queue.Queue` fed by a background `sys.stdin` thread. Whenever the UI is idle, `cmd_q.get()` blocks cleanly so zero simulation clock edges occur. `AXI4LiteSoCController` (`backend/soc_controller.py`) exposes lifecycle management (`STOPPED`, `STARTING`, `RUNNING`, `ERROR`), 32-bit validation, a non-blocking single-flight lock (`409 Conflict` if overlapped), RPC timeouts, crash detection, and thread-safe `/ws/events` WebSocket broadcasting via `backend/main.py`.

---

## 9. Web and Desktop Interfaces

Both UIs organize the exact same SoC observability cleanly across seven sections (`A` through `G`):
- **React + TypeScript + Vite (`frontend/`)**: Uses relative `/api` and `/ws` calls through Vite's dev proxy, interactive 4-bit `WSTRB` toggles, `AW`/`W` skew controls, click-to-toggle 32-bit `gpio_in` pin grid with `settle_cycles` latency controls, Counter/IRQ/W1C widgets, `opLockRef` concurrency gating, and a `2.5 s` status heartbeat with reconnect recovery.
- **PySide6 Desktop (`desktop/`)**: Implements matching dark engineering styling (`theme.py`), running REST operations and periodic heartbeats inside `ApiWorkerThread` (`QThread`) and WebSocket listening inside `WsListenerThread` so dragging, resizing, and painting stay smooth during `4500`-cycle steps.

---

## 10. Yosys Synthesis Summary

Running `yosys -l synth/synth.log -s synth/synth.ys` against `axi4_lite_soc_top`:
- **Status**: `PASS` (`0` errors, `0` warnings, `0` inferred latches, `0` `check` problems)
- **Pre-synthesis RTL cells**: `346`
- **Post-synthesis generic cells**: `2071` (`644` total flip-flops: `571 $_DFFE_PN0P_`, `4 $_DFFE_PN1P_`, `69 $_DFF_PN0_`, including the preserved `64` FFs of the 2-stage GPIO synchronizer)

---

## 11. Limitations & Future Work

- **Not FPGA place-and-route or formal proof**: Yosys statistics use generic cells only (not target device LUTs, routing delay, or $F_{\max}$ timing closure), and simulation coverage does not substitute for SymbiYosys formal verification (`sby`) or ARM VIP compliance.
- **Single-outstanding bus**: Supporting deeper AXI4-Lite pipelining (`MAX_OUTSTANDING > 1`) would allow back-to-back zero-bubble throughput at the expense of FIFO buffering inside `axi4_lite_slave_if`.
- **Future extensions**: Adding a target FPGA board wrapper (with clock/reset synchronizer and AXI JTAG/UART bridge), downstream `AWPROT`/`ARPROT` enforcement, or parameterized wait-state peripherals.
