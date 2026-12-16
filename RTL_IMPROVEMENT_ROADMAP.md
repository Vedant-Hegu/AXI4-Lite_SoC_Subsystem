# RTL & Verification Improvement Roadmap — AXI4-Lite SoC Subsystem

**Audit Date:** 2026-12-15  
**Status Notice:** **All 10 items below are proposed future improvements — NONE are implemented in the current RTL or testbenches.** Existing RTL (`rtl/*.v`) and testbenches (`tb/*.v`) remain unmodified.

---

## Priority Overview Table

| Rank | Improvement | Category | Classification | Difficulty |
| :---: | :--- | :--- | :---: | :---: |
| **1** | 2-FF GPIO Input Synchronizer & Reset Synchronizer Bridge | Hardware Safety / FPGA Readiness | **Essential** | Low |
| **2** | Transaction-Level Reference Scoreboard (Decouple from DUT FSM) | Verification Architecture | **Essential** | Medium |
| **3** | Internal Bus Handshake Timeout / Liveness Watchdog | Protocol Robustness | **Essential** | Medium |
| **4** | Fix Broken Parameterization (`NUM_SLOTS`, `ADDR_WIDTH`, `DATA_WIDTH`) | RTL Maintainability / Portability | **Essential** | Medium |
| **5** | SoC Wait-State Integration Test & Monitor Fault-Injection Suite | Verification Completeness | **Essential** | Low–Medium |
| **6** | Consolidate Protocol Monitors, Add Liveness Checks & Fail on Compile Warnings | Verification Hygiene | **Essential** | Low |
| **7** | Resolve Unused `reg_wr_prot`/`reg_rd_prot` (`6` Dead FFs) | Area / Cleanliness / Security | **Essential** *(cleanup)* | Low |
| **8** | Pipelined `READY` Re-Assertion (`b_hs`/`r_hs` Skid/Overlapped Turnaround) | AXI Throughput | **Optional** | Medium |
| **9** | Register/Pipeline `ctrl_status_regs` Compare & Readback Combinational Path | Timing Optimization | **Optional** | Medium |
| **10** | Tree-Based `resp_router` & Atomic `GPIO_SET`/`GPIO_CLR` Registers | Scalability / SW Ergonomics | **Optional** | Low–Medium |

---

## Ranked Improvement Details

### Rank 1 — Add 2-FF GPIO Input Synchronizer and Reset Release Synchronizer

1. **Problem identified:** External asynchronous `gpio_in[31:0]` feeds directly into a single flip-flop stage (`gpio_in_q`), and raw `aresetn` feeds all 612 SoC flip-flops asymmetrically without a reset-release synchronizer.
2. **Evidence:** `rtl/gpio_periph.v:115-121` (`gpio_in_q <= gpio_in;`) and `always @(posedge aclk or negedge aresetn)` across all sequential modules (`rtl/axi4_lite_slave_if.v:117, 182`, `rtl/reg_bank.v:76`, `rtl/ctrl_status_regs.v:117`, `rtl/gpio_periph.v:103`).
3. **Why it matters:** On physical FPGA hardware, asynchronous button/sensor edges violate setup/hold windows of `gpio_in_q`, propagating metastability into `rd_data` -> `s_axi_rdata`. Likewise, unsynchronized reset deassertion across 612 flip-flops risks recovery-time failures where `axi4_lite_slave_if` and peripherals exit reset on different clock cycles.
4. **Proposed solution:** Add an optional parameterized 2-stage (`SYNC_STAGES = 2`) synchronizer (`gpio_sync1_q` -> `gpio_in_q`) on `gpio_in` in `gpio_periph.v` (with `ASYNC_REG` synthesis attributes where supported) and a reset-synchronizer wrapper (`reset_sync` module) generating synchronous deassertion of `aresetn_sync` before distributing to the SoC core.
5. **Expected benefit:** Eliminates external-pin metastability risk and asynchronous reset-release skew in hardware while keeping synchronous reset simulation identical (adding 1 cycle deterministic latency on `GPIO_IN` reads).
6. **Implementation difficulty:** **Low** (approx. +32–34 FFs and minor testbench wait adjustment for 2-cycle `GPIO_IN` sampling).
7. **Classification:** **Essential** before any FPGA or silicon synthesis deployment.

---

### Rank 2 — Replace Cycle-Identical Reference Model with Transaction-Level Scoreboard

1. **Problem identified:** `axi4_lite_soc_ref_model.v` mirrors the exact 1-cycle-capture + 1-cycle-exec microarchitecture of `axi4_lite_slave_if.v`, validating cycle timing assumptions rather than purely architectural AXI4-Lite semantics.
2. **Evidence:** `tb/axi4_lite_soc_ref_model.v:261-268, 376-407` (`wr_exec_q`, `rd_exec_q`, `exp_b_valid`, `exp_r_valid`).
3. **Why it matters:** Tight structural coupling creates a double-blind risk (shared FSM bugs go uncaught) and prevents upgrading `axi4_lite_slave_if` to 2-cycle pipelined or zero-idle-gap AXI handshakes without rewriting the entire scoreboard.
4. **Proposed solution:** Refactor `axi4_lite_soc_ref_model.v` into a handshake-driven transaction scoreboard: enqueue write/read expectations when AXI `aw_hs && w_hs` and `ar_hs` complete, predict architectural register/GPIO/counter updates (including `B`/`R` responses and `irq_out` per cycle cleanly on active transfers), and compare `s_axi_bresp`, `s_axi_rdata`, and `s_axi_rresp` exclusively at `b_hs` and `r_hs`.
5. **Expected benefit:** True microarchitecture independence, allowing regression reuse across pipelined AXI4-Lite revisions and wait-state peripherals without weakening cycle-accurate checks on peripherals.
6. **Implementation difficulty:** **Medium**.
7. **Classification:** **Essential** for long-term verification independence.

---

### Rank 3 — Add Internal Peripheral Handshake Timeout Guard / Bus Watchdog

1. **Problem identified:** `axi4_lite_slave_if.v` waits unconditionally for `reg_wr_ready` and `reg_rd_ready` once `reg_wr_en` or `reg_rd_en` asserts, exposing the entire AXI4-Lite bus to permanent hang if any attached peripheral stalls.
2. **Evidence:** `rtl/axi4_lite_slave_if.v:131-140, 192-199` (no cycle counter or timeout abort branch in write/read wait loops).
3. **Why it matters:** Even though the current three peripherals tie `ready = 1'b1`, adding real memory-mapped peripherals (UART/SPI/I2C/DDR bridge) introduces wait states and potential slave lockups. A hung AXI4-Lite slave deadlocks the CPU/interconnect.
4. **Proposed solution:** Parameterize an optional `BUS_TIMEOUT_CYCLES` watchdog inside `axi4_lite_slave_if` (or `resp_router`): if `reg_wr_en` or `reg_rd_en` waits beyond the limit without `reg_*_ready`, force termination, latch `RESP_SLVERR` (`2'b10`) into `B`/`R`, and optionally raise a sticky fault flag.
5. **Expected benefit:** Guarantees AXI4-Lite response liveness and debuggable fault reporting under misbehaving slaves.
6. **Implementation difficulty:** **Medium** (small down-counter per channel + timeout injection unit test).
7. **Classification:** **Essential** for robust SoC interconnect reuse.

---

### Rank 4 — Repair Broken Parameterization (`NUM_SLOTS`, `ADDR_WIDTH`, `DATA_WIDTH`)

1. **Problem identified:** Several top-level and submodule parameters appear configurable in module headers (`NUM_SLOTS`, `ADDR_WIDTH`, `DATA_WIDTH`) but break or silently misbehave if changed from defaults (`3`, `32`/`8`, `32`).
2. **Evidence:**
   - `rtl/addr_decoder.v:25, 48-78`: `NUM_SLOTS = 3` parameter vs hardcoded `TAG_SLOT0..2` and `[0]..[2]` indices.
   - `rtl/reg_bank.v:30, 59-60, 74`: `32-(ADDR_WIDTH-2)` literal subtraction fails if `ADDR_WIDTH > 34`; `[3:0] wr_strb` and loop `b < 4` ignore `DATA_WIDTH`.
   - `rtl/ctrl_status_regs.v:177-192`: Hardcoded `{28'd0, ...}` and `{16'd0, ...}` assuming `DATA_WIDTH == 32`.
   - `rtl/axi4_lite_soc_top.v:203-239`: Manual 3-slot concatenation vectors (`slot_wr_ready`, etc.).
3. **Why it matters:** Scaling the SoC to 4+ peripherals, 64-bit data, or larger address apertures currently risks elaboration failures or silent unmapped slots.
4. **Proposed solution:** Replace `TAG_SLOT0..2` in `addr_decoder.v` with packed parameter array `SLOT_TAGS [NUM_SLOTS*TAG_WIDTH-1:0]` + `generate for (s = 0; s < NUM_SLOTS; s = s + 1)` loop; derive `STRB_WIDTH = DATA_WIDTH / 8` and clean slice comparisons `(wr_word_idx < NUM_REGS[...])` in `reg_bank.v`.
5. **Expected benefit:** Clean, bug-free scalability across slot counts and widths without editing internal RTL per project.
6. **Implementation difficulty:** **Medium**.
7. **Classification:** **Essential** for multi-project RTL reuse.

---

### Rank 5 — Add Integrated SoC Wait-State Verification & Protocol-Monitor Fault Injection

1. **Problem identified:** Multi-cycle peripheral wait states (`reg_*_ready = 0`) are never tested through `axi4_lite_soc_top`, and `axi4_lite_protocol_monitor.v` has never been validated against intentional fault injections to prove it catches every claimed protocol violation.
2. **Evidence:** Only `tb/tb_axi4_lite_slave_if.v:771-855` exercises `reg_*_ready = 0`. No negative self-test exists in `tb/` or `scripts/run_regression.ps1`.
3. **Why it matters:** Bugs in `resp_router` wait-state gating or defective assertion conditions inside `axi4_lite_protocol_monitor.v` (e.g., wrong sensitivity or `if` guards) would stay invisible.
4. **Proposed solution:** Create a lightweight SoC integration wrapper test driving a synthetic slow wait-state slave behind `resp_router` (exercising backpressure + wait states + `DECERR` concurrency), plus a small negative fault-injection suite verifying that corrupting `BVALID`, `RDATA`, `EXOKAY`, or `aresetn` increments `proto_violations > 0` in `axi4_lite_protocol_monitor.v`.
5. **Expected benefit:** High confidence in both integrated multi-cycle slave routing and monitor assertion sensitivity.
6. **Implementation difficulty:** **Low–Medium**.
7. **Classification:** **Essential**.

---

### Rank 6 — Consolidate Protocol Monitors, Add Liveness Checks, and Fail Regression on Warnings

1. **Problem identified:** Redundant legacy monitor blocks duplicate work across testbenches, `axi4_lite_protocol_monitor.v` lacks response timeout checks and reset `READY` checks, `tb_ctrl_status_regs.v` relies on white-box hierarchical probes, and `scripts/run_regression.ps1` exits `0` on `PASS (WARN)`.
2. **Evidence:** `tb/tb_axi4_lite_soc_top.v:191-226` (legacy block alongside `u_proto_mon`), `tb/tb_axi4_lite_slave_if.v:263-365`, `tb/axi4_lite_protocol_monitor.v:124-134, 190-215`, `tb/tb_ctrl_status_regs.v:320, 326-343`, and `scripts/run_regression.ps1`.
3. **Why it matters:** Divergent monitors and silent compiler warning tolerance erode regression trust over time, while white-box probes couple tests to internal net names.
4. **Proposed solution:** Replace duplicate inline monitors with `axi4_lite_protocol_monitor.v` (adding configurable max stall/response timeout thresholds and checking reset `READY`/handshake stability cleanly), eliminate `dut.*` probes from `tb_ctrl_status_regs.v`, expand `axi4_lite_coverage.v` to all 16 `WSTRB` values + all 8 `reg_bank` slots + `gen_rand_addr(is_write)` cleanup, and add a strict `-Wall` / fail-on-warning switch in `scripts/run_regression.ps1`.
5. **Expected benefit:** Single source of truth for protocol checking and tighter CI/regression quality gating.
6. **Implementation difficulty:** **Low**.
7. **Classification:** **Essential**.

---

### Rank 7 — Eliminate Dead `reg_wr_prot` / `reg_rd_prot` Flip-Flops (or Enforce `PROT` Access Control)

1. **Problem identified:** `axi4_lite_slave_if.v` registers `reg_wr_prot[2:0]` and `reg_rd_prot[2:0]` (`6` FFs), and `axi4_lite_soc_top.v` connects them to dangling top-level wires.
2. **Evidence:** `rtl/axi4_lite_slave_if.v:154, 190`, `rtl/axi4_lite_soc_top.v:75, 81, 135, 140`, and Yosys `612` hierarchical FFs dropping to `606` (`-6`) under `synth -flatten`.
3. **Why it matters:** Unconnected outputs waste flip-flops across hierarchical synthesis and mislead integrators into thinking `AWPROT`/`ARPROT` privileged/non-secure protection is implemented when it is silently dropped.
4. **Proposed solution:** Either (a) remove `reg_wr_prot`/`reg_rd_prot` storage (parameter `USE_PROT = 0`) and document `AWPROT`/`ARPROT` as intentionally tied off/ignored, or (b) forward `reg_wr_prot`/`reg_rd_prot` into `ctrl_status_regs`/`addr_decoder` to optionally gate privileged registers (`P0` bit `[0] == 1`) with `RESP_SLVERR` on unprivileged access.
5. **Expected benefit:** Removes 6 dead registers (or adds real AXI privilege protection) and cleans up top-level RTL clarity.
6. **Implementation difficulty:** **Low**.
7. **Classification:** **Essential** *(as dead-logic cleanup / clear documentation; optional as privilege enforcement)*.

---

### Rank 8 — Enable Pipelined / Back-to-Back AXI4-Lite Turnaround (`READY` Overlap / Skid Buffers)

1. **Problem identified:** `axi4_lite_slave_if.v` holds `AWREADY`/`WREADY` and `ARREADY` LOW until one cycle *after* `b_hs` / `r_hs`, limiting peak throughput to 1 write and 1 read every 3 cycles (`33.3%` bus utilization).
2. **Evidence:** `rtl/axi4_lite_slave_if.v:136-148, 197-207` (clearing `s_axi_bvalid`/`s_axi_rvalid` simultaneously with re-asserting `s_axi_*ready`).
3. **Why it matters:** High-rate register polling or burst DMA software access through an AXI4-Lite bridge pays a 3x latency/bandwidth penalty per word.
4. **Proposed solution:** Assert `s_axi_arready <= 1'b1` (or accept the next `AW`/`W`/`AR` beat into a 1-entry skid/ping-pong buffer) in the *same* cycle `reg_*_ready` latches output response, or allow `b_hs`/`r_hs` cycle acceptance (`awready = !bvalid || b_hs`), while preserving strictly 0 combinational `VALID -> READY` loops.
5. **Expected benefit:** Increases peak sustained AXI4-Lite throughput from 1 transaction every 3 cycles toward 1 transaction every 1–2 cycles per channel.
6. **Implementation difficulty:** **Medium** (requires Rank 2 transaction-level scoreboard first!).
7. **Classification:** **Optional** (performance enhancement).

---

### Rank 9 — Pipeline / Restructure `ctrl_status_regs` Compare and Readback Mux Path

1. **Problem identified:** Two main combinational paths bound maximum operating frequency: (1) `reg_rd_addr_q` -> `addr_decoder` -> `reg_bank` (`224 $_MUX_`) / `ctrl_status_regs` -> `resp_router` -> `s_axi_rdata`, and (2) `count_q >= threshold_q` combined with live `soft_rst_pulse` bus decode driving 41+ control/counter flip-flops in `ctrl_status_regs`.
2. **Evidence:** `rtl/reg_bank.v:106` (`224 $_MUX_` in `synth/synth.log:3113`), `rtl/ctrl_status_regs.v:104-110, 141-170`, and `562` cells in `ctrl_status_regs` (`synth/synth.log:3128`).
3. **Why it matters:** If synthesized for tighter clock targets or expanded to larger `reg_bank` depths (e.g., 64+ registers) or 64-bit counters, these paths become critical bottlenecks during STA.
4. **Proposed solution:** Register `soft_rst` as a delayed 1-cycle reset pulse (breaking AXI write decode off the counter comparator path), or add an optional 1-cycle registered read pipeline stage (`OPT_READ_PIPE`) in `axi4_lite_soc_top` / peripherals (`rd_ready = 0` for 1 wait cycle, enabled cleanly by `axi4_lite_slave_if`'s existing wait-state handshake!).
5. **Expected benefit:** Roughly halves combinational readback depth per clock cycle at the cost of +1 clock latency per read (`opt-in`).
6. **Implementation difficulty:** **Medium**.
7. **Classification:** **Optional** (target-frequency dependent).

---

### Rank 10 — Convert `resp_router` to Balanced Mux Tree & Add Atomic `GPIO_SET`/`GPIO_CLR` Registers

1. **Problem identified:** `resp_router.v` routes responses through a serial linear OR chain (`O(NUM_SLOTS)` depth), and `gpio_periph.v` requires read-modify-write sequences (or byte `WSTRB`) to toggle individual GPIO pins safely under concurrent tasks.
2. **Evidence:** `rtl/resp_router.v:65-79` (`generate for k = 0..NUM_SLOTS-1` linear chain) and `rtl/gpio_periph.v:30-35` (only `GPIO_OUT`, `GPIO_OE`, `GPIO_IN`, `SCRATCH`).
3. **Why it matters:** Scaling beyond ~8 peripherals creates an unbalanced daisy-chain on `resp_router`, while atomic `SET`/`CLR` offsets are standard embedded SoC practice to eliminate read-modify-write race conditions in drivers/ISRs.
4. **Proposed solution:** Replace the linear OR-chain in `resp_router.v` with a one-hot priority/binary-tree reduction (`parallel case` or recursive/layered OR tree), and add write-only/W1S/W1C registers `GPIO_OUT_SET` (`0x10`) and `GPIO_OUT_CLR` (`0x14`) inside `gpio_periph.v`.
5. **Expected benefit:** Logarithmic `O(log NUM_SLOTS)` response scaling and race-free single-write GPIO bit manipulation.
6. **Implementation difficulty:** **Low–Medium**.
7. **Classification:** **Optional**.
