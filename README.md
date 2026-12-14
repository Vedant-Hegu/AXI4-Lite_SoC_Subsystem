# AXI4-Lite SoC Subsystem

A modular, synthesizable 32-bit **AXI4-Lite SoC Subsystem** built in IEEE 1364-2001/2005 Verilog, integrating an AXI4-Lite slave protocol bridge, dual-channel address decoder, response router, three memory-mapped peripherals (`reg_bank`, `ctrl_status_regs`, `gpio_periph`), and an automated verification framework with protocol monitors, functional coverage, a black-box reference model, and randomized stress testing.

---

## Directory Structure

```text
AXI4_Lite_Project/
├── docs/
│   ├── ARCHITECTURE.md                # Architecture, memory map, interfaces & limits
│   ├── RTL_QUALITY_AUDIT.md           # Static & tool audit of all 7 RTL modules
│   ├── SYNTHESIS_STATISTICS.md        # Module-wise, hierarchical & flattened Yosys stats
│   ├── TIMING_READINESS.md            # Critical path & STA prerequisite analysis
│   ├── FPGA_PORTABILITY.md            # Vendor neutrality, reset/I/O & board wrapper guide
│   └── OPTIMIZATION_ROADMAP.md        # Prioritized future improvement tasks
├── rtl/
│   ├── axi4_lite_slave_if.v           # Module 1: 5-channel AXI4-Lite slave interface
│   ├── reg_bank.v                     # Module 2: 8 x 32-bit RW register bank with WSTRB
│   ├── ctrl_status_regs.v             # Module 3: Control/status, counter, IRQ, W1C CSRs
│   ├── addr_decoder.v                 # Module 4: Independent read/write address decoder
│   ├── gpio_periph.v                  # Module 5: 32-bit GPIO & scratchpad peripheral
│   ├── resp_router.v                  # Module 6: Read/write response & DECERR router
│   └── axi4_lite_soc_top.v            # Module 7: Top-level SoC subsystem integration
├── tb/
│   ├── axi4_lite_protocol_monitor.v   # Reusable passive AXI4-Lite protocol monitor
│   ├── axi4_lite_coverage.v           # Simulation functional coverage tracker (52 bins)
│   ├── axi4_lite_soc_ref_model.v      # Cycle-accurate black-box golden reference model
│   ├── tb_axi4_lite_slave_if.v        # Unit TB for axi4_lite_slave_if (10 tests)
│   ├── tb_reg_bank.v                  # Unit TB for reg_bank (9 tests)
│   ├── tb_ctrl_status_regs.v          # Unit TB for ctrl_status_regs (8 tests)
│   ├── tb_addr_decoder.v              # Unit TB for addr_decoder (5 tests)
│   ├── tb_gpio_periph.v               # Unit TB for gpio_periph (6 tests)
│   ├── tb_resp_router.v               # Unit TB for resp_router (5 tests)
│   ├── tb_axi4_lite_soc_top.v         # Directed SoC TB (13 groups / 104 AXI txns)
│   └── tb_axi4_lite_soc_rand_stress.v # Randomized + negative/stress SoC TB (1308 txns)
├── scripts/
│   └── run_regression.ps1             # Automated compile, sim, Yosys & report runner
├── sim/                               # Compiled .vvp, .vcd waveforms & regression_report.md
├── synth/
│   ├── synth.ys                       # Yosys elaboration & generic synthesis script
│   ├── synth.log                      # Full Yosys synthesis log
│   ├── module_stats.log               # Standalone per-module Yosys synthesis logs
│   └── axi4_lite_soc_top_netlist.v    # Generic synthesized Verilog netlist
├── PROJECT_PROGRESS.md                # Status tracker, results & engineering log
└── README.md                          # Project overview, build, verification & synth guide
```

---

## Architecture & Memory Map

Full architecture diagrams and register bitfields are documented in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

| Address Range | Slot | Peripheral / Region | Key Features |
| :--- | :---: | :--- | :--- |
| `0x0000_0000` – `0x0000_00FF` | 0 | `reg_bank` | 8 × 32-bit `RW` registers (`0x00`..`0x1C`), byte-level `WSTRB`, `SLVERR` on unaligned or `>= 0x20`. |
| `0x0000_0100` – `0x0000_01FF` | 1 | `ctrl_status_regs` | `CTRL` (`0x00`, `RW`), `STATUS` (`0x04`, `RO`/`W1C`), `THRESHOLD` (`0x08`, `RW`), `COUNT` (`0x0C`, `RO`), `PERIPH_ID` (`0x10`, `RO`, `0xA410_0100`), `irq_out`. |
| `0x0000_0200` – `0x0000_02FF` | 2 | `gpio_periph` | `GPIO_OUT` (`0x00`, `RW`), `GPIO_OE` (`0x04`, `RW`), `GPIO_IN` (`0x08`, `RO`), `SCRATCH` (`0x0C`, `RW`), external `gpio_in`/`gpio_out`/`gpio_oe`. |
| `0x0000_0300` – `0xFFFF_FFFF` | — | Unmapped | `addr_decoder` masks all peripheral enables; `resp_router` returns `DECERR` (`2'b11`) and `32'hDEAD_BEEF` on read. |

---

## Verification Architecture

1. **Reusable Protocol Monitor (`tb/axi4_lite_protocol_monitor.v`)**:
   - Instantiated passively in `tb_axi4_lite_slave_if`, `tb_axi4_lite_soc_top`, and `tb_axi4_lite_soc_rand_stress`.
   - Checks `VALID` retention until handshake, payload stability while `VALID=1 && READY=0` across all 5 channels, `B`/`R` stability under backpressure, no duplicate transaction acceptance or phantom completions (`MAX_OUTSTANDING_WR=1`, `MAX_OUTSTANDING_RD=1`), no illegal `EXOKAY` (`2'b01`), reset `VALID=0` behavior, and no post-reset `X`/`Z` values, reporting exact cycle, timestamp, and signal name on any violation.
2. **Functional Coverage Tracker (`tb/axi4_lite_coverage.v`)**:
   - Passively tracks `52` simulation bins covering `AW`-before-`W`, `W`-before-`AW`, simultaneous `AW`+`W`, same-cycle R/W handshakes & overlap, `BREADY`/`RREADY` short and long (`>= 10` cycle) stalls, all 4 address regions, valid/unaligned/OOB/`RO`-write addresses, `OKAY`/`SLVERR`/`DECERR` responses, full/zero/single-byte/multi-byte `WSTRB` patterns, idle and active-transaction resets, GPIO direction modes/changes, and CSR threshold/one-shot/auto-reload/IRQ/`W1C`/`SOFT_RST`/`0xFF`-saturation events.
3. **Cycle-Accurate Black-Box Golden Reference Model (`tb/axi4_lite_soc_ref_model.v`)**:
   - Observes only external subsystem pins (`aclk`, `aresetn`, `s_axi_*`, `gpio_in`, `gpio_out`, `gpio_oe`, `irq_out`).
   - Predicts and verifies `BVALID`, `BRESP`, `RVALID`, `RDATA`, `RRESP`, `gpio_out`, `gpio_oe`, and `irq_out` on every clock cycle (including live `COUNT`, `STATUS`, `GPIO_IN`, and `0xDEAD_BEEF` fault reads).
4. **Randomized & Negative/Stress Testbench (`tb/tb_axi4_lite_soc_rand_stress.v`)**:
   - **Phase A (Deterministic Pseudo-Random)**: `600` random writes + `600` random reads (`1200` randomized AXI transactions) running concurrently across independent write/read drivers with reproducible seed `0x20261215` (`539365909`, overridable via `+SEED=<int>`).
   - **Phase B (Negative & Stress)**: `25`-cycle `BREADY`/`RREADY` stalls with queued requests, `20`-cycle `AW`/`W` skew under active reads, `32` consecutive writes + `32` consecutive reads, boundary/unaligned/alias sweeps, `MATCH_COUNT == 0xFF` overflow saturation + repeated `W1C`, dynamic `GPIO_OE` switching, and reset during idle and every active channel state.

---

## Build, Regression & Synthesis Commands

### Full Automated Regression (Recommended)
```powershell
powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1
# Optional custom random seed:
powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1 -Seed 135792468
```
Compiles all `8` testbench targets with `iverilog -g2005 -Wall`, runs all simulations, runs `yosys` synthesis (`synth/synth.ys`), writes the consolidated report to `sim/regression_report.md`, and exits with code `1` on any failure (`0` when all pass).

### Individual Commands
```powershell
# Unit & directed system testbenches
iverilog -g2005 -Wall -o sim/tb_axi4_lite_slave_if.vvp rtl/axi4_lite_slave_if.v tb/axi4_lite_protocol_monitor.v tb/tb_axi4_lite_slave_if.v; vvp sim/tb_axi4_lite_slave_if.vvp
iverilog -g2005 -Wall -o sim/tb_reg_bank.vvp rtl/reg_bank.v tb/tb_reg_bank.v; vvp sim/tb_reg_bank.vvp
iverilog -g2005 -Wall -o sim/tb_ctrl_status_regs.vvp rtl/ctrl_status_regs.v tb/tb_ctrl_status_regs.v; vvp sim/tb_ctrl_status_regs.vvp
iverilog -g2005 -Wall -o sim/tb_addr_decoder.vvp rtl/addr_decoder.v tb/tb_addr_decoder.v; vvp sim/tb_addr_decoder.vvp
iverilog -g2005 -Wall -o sim/tb_gpio_periph.vvp rtl/gpio_periph.v tb/tb_gpio_periph.v; vvp sim/tb_gpio_periph.vvp
iverilog -g2005 -Wall -o sim/tb_resp_router.vvp rtl/resp_router.v tb/tb_resp_router.v; vvp sim/tb_resp_router.vvp
iverilog -g2005 -Wall -o sim/tb_axi4_lite_soc_top.vvp rtl/axi4_lite_slave_if.v rtl/addr_decoder.v rtl/reg_bank.v rtl/ctrl_status_regs.v rtl/gpio_periph.v rtl/resp_router.v rtl/axi4_lite_soc_top.v tb/axi4_lite_protocol_monitor.v tb/tb_axi4_lite_soc_top.v; vvp sim/tb_axi4_lite_soc_top.vvp

# Randomized + stress testbench
iverilog -g2005 -Wall -o sim/tb_axi4_lite_soc_rand_stress.vvp rtl/axi4_lite_slave_if.v rtl/addr_decoder.v rtl/reg_bank.v rtl/ctrl_status_regs.v rtl/gpio_periph.v rtl/resp_router.v rtl/axi4_lite_soc_top.v tb/axi4_lite_protocol_monitor.v tb/axi4_lite_coverage.v tb/axi4_lite_soc_ref_model.v tb/tb_axi4_lite_soc_rand_stress.v
vvp sim/tb_axi4_lite_soc_rand_stress.vvp

# Waveform viewer (optional)
gtkwave sim/tb_axi4_lite_soc_top.vcd

# Yosys synthesis check
yosys -l synth/synth.log -s synth/synth.ys
```

---

## Verification, Coverage & Synthesis Results

### Regression Summary
| Target | Compile (`-g2005 -Wall`) | Result | Details |
| :--- | :---: | :---: | :--- |
| `tb_axi4_lite_slave_if` | PASS (0 warn) | **PASS** | `10/10` tests, `133` cycles, `0` errors, `0` protocol violations. |
| `tb_reg_bank` | PASS (0 warn) | **PASS** | `9/9` tests, `0` errors. |
| `tb_ctrl_status_regs` | PASS (0 warn) | **PASS** | `8/8` tests, `0` errors. |
| `tb_addr_decoder` | PASS (0 warn) | **PASS** | `5/5` tests, `0` errors. |
| `tb_gpio_periph` | PASS (0 warn) | **PASS** | `6/6` tests, `0` errors. |
| `tb_resp_router` | PASS (0 warn) | **PASS** | `5/5` tests, `0` errors. |
| `tb_axi4_lite_soc_top` | PASS (0 warn) | **PASS** | `13/13` test groups (`104` txns), `457` cycles, `0` errors, `0` protocol violations. |
| `tb_axi4_lite_soc_rand_stress` | PASS (0 warn) | **PASS** | Seed `0x20261215` (`539365909`): `5931` cycles, `657` wr + `651` rd txns (`1200` random), `0` proto violations, `0` ref mismatches, `52/52` coverage bins hit. Also passed with alternate seed `135792468`. |
| `yosys` (`synth/synth.ys`) | — | **PASS** | `0` RTL warnings, `0` inferred latches, `0` `check` problems (`345` pre-synth RTL cells, `2039` post-synth generic cells, `612` FFs). |

### Bugs Discovered & Fixes Applied
- **RTL bugs discovered**: **0** genuine functional RTL bugs were uncovered by the randomized/stress/reference-model suite; all 7 RTL modules and their interfaces remain unchanged.
- **Verification & automation issues fixed**:
  1. `tb_axi4_lite_slave_if.v` and `tb_axi4_lite_soc_top.v` previously left `aresetn` and master signals uninitialized until the first `@(posedge aclk)`; initialized `aresetn=0` and master signals to `0` at `t=0` so `axi4_lite_protocol_monitor` sees valid reset state from cycle 1.
  2. `tb_axi4_lite_soc_rand_stress.v` initially missed the `reset_idle` coverage bin and printed the post-`$random` mutated seed; added an explicit idle reset case and saved `initial_seed`.
  3. `axi4_lite_soc_ref_model.v` previously generated an Icarus `-Wall` `@*` array sensitivity warning on `ref_rb[0:7]`; replaced with scalar `ref_rb0`..`ref_rb7` registers (`0` warnings).
  4. `scripts/run_regression.ps1` initially matched Yosys's `"No latch inferred"` diagnostic as a latch failure; fixed with line-anchored case-sensitive regex (`(?m)^Latch inferred` and `'\$dlatch'`).

---

## Engineering Audit & FPGA Readiness Reports

- [RTL Quality Audit Report](docs/RTL_QUALITY_AUDIT.md)
- [Module-Wise Synthesis Statistics](docs/SYNTHESIS_STATISTICS.md)
- [Timing-Readiness Report](docs/TIMING_READINESS.md)
- [FPGA Portability Report](docs/FPGA_PORTABILITY.md)
- [Recommended Future Optimization Tasks](docs/OPTIMIZATION_ROADMAP.md)

---

## Remaining Verification & Design Limitations

- **Functional coverage is not formal verification**: Coverage measures exercised simulation scenarios (`52/52` bins), not exhaustive mathematical proof (`sby` is not installed).
- **Not an official ARM AXI VIP**: `axi4_lite_protocol_monitor` checks core AXI4-Lite handshake, payload stability, reset, X/Z, and transaction ordering invariants, but does not claim official ARM VIP compliance.
- **Non-pipelined slave & zero-wait-state peripherals**: `axi4_lite_slave_if` supports 1 outstanding write and 1 outstanding read at a time (`3`-cycle minimum period per channel). Peripheral wait-state stalls (`reg_*_ready=0`) are unit-tested in `tb_axi4_lite_slave_if` and `tb_resp_router`, while the integrated SoC peripherals respond in zero wait states.
- **No FPGA deployment or timing closure**: Synthesizability was checked using Yosys technology-independent generic cells only; no FPGA place-and-route or static timing closure was executed.
