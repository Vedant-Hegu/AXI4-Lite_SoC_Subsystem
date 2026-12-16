# Verification Gap Analysis — AXI4-Lite SoC Subsystem

**Audit Date:** 2026-12-15  
**Files Audited:** `scripts/run_regression.ps1`, `tb/axi4_lite_protocol_monitor.v`, `tb/axi4_lite_coverage.v`, `tb/axi4_lite_soc_ref_model.v`, `tb/tb_axi4_lite_soc_rand_stress.v`, `tb/tb_axi4_lite_soc_top.v`, `tb/tb_axi4_lite_slave_if.v`, `tb/tb_reg_bank.v`, `tb/tb_ctrl_status_regs.v`, `tb/tb_addr_decoder.v`, `tb/tb_gpio_periph.v`, `tb/tb_resp_router.v`.

---

## 1. Observed Regression Baseline

Executed locally via `powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1` (`ExitCode = 0`, saved to `sim/regression_report.md`):

| Target | Observed Result | Summary Output |
| --- | :---: | :--- |
| `tb_axi4_lite_slave_if` | PASS | `0 errors across 10 tests (133 cycles, 0 proto violations)` |
| `tb_reg_bank` | PASS | `0 errors across 9 tests` |
| `tb_ctrl_status_regs` | PASS | `0 errors across 8 tests` |
| `tb_addr_decoder` | PASS | `0 errors across 5 tests` |
| `tb_gpio_periph` | PASS | `0 errors across 6 tests` |
| `tb_resp_router` | PASS | `0 errors across 5 tests` |
| `tb_axi4_lite_soc_top` | PASS | `0 errors, 104 AXI txns across 13 test groups (457 cycles, 0 proto violations)` |
| `tb_axi4_lite_soc_rand_stress` | PASS | `STATUS: ALL RANDOMIZED & STRESS TESTS PASSED (0 errors)` |
| `yosys_synth` (`synth/synth.ys`) | PASS | `rc=0, zeroProblems=True, latch=False` |

All eight testbenches and synthesis checks currently pass cleanly, **but passing this regression does not guarantee defect freedom under broader verification rigor.** The concrete gaps identified below explain where bugs or specification regressions could still escape detection.

---

## 2. Critical Verification Gaps

### Gap 1: Reference Model Is a Cycle-Identical Structural Twin of the DUT
- **Evidence:** `tb/axi4_lite_soc_ref_model.v` (`lines 261-268, 376-407`) mirrors the exact cycle-by-cycle internal state progression (`wr_exec_q`, `rd_exec_q`, `exp_b_valid`, `exp_r_valid`) of `rtl/axi4_lite_slave_if.v`.
- **Risk:**
  1. **Tight microarchitectural coupling:** Any future pipelined or skid-buffered slave interface (even if 100% AXI4-Lite compliant) would fail `axi4_lite_soc_ref_model.v` due to differing cycle latency rather than functional errors.
  2. **Shared-assumption blind spot:** Because the reference model reproduces the author's RTL FSM structure instead of maintaining an AXI transaction queue + memory-map state checked *at handshake boundaries* (`AW`/`W` -> `B`, `AR` -> `R`), a subtle timing assumption shared by both the RTL and its twin reference model would go undetected.

### Gap 2: No SoC-Level Internal Wait-State (`reg_*_ready = 0`) Verification
- **Evidence:** All three instantiated peripherals (`reg_bank`, `ctrl_status_regs`, `gpio_periph`) tie `wr_ready = 1'b1` and `rd_ready = 1'b1`, and `tb/axi4_lite_soc_ref_model.v` assumes 1-cycle internal acceptance (`wr_exec_q` -> `exp_b_valid`). Only standalone `tb_axi4_lite_slave_if.v` (`Test 7`, `lines 771-855`) drives multi-cycle `reg_*_ready = 0`.
- **Risk:** `resp_router` gating, `addr_decoder` interaction, and top-level AXI response backpressure under slow/multi-cycle peripherals have zero integrated SoC coverage.

### Gap 3: Protocol Monitor Lacks Liveness Watchdogs, Reset-Pulse-Width Edge Checks, and Negative Self-Tests
- **Evidence:** `tb/axi4_lite_protocol_monitor.v`:
  - **No timeout/watchdog:** Checks `VALID` persistence and payload stability (`lines 190-215`), so if a buggy DUT holds `BVALID`, `RVALID`, `reg_wr_en`, or `reg_rd_en` stuck forever (deadlock), the monitor reports `0` protocol violations while waiting for a testbench timeout (if any).
  - **Asynchronous reset sampling caveat (`lines 124-134`):** `always @(negedge aresetn) #1` ignores sub-`#1` reset glitches and validates `bvalid`/`rvalid` and `reg_*_en`, without validating `s_axi_awready`/`wready`/`arready` behavior or X-propagation on reset release before the first clock edge.
  - **No fault-injection testbench:** There is no negative verification test demonstrating that injecting a single-cycle `BVALID` drop, `RDATA` glitch, `EXOKAY`, or X value causes `axi4_lite_protocol_monitor.v` to fail as claimed.
  - **Unmonitored internal `PROT` stability:** `axi4_lite_protocol_monitor.v` observes external AXI signals only; internal `reg_wr_prot`/`reg_rd_prot` and internal `reg_wr_en`/`reg_rd_en` are checked only by legacy inline monitors in `tb_axi4_lite_slave_if.v` (`lines 263-365`).

### Gap 4: Redundant Inline Protocol Monitors Create Maintenance Drift
- **Evidence:** `tb/tb_axi4_lite_soc_top.v` instantiates `u_proto_mon` (`axi4_lite_protocol_monitor`) while retaining an older redundant inline monitor block (`lines 191-226`), and `tb/tb_axi4_lite_slave_if.v` maintains a separate custom inline monitor (`lines 263-365`) without X/Z or outstanding-transaction tracking.
- **Risk:** Fixing or extending assertions in `axi4_lite_protocol_monitor.v` leaves unit tests uncovered by those improvements.

### Gap 5: White-Box Hierarchical Signal Probing in `tb_ctrl_status_regs.v`
- **Evidence:** `tb/tb_ctrl_status_regs.v` (`lines 320, 326-327, 333, 339-340, 343`) directly reads `dut.count_q`, `dut.match_event`, `dut.w1c_ovf_clear`, and `dut.ovf_sticky_q`.
- **Risk:** Refactors or renaming internal registers inside `ctrl_status_regs.v` break the unit testbench even when external bus behavior is unchanged, and white-box probing encourages testing implementation signals rather than black-box observable timing.

### Gap 6: Functional Coverage Bin Coarseness & Observation Bias
- **Evidence:** `tb/axi4_lite_coverage.v`:
  - **`WSTRB` bucketing (`16` patterns collapsed to `7` bins):** Tracks `1111`, `0000`, `0001`, `0010`, `0100`, `1000`, and one aggregate `"partial/other"` bin covering all `10` multi-byte combinations (`0011`, `1100`, `1010`, `0101`, 3-byte strobes, etc.).
  - **Passive one-shot detection (`cov_csr_oneshot_complete`):** Only triggers when software reads `STATUS` after completion, rather than verifying exact one-shot stop latency on the bus.
  - **Missing bins:** Does not separately cross all 8 `reg_bank` registers, `AWPROT`/`ARPROT` encodings, every CSR register write/read + invalid offset corner, or reset during *all* FSM states (`AW` captured only, `W` captured only, `BVALID` stalled, `RVALID` stalled, counter active).

### Gap 7: Random Generator Unused Parameter & Weak Stress Scenarios
- **Evidence:** `tb/tb_axi4_lite_soc_rand_stress.v`:
  - `gen_rand_addr(input is_write)` (`line 245`) declares `is_write` and never references it.
  - `rand_range` uses unsigned `raw % (hi - lo + 1)` (`lines 234-242`) with `$random(seed)` — deterministic, though small non-power-of-two ranges carry modulo bias.
  - Random traffic stalls `BREADY`/`RREADY` up to `4` cycles (`wr_b_wait`/`rd_r_wait`), leaving sustained stalls (`>16` cycles), back-to-back zero-idle-gap bursts, and CSR `match_event` vs `W1C` / `SOFT_RST` races mostly to directed Phase B cases rather than randomized cross-interference.

### Gap 8: Regression Gate Allows Compile Warnings & Lacks Formal / Gate-Level Signoff
- **Evidence:** `scripts/run_regression.ps1`: `iverilog` compile warnings produce `PASS (WARN)` in `sim/regression_report.md` without forcing a non-zero exit code. Furthermore, only RTL functional simulation + generic Yosys synthesis exist — there is no post-synthesis gate-level simulation (no `synth.log` netlist re-simulation against `tb_axi4_lite_soc_top`) and no formal SVA/SymbiYosys proof of deadlock freedom.

---

## 3. Could Any Bug Still Pass Current Tests?

Yes — specifically:
1. **Deadlock / stall bug inside a wait-state peripheral at SoC level:** Not exercised because all three real peripherals tie `ready = 1'b1`.
2. **Silent corruption of `AWPROT` / `ARPROT`:** Passing `AWPROT`/`ARPROT` across `axi4_lite_slave_if` is untested at the SoC level (only `Test 7` in `tb_axi4_lite_slave_if.v` checks `reg_wr_prot`/`reg_rd_prot`).
3. **Cross-byte hazard in rare 3-byte `WSTRB` + unmapped-page edge combinations:** Only covered sparsely across coarse coverage buckets in random traffic.
4. **Compiler width-mismatch / implicit-net warnings introduced by future edits:** `scripts/run_regression.ps1` would report `PASS (WARN)` and exit `0`.
5. **Post-synthesis functional mismatch:** Generic Yosys output netlist is never simulated against the AXI4-Lite testbenches.
