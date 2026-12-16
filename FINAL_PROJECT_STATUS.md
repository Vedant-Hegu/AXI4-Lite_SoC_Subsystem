# AXI4-Lite SoC Subsystem — Final Project Status

**Status Date:** 2026-12-15  
**Workspace:** `e:\visual main\AXI4_Lite_Project`  
**Regression Status:** `10 / 10` Testbenches **PASS** + Yosys Synthesis **PASS** (`0` warnings, `0` errors, `0` latches)

---

## 1. Architecture Summary

A modular 32-bit AXI4-Lite SoC subsystem written in IEEE 1364-2001/2005 Verilog (`rtl/`):

| # | Module | Source | Role |
| :-: | :--- | :--- | :--- |
| 1 | `axi4_lite_slave_if` | [axi4_lite_slave_if.v](rtl/axi4_lite_slave_if.v) | Decoupled 5-channel AXI4-Lite bridge supporting AW-first, W-first, and simultaneous arrival, internal wait states, registered `B`/`R` stability, and `EXOKAY` sanitization |
| 2 | `reg_bank` | [reg_bank.v](rtl/reg_bank.v) | 8 × 32-bit `RW` registers (`0x0000_0000`–`0x00FF`) with per-byte `WSTRB` and alignment/bounds `SLVERR` |
| 3 | `ctrl_status_regs` | [ctrl_status_regs.v](rtl/ctrl_status_regs.v) | CSR & timer peripheral (`0x0000_0100`–`0x01FF`): `CTRL` (`RW`/`SOFT_RST`), `STATUS` (`RO`/`W1C`), `THRESHOLD` (`RW`), `COUNT` (`RO`), `PERIPH_ID` (`0xA410_0100`), and `irq_out` |
| 4 | `addr_decoder` | [addr_decoder.v](rtl/addr_decoder.v) | Independent combinational read/write slot decoding and `wr_decerr`/`rd_decerr` detection |
| 5 | `gpio_periph` | [gpio_periph.v](rtl/gpio_periph.v) | 32-bit GPIO & scratchpad (`0x0000_0200`–`0x02FF`): `GPIO_OUT`, `GPIO_OE`, 2-FF synchronized `GPIO_IN` (`gpio_in_meta` -> `gpio_in_sync`, `RO`), `SCRATCH` |
| 6 | `resp_router` | [resp_router.v](rtl/resp_router.v) | Combinational read/write response muxing and unmapped `DECERR` (`2'b11`) + `32'hDEAD_BEEF` injection |
| 7 | `axi4_lite_soc_top` | [axi4_lite_soc_top.v](rtl/axi4_lite_soc_top.v) | Top-level subsystem integration (`s_axi_*`, `gpio_in/out/oe`, `irq_out`) |

---

## 2. Key Implemented Features

- Independent `AW`, `W`, and `AR` channel handshakes with simultaneous read/write concurrency.
- Granular byte-lane `WSTRB` writes (`4'b0000` legal no-op on writable aligned registers, full/partial patterns).
- Strict fault differentiation: `OKAY` (`2'b00`), peripheral `SLVERR` (`2'b10` on misaligned, OOB, or `RO` writes), unmapped `DECERR` (`2'b11` + `0xDEAD_BEEF`), and `EXOKAY` (`2'b01`) blocked.
- Programmable timer/counter supporting one-shot, auto-reload, `IRQ_EN` masking, `W1C` (`hardware match_event` beats simultaneous `W1C`), `SOFT_RST`, and `8'hFF` match-counter saturation.
- Two-stage GPIO input CDC synchronizer (`gpio_in_meta` $\rightarrow$ `gpio_in_sync` with `ASYNC_REG = "TRUE"`, async active-low reset) reducing physical metastability propagation risk.

---

## 3. Verification Summary (`scripts/run_regression.ps1`)

Verified using Icarus Verilog `13.0` (`-g2005 -Wall`, `0` compile warnings) across `10` self-checking testbenches:

| Target | Observed Result | Scope & Key Metrics |
| :--- | :---: | :--- |
| `tb_axi4_lite_slave_if` | **PASS** | `10` tests, `133` cycles, `0` errors, `0` protocol violations |
| `tb_reg_bank` | **PASS** | `9` tests, `0` errors (`WSTRB`, `SLVERR`, concurrent R/W, reset) |
| `tb_ctrl_status_regs` | **PASS** | `8` tests, `0` errors (one-shot, auto-reload, `W1C`, `SOFT_RST`, `0xFF` sat) |
| `tb_addr_decoder` | **PASS** | `5` tests, `0` errors (boundary, independent R/W, `DECERR` gating) |
| `tb_gpio_periph` | **PASS** | `7` tests, `0` errors (2-FF sync stage latency, between-edge, reset X/Z) |
| `tb_resp_router` | **PASS** | `5` tests, `0` errors (slot routing, wait-state pass, `DECERR`) |
| `tb_axi4_lite_scoreboard` | **PASS** | `8` tests, `0` errors (pipelined 0-wait & multi-wait slaves, fault injection) |
| `tb_axi4_lite_soc_top` | **PASS** | `14` groups (`111` txns), `493` cycles, `0` errors/proto violations, scoreboard `wr=56 rd=55` |
| `tb_axi4_lite_soc_rand_stress` | **PASS** | `657` wr + `651` rd txns (`600`+`600` rand, seed `0x20261215`, `5931` cycles, **`52/52` cov bins**, `0` mismatches/proto violations) |
| `tb_axi4_lite_soc_wait` | **PASS** | `8` tests, `1616` cycles, `wr_wait=391`, `rd_wait=286`, `wr=139`, `rd=137`, `3` watchdog catches, `46/52` cov bins |

**Reusable Verification Infrastructure (`tb/`):**
- [axi4_lite_protocol_monitor.v](tb/axi4_lite_protocol_monitor.v) (passive AXI4-Lite stability, reset, X/Z, and ordering monitor)
- [axi4_lite_coverage.v](tb/axi4_lite_coverage.v) (`52`-bin functional scenario coverage tracker)
- [axi4_lite_soc_ref_model.v](tb/axi4_lite_soc_ref_model.v) (independent `DEPTH=16` FIFO scoreboard with response watchdog & `check_quiescent`)
- [axi4_lite_soc_wait_wrapper.v](tb/axi4_lite_soc_wait_wrapper.v) (simulation-only per-slot wait-state & hung-slave fault injector)

---

## 4. Synthesis Results (Yosys `0.66`, `synth/synth.ys`)

- **Check Status:** `PASS` (`rc = 0`, `0` problems, `0` inferred latches).
- **Hierarchical SoC (`axi4_lite_soc_top`):** `346` pre-synth RTLIL cells $\rightarrow$ `2071` post-synth generic cells, **`644` flip-flops** (`571 $_DFFE_PN0P_`, `4 $_DFFE_PN1P_`, `69 $_DFF_PN0_`).
- **`gpio_periph` Standalone Breakdown:** `457` cells, `160` FFs (`+32 $_DFF_PN0_` from the 2-FF input synchronizer; both `gpio_in_meta` and `gpio_in_sync` preserved in [axi4_lite_soc_top_netlist.v](synth/axi4_lite_soc_top_netlist.v)).

---

## 5. Known Limitations

- **Throughput & `PROT`:** `axi4_lite_slave_if` executes 1 outstanding write and 1 outstanding read (`3`-cycle minimum turnaround per channel) and leaves `reg_wr_prot`/`reg_rd_prot` (`6` hierarchical FFs) unused downstream.
- **No RTL Hardware Bus Watchdog:** Wait states and hung-slave timeout diagnostics are exercised via simulation wrapper `axi4_lite_soc_wait_wrapper.v` and `u_sb_watchdog`; production peripherals respond in zero wait states and production RTL lacks a bus timeout timer.
- **Parameterization & CDC Scope:** Fixed `NUM_SLOTS = 3` in `addr_decoder` / top wiring and 32-bit assumptions in `reg_bank` (`ADDR_WIDTH <= 34`) & `ctrl_status_regs`; raw `aresetn` lacks a reset-release synchronizer; 2-FF GPIO sync reduces metastability risk per pin without cross-pin deskew or RTL metastability simulation.
- **No Physical Sign-Off or Formal Proof:** Yosys reports generic technology-independent cells only (not FPGA LUTs, routing delay, $F_{\max}$, or STA slack); `axi4_lite_protocol_monitor` and `axi4_lite_coverage` do not replace SymbiYosys formal verification (`sby` not installed) or ARM AXI VIP compliance.

---

## 6. How to Reproduce

Run full compile, all `10` simulations, Yosys synthesis, and consolidated report generation (`sim/regression_report.md`):

```powershell
powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1
```

Override random seed:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1 -Seed 135792468
```

Standalone Yosys synthesis:

```powershell
yosys -l synth/synth.log -s synth/synth.ys
```
