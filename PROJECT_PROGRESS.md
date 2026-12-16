# AXI4-Lite SoC Subsystem — Project Progress

Status legend:
- **Planned**: Designed in architecture plan, not yet coded.
- **Implemented**: RTL written and compiles cleanly without syntax/elaboration errors.
- **Tested**: Self-checking testbench executed and passing in simulation (`iverilog` / `vvp`).
- **Verified**: Tested across edge cases, waveform-inspected (`.vcd`), and checked for synthesizability in Yosys.

---

## Environment & Tooling Audit

| Tool | Version / Path | Status |
| :--- | :--- | :--- |
| `iverilog` | Icarus Verilog 13.0 (`E:\msys64\ucrt64\bin\iverilog.exe`) | Available |
| `vvp` | Icarus Verilog runtime 13.0 (`E:\msys64\ucrt64\bin\vvp.exe`) | Available |
| `yosys` | Yosys 0.66 (`E:\msys64\ucrt64\bin\yosys.exe`) | Available |
| `gtkwave` | `E:\msys64\ucrt64\bin\gtkwave.exe` | Available |
| `python` (MSYS2 / `.venv`) | `3.14.10` (`E:\msys64\ucrt64\bin`) / `3.13.9` (`.venv`) | Available |
| `cocotb` / `FastAPI` / `PySide6` | `cocotb 2.1.0` / `fastapi 0.168.1` / `PySide6 6.12.1` | Available in `.venv` |
| `node` / `npm` | `v26.3.1` / `11.16.0` (`npm.cmd`) | Available |
| `verilator` / `sv2v` / `sby` / `make` | — | Not installed |

---

## Module Status Tracker

| # | Module | Status | RTL | Testbench | Sim Result | Yosys Check | Notes |
| :-: | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| 1 | `axi4_lite_slave_if` | **Verified** | [axi4_lite_slave_if.v](rtl/axi4_lite_slave_if.v) | [tb_axi4_lite_slave_if.v](tb/tb_axi4_lite_slave_if.v) | PASS (`10/10` tests, `133` cycles, `0` errors, `0` proto violations) | PASS (`0` problems, `0` latches, `73` RTL / `187` synth cells) | Reusable `axi4_lite_protocol_monitor` integrated |
| 2 | `reg_bank` | **Verified** | [reg_bank.v](rtl/reg_bank.v) | [tb_reg_bank.v](tb/tb_reg_bank.v) | PASS (`9/9` tests, `0` errors, `$finish` @ `1815` ns) | PASS (`0` problems, `0` latches, `92` RTL / `573` synth cells) | 8 × 32-bit RW regs, `WSTRB`, `SLVERR`, async active-low reset |
| 3 | `ctrl_status_regs` | **Verified** | [ctrl_status_regs.v](rtl/ctrl_status_regs.v) | [tb_ctrl_status_regs.v](tb/tb_ctrl_status_regs.v) | PASS (`8/8` tests, `0` errors, `$finish` @ `4605` ns) | PASS (`0` problems, `0` latches, `77` RTL / `562` synth cells) | `RW`/`RO`/`W1C`, counter, `SOFT_RST`, `IRQ_EN`, HW-set > W1C |
| 4 | `addr_decoder` | **Verified** | [addr_decoder.v](rtl/addr_decoder.v) | [tb_addr_decoder.v](tb/tb_addr_decoder.v) | PASS (`5/5` tests, `0` errors, `$finish` @ `130` ns) | PASS (`0` problems, `0` latches, `20` RTL / `64` synth cells) | Dual-channel independent decode, boundary & alias checks |
| 5 | `gpio_periph` | **Verified** | [gpio_periph.v](rtl/gpio_periph.v) | [tb_gpio_periph.v](tb/tb_gpio_periph.v) | PASS (`7/7` tests, `0` errors) | PASS (`0` problems, `0` latches, `54` RTL / `457` synth cells) | `GPIO_OUT`, `GPIO_OE`, 2-FF synchronized `GPIO_IN` (`RO`), `SCRATCH`, `WSTRB` |
| 6 | `resp_router` | **Verified** | [resp_router.v](rtl/resp_router.v) | [tb_resp_router.v](tb/tb_resp_router.v) | PASS (`5/5` tests, `0` errors, `$finish` @ `100` ns) | PASS (`0` problems, `0` latches, `30` RTL / `228` synth cells) | Independent R/W response routing, `DECERR` + `0xDEAD_BEEF` |
| 7 | `axi4_lite_soc_top` | **Verified** | [axi4_lite_soc_top.v](rtl/axi4_lite_soc_top.v) | [tb_axi4_lite_soc_top.v](tb/tb_axi4_lite_soc_top.v) | PASS (`14/14` groups, `111` txns, `493` cycles, `0` errors, `0` proto violations, `wr=56 rd=55`) | PASS (`0` problems, `0` latches, `346` RTL / `2071` synth cells) | Integrated protocol monitor + independent FIFO scoreboard; [synth.log](synth/synth.log) |

---

## Advanced Verification Framework Status

| Component | File | Scope / Results |
| :--- | :--- | :--- |
| Reusable Protocol Monitor | [axi4_lite_protocol_monitor.v](tb/axi4_lite_protocol_monitor.v) | Integrated across `tb_axi4_lite_slave_if`, `tb_axi4_lite_soc_top`, and `tb_axi4_lite_soc_rand_stress`; `0` violations across all runs |
| Functional Coverage Tracker | [axi4_lite_coverage.v](tb/axi4_lite_coverage.v) | `52 / 52` simulation scenario bins hit (`0` missed); simulation coverage only, not formal verification |
| Transaction-Level Scoreboard | [axi4_lite_soc_ref_model.v](tb/axi4_lite_soc_ref_model.v) | FSM-independent `AW`/`W`/`B`/`AR`/`R` FIFO scoreboard (`DEPTH=16`, watchdog timeout, `check_quiescent`); checks responses, `RDATA`, `gpio_out`/`gpio_oe`, `irq_out`, missing/duplicate/unexpected txns; `0` mismatches |
| Scoreboard Unit & Fault TB | [tb_axi4_lite_scoreboard.v](tb/tb_axi4_lite_scoreboard.v) | Directed `8`-test suite verifying pipelined 0-wait slaves, multi-cycle wait-state slaves, reset flush, and negative fault injection (`8/8` **PASS**) |
| SoC Wait-State Wrapper & TB | [axi4_lite_soc_wait_wrapper.v](tb/axi4_lite_soc_wait_wrapper.v), [tb_axi4_lite_soc_wait.v](tb/tb_axi4_lite_soc_wait.v) | Simulation-only per-slot wait/hang injection across real SoC fabric (`8/8` tests, `1616` cycles, `wr_wait=391`, `rd_wait=286`, `wr=139`, `rd=137`, `3` watchdog catches, `46/52` cov bins, `0` errors — **PASS**) |
| Randomized & Stress Suite | [tb_axi4_lite_soc_rand_stress.v](tb/tb_axi4_lite_soc_rand_stress.v) | `600` random writes + `600` random reads + stress (`657` wr + `651` rd txns over `5931` cycles, seed `0x20261215` + alternate seed `135792468`) — **PASS** |
| Regression Automation | [run_regression.ps1](scripts/run_regression.ps1) | Compiles & runs all `10` testbenches + Yosys synthesis; saves [regression_report.md](sim/regression_report.md); exits `0` on full pass / `1` on failure |

---

## Activity Log

- **2026-12-14**:
  - Audited workspace and verified EDA tools (`iverilog 13.0`, `vvp 13.0`, `yosys 0.66`, `gtkwave`, `python 3.14.10`).
  - Created project structure, [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), and initialized `PROJECT_PROGRESS.md`.
  - Implemented and simulated Module 1 (`axi4_lite_slave_if`).
- **2026-12-15**:
  - Strengthened Module 1 wait-state assertions and clarified `reg_*_en` hold-until-ready semantics.
  - Implemented and verified Modules 2–7 (`reg_bank`, `ctrl_status_regs`, `addr_decoder`, `gpio_periph`, `resp_router`, `axi4_lite_soc_top`), ran VCD checks, and ran Yosys synthesis (`0` warnings, `0` latches, `2039` generic cells, `612` FFs).
  - Built Advanced Verification Framework: reusable `axi4_lite_protocol_monitor`, `axi4_lite_coverage` (`52` bins), black-box `axi4_lite_soc_ref_model`, and `tb_axi4_lite_soc_rand_stress` (`1200` randomized + stress transactions).
  - Integrated `axi4_lite_protocol_monitor` into `tb_axi4_lite_slave_if` and `tb_axi4_lite_soc_top` (fixing `t=0` `aresetn`/master initialization).
  - Created [scripts/run_regression.ps1](scripts/run_regression.ps1), verified all `8` testbenches + Yosys synthesis pass with `0` warnings and `0` errors (`sim/regression_report.md`), and updated `README.md` and `PROJECT_PROGRESS.md`.
  - Completed Assignment 3 RTL Quality Audit & FPGA Readiness Analysis (no RTL modified): generated standalone per-module & flattened Yosys stats (`synth/module_stats.log`) and created [RTL_QUALITY_AUDIT.md](docs/RTL_QUALITY_AUDIT.md), [SYNTHESIS_STATISTICS.md](docs/SYNTHESIS_STATISTICS.md), [TIMING_READINESS.md](docs/TIMING_READINESS.md), [FPGA_PORTABILITY.md](docs/FPGA_PORTABILITY.md), and [OPTIMIZATION_ROADMAP.md](docs/OPTIMIZATION_ROADMAP.md).
  - Implemented 2-stage GPIO input synchronizer (`gpio_in_meta` -> `gpio_in_sync` with `ASYNC_REG = "TRUE"`) in [gpio_periph.v](rtl/gpio_periph.v), updated `axi4_lite_soc_ref_model.v`, `tb_gpio_periph.v`, and `tb_axi4_lite_soc_top.v`, re-ran full regression (`8/8` testbenches PASS, `0` errors/warnings, Yosys `644` FFs / `+32 $_DFF_PN0_`, `0` latches), and documented in [GPIO_SYNCHRONIZATION.md](docs/GPIO_SYNCHRONIZATION.md).
  - Replaced cycle-coupled reference model with an independent transaction-level AXI4-Lite FIFO scoreboard in [axi4_lite_soc_ref_model.v](tb/axi4_lite_soc_ref_model.v), created directed & fault-injection suite [tb_axi4_lite_scoreboard.v](tb/tb_axi4_lite_scoreboard.v), integrated into both [tb_axi4_lite_soc_top.v](tb/tb_axi4_lite_soc_top.v) and [tb_axi4_lite_soc_rand_stress.v](tb/tb_axi4_lite_soc_rand_stress.v), updated [run_regression.ps1](scripts/run_regression.ps1), and verified `9/9` testbenches + Yosys synthesis PASS (`0` errors, `0` warnings) across both default (`0x20261215`) and alternate (`135792468`) seeds.
  - Added simulation-only Integrated SoC Wait-State Verification via [axi4_lite_soc_wait_wrapper.v](tb/axi4_lite_soc_wait_wrapper.v) and [tb_axi4_lite_soc_wait.v](tb/tb_axi4_lite_soc_wait.v) (zero production RTL changes), integrated as Target 10 in [run_regression.ps1](scripts/run_regression.ps1), verified `10/10` testbenches + Yosys synthesis PASS (`0` errors, `wr_wait=391`, `rd_wait=286`, `3` watchdog catches), and documented in [WAIT_STATE_VERIFICATION.md](docs/WAIT_STATE_VERIFICATION.md).
  - Completed housekeeping pass: removed empty `0`-byte scratch file `ttest.v`, aligned all counts across `README.md` and `PROJECT_PROGRESS.md`, added [FINAL_PROJECT_STATUS.md](FINAL_PROJECT_STATUS.md), and refreshed [AXI4_Lite_Project_Review.zip](AXI4_Lite_Project_Review.zip) & [REVIEW_PACKAGE_MANIFEST.md](REVIEW_PACKAGE_MANIFEST.md).
  - Implemented **AXI4-Lite SoC Explorer (Phase 1 — Simulation Backend)** without modifying production RTL (`rtl/*.v`) or existing testbenches: reusable Cocotb BFM [axi4_lite_driver.py](backend/axi4_lite_driver.py), persistent VPI stdio JSON-RPC worker [sim_worker.py](backend/sim_worker.py), thread-safe [soc_controller.py](backend/soc_controller.py), FastAPI + WebSocket server [main.py](backend/main.py), pytest suite `backend/tests/` (`8/8` tests passed), live `uvicorn` probe verified, and documented in [EXPLORER_ARCHITECTURE.md](docs/EXPLORER_ARCHITECTURE.md) & [SIMULATION_BACKEND.md](docs/SIMULATION_BACKEND.md).
  - Implemented **AXI4-Lite SoC Explorer (Phase 2 — Interactive Web Dashboard)** in `frontend/` using React, TypeScript, and Vite with zero RTL or backend changes: Simulation Control, AXI4-Lite Transaction Driver (`WSTRB`, `AW/W` skew, `BREADY`/`RREADY` delay), 17-register Explorer, 32-bit GPIO & 2-FF sync inspector, Counter/IRQ/W1C controls, Transaction History, and live `/ws/events` stream. Verified `tsc --noEmit && vite build`, `vitest run` (`4/4` tests passed), and end-to-end browser verification (including backend disconnect/reconnect); documented in [WEB_DASHBOARD.md](docs/WEB_DASHBOARD.md).
  - Implemented **AXI4-Lite SoC Explorer (Phase 3 — PySide6 Desktop Application)** in `desktop/` using PySide6, `httpx`, and `websockets` over `QThread` workers against the existing FastAPI + Cocotb/Icarus backend (zero RTL/backend/frontend modifications): responsive dark UI covering Sections A–G, single-flight busy guard, heartbeat & WebSocket auto-reconnect, live screenshot verification, and `desktop/tests/test_desktop.py` passing (`2/2` tests); documented in [DESKTOP_APPLICATION.md](docs/DESKTOP_APPLICATION.md).
  - Completed **Final Portfolio Release Preparation**: refined README and Explorer docs into consistent first-person engineering prose, organized verified Web & Desktop screenshots under `docs/screenshots/`, created [PROJECT_SHOWCASE.md](docs/PROJECT_SHOWCASE.md), [DEMO_SCRIPT.md](docs/DEMO_SCRIPT.md), [.gitignore](.gitignore), root [requirements.txt](requirements.txt) (plus explicit `find_libpython` in `backend/requirements.txt` and `pytest` in `desktop/requirements.txt`), and [RELEASE_CHECKLIST.md](RELEASE_CHECKLIST.md).

---

## Remaining Limitations

- **Single-outstanding non-pipelined slave interface:** `axi4_lite_slave_if` handles 1 outstanding write and 1 outstanding read (`3`-cycle minimum turnaround per direction) with `AWPROT`/`ARPROT` latched into `reg_wr_prot`/`reg_rd_prot` (`6` unused hierarchical FFs) and ignored downstream.
- **No hardware bus timeout in RTL:** Integrated wait states are verified via simulation-only `axi4_lite_soc_wait_wrapper.v`, and hung-slave detection lives in the scoreboard watchdog (`u_sb_watchdog`), while production peripherals respond in `0` wait states and `axi4_lite_slave_if` lacks a hardware timeout timer.
- **Parameterization & FPGA readiness gaps:** `addr_decoder` (`NUM_SLOTS=3`), `reg_bank` (`ADDR_WIDTH <= 34`, 4-byte `WSTRB`), and `ctrl_status_regs` (32-bit padding) contain fixed width/slot assumptions; raw `aresetn` lacks a reset-release synchronizer; `gpio_in` is 2-FF synchronized per bit (no multi-bit bus skew deskew or glitch filter).
- **Generic synthesis vs. physical sign-off:** Yosys `0.66` provides technology-independent cell counts (`346` pre-synth / `2071` post-synth generic cells, `644` FFs, `0` latches), not FPGA LUT usage, routing delay, STA/$F_{\max}$, or physical FPGA deployment; `axi4_lite_protocol_monitor` + `axi4_lite_coverage` (`52/52` simulation bins in rand/stress, `46/52` in wait-state) do not constitute formal verification (`sby` not installed) or ARM AXI VIP compliance certification.
