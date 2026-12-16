# AXI4-Lite SoC Project — Progress & Learning Handoff

**Last updated:** 15 December 2026  
**Status:** RTL implementation, advanced simulation verification, RTL quality audit, synthesis analysis, timing-readiness assessment, and FPGA portability analysis reported complete.

> Results below are based on Antigravity's reports. The source RTL, testbenches, and logs have not yet been independently audited in this ChatGPT session.

## 1. Project objective

Build a small memory-mapped AXI4-Lite SoC subsystem with three peripherals, independent read/write handling, address decoding, response routing, and interrupt output.

- Address/data width: 32 bits.
- Peripheral slot size: 256 bytes.
- HDL: IEEE 1364-2001/2005 Verilog.
- Tools: Icarus Verilog 13.0, Yosys 0.66, GTKWave, Python 3.14.10, Git.

## 2. Architecture and memory map

| Global address range | Peripheral | Function |
|---|---|---|
| `0x0000_0000–0x0000_00FF` | `reg_bank` | Eight 32-bit general-purpose RW registers |
| `0x0000_0100–0x0000_01FF` | `ctrl_status_regs` | Control/status CSRs, counter and interrupt |
| `0x0000_0200–0x0000_02FF` | `gpio_periph` | GPIO input/output/direction and scratch register |
| `0x0000_0300–0xFFFF_FFFF` | Unmapped | DECERR response |

### Seven RTL modules

1. `axi4_lite_slave_if.v` — AXI4-Lite AW/W/B/AR/R protocol front-end and internal register bus.
2. `reg_bank.v` — eight 32-bit RW registers with byte strobes.
3. `ctrl_status_regs.v` — control/status registers, programmable counter, overflow and IRQ logic.
4. `addr_decoder.v` — independent read/write address decoding.
5. `gpio_periph.v` — GPIO input, output, direction and scratch functionality.
6. `resp_router.v` — peripheral response routing and unmapped access handling.
7. `axi4_lite_soc_top.v` — complete subsystem integration.

## 3. RTL implementation and directed verification

- `axi4_lite_slave_if`: independent AW/W capture, independent read/write FSMs, one outstanding read and one outstanding write, stable requests during downstream wait states, stable responses during backpressure. **10/10 tests passed.**
- `reg_bank`: eight 32-bit registers, WSTRB byte writes, alignment/index checks, SLVERR for invalid offsets. **9/9 tests passed.**
- `ctrl_status_regs`: CTRL, STATUS, THRESHOLD, COUNT and PERIPH_ID; one-shot/auto-reload counter; sticky overflow and W1C; hardware set wins over simultaneous clear. **8/8 tests passed.**
- `addr_decoder`: independent read/write slot decoding and unmapped detection. **5/5 tests passed.**
- `gpio_periph`: GPIO input/output/direction and scratch register. **6/6 tests passed.**
- `resp_router`: response/data selection and DECERR handling. **5/5 tests passed.**
- `axi4_lite_soc_top`: **13/13 test groups**, 104 end-to-end transactions, 0 reported errors.

## 4. Advanced verification framework

### Added files
- `axi4_lite_protocol_monitor.v`
- `axi4_lite_coverage.v`
- `axi4_lite_soc_ref_model.v`
- `tb_axi4_lite_soc_rand_stress.v`
- `scripts/run_regression.ps1`

### Protocol monitor
Checks VALID retention, payload stability during backpressure across AW/W/B/AR/R, B/R response stability, outstanding transaction limits, phantom completions, illegal EXOKAY, reset behavior and post-reset X/Z values. Failure reports include cycle, simulation time, signal and description.

### Functional coverage
Tracks 52 simulation scenario bins, including handshake orderings, same-cycle read/write, response stalls, address regions, invalid address classes, response codes, WSTRB patterns, reset scenarios, GPIO changes and CSR behaviors.

**Qualification:** 52/52 means all defined simulation bins were hit. It does not prove every possible behavior and is not formal verification.

### Black-box reference model
`axi4_lite_soc_ref_model.v` observes top-level pins and predicts response/peripheral outputs, including B/R responses, read data, GPIO outputs/direction and IRQ. Its independence from the DUT and cycle accuracy should be confirmed during source-level review.

### Randomized and stress testing
Default seed: `0x20261215` (`539365909`), overridable with `+SEED=`.

Reported default-seed results:
- 5,931 clock cycles.
- 657 checked writes, including 600 random writes.
- 651 checked reads, including 600 random reads.
- 0 protocol violations.
- 0 reference-model mismatches.
- 0 directed stress errors.
- 52/52 coverage bins hit.

Alternate seed `135792468` also reportedly passed.

### Automated regression
`run_regression.ps1` compiles all eight testbenches with `iverilog -g2005 -Wall`, runs `vvp`, checks PASS/error tags, runs Yosys synthesis, generates `regression_report.md`, and exits nonzero on failure.

Reported result: exit code 0, zero compilation warnings and errors.

## 5. RTL quality audit

Full report: `RTL_QUALITY_AUDIT.md`

Reported findings:
- 0 inferred latches.
- 0 Icarus `-Wall` warnings.
- 0 Yosys `check` problems.
- Stateful modules use asynchronous active-low reset.
- Sequential blocks use nonblocking assignments; combinational blocks use blocking assignments.
- 0 genuine RTL defects reported.
- No RTL files modified during the audit.

Maintainability observations:
- Six AWPROT/ARPROT FFs are stored but not consumed downstream in the current top-level design; flattening removes them.
- `addr_decoder` declares `NUM_SLOTS=3` but hardcodes three slots, so it is not fully generic.
- `ctrl_status_regs` has padding assumptions tied to 32-bit data width.
- `resp_router` uses a linear OR structure, suitable for three slots but scaling linearly.

## 6. Yosys synthesis analysis

Tool: Yosys 0.66.  
Full report: `SYNTHESIS_STATISTICS.md`  
Logs: `synth.log`, `module_stats.log`

| Module | Pre-synth RTLIL cells | Post-synth generic cells | FFs | Combinational cells |
|---|---:|---:|---:|---:|
| `reg_bank` | 92 | 572 standalone / 573 in SoC | 256 | 316 / 317 |
| `ctrl_status_regs` | 77 | 566 standalone / 562 in SoC | 77 | 489 / 485 |
| `gpio_periph` | 53 | 425 | 128 | 297 |
| `resp_router` | 30 | 228 | 0 | 228 |
| `axi4_lite_slave_if` | 73 | 187 | 151 | 36 |
| `addr_decoder` | 20 | 64 | 0 | 64 |
| **Hierarchical SoC** | **345** | **2039** | **612** | **1427** |
| **Flattened SoC** | — | **2212** (includes 6 `$scopeinfo`) | **606** | **1600** |

### Reported 612-FF breakdown
- `reg_bank`: 256 (41.8%).
- `axi4_lite_slave_if`: 151 (24.7%).
- `gpio_periph`: 128 (20.9%).
- `ctrl_status_regs`: 77 (12.6%).

Flattening removes six unconsumed protection-bit FFs (`reg_wr_prot` and `reg_rd_prot`) across module boundaries.

**Important:** Generic Yosys cell counts are not FPGA LUT counts, physical area, or timing results.

## 7. Timing readiness

Full report: `TIMING_READINESS.md`

Likely critical combinational paths:
1. Read return: registered read address → address decode → peripheral read mux → response router → AXI read response registers.
2. CSR counter: count/threshold registers → comparator → match-event logic → counter/status update logic.
3. Write decode: registered write address → address decode → peripheral validation → response routing and write response registers.

The interface registers requests and outputs, avoiding direct combinational feedthrough from external AXI inputs to AXI outputs.

Generic Yosys synthesis does not provide target-specific cell/routing delays, clock skew or recovery/removal timing. Actual Fmax and slack require a target technology flow, constraints and static timing analysis. No physical timing closure has been performed.

## 8. FPGA portability

Full report: `FPGA_PORTABILITY.md`

Reported: IEEE 1364-2001/2005 Verilog, no vendor-specific primitives, tri-state buffers or synthesis attributes in the current RTL. No FPGA deployment has been performed.

Pre-deployment work:
1. Add a board-level clock/reset wrapper and synchronise reset deassertion appropriately.
2. Add two-flop synchronisers for asynchronous GPIO inputs where appropriate.
3. Add top-level bidirectional I/O buffer/pin wrapper for physical GPIO.
4. Connect an AXI master or processor.
5. Add board-specific pin and clock constraints.
6. Run vendor synthesis, place-and-route and static timing analysis.

## 9. Optimization roadmap

Full reports: `OPTIMIZATION_ROADMAP.md`

Priorities:
- Decide whether unused protection bits should be removed/gated or used for access protection.
- Build an FPGA board wrapper with clock/reset and GPIO synchronisation.
- Consider pipelining CSR compare or read mux paths if a higher clock target requires it.
- Consider back-to-back/pipelined AXI handshakes as a future architectural enhancement.
- Improve decoder parameterization if expanding beyond three slots.

Do not claim an optimization as implemented until it is changed, tested and measured.

## 10. Known limitations and accurate claims

- One outstanding read and one outstanding write at a time; interface is non-pipelined.
- Integrated peripherals currently use zero-wait-state behavior; internal downstream wait states are unit-tested.
- No official ARM AXI VIP compliance claim.
- No formal verification claim.
- No FPGA deployment.
- No place-and-route or physical timing closure.
- No vendor-specific resource or Fmax claim.
- AWPROT/ARPROT are stored/forwarded but no privilege filtering is implemented.
- Reference model and RTL/testbench code still need independent source-level review.

## 11. Learning progress with ChatGPT

Covered:
1. AXI master and slave roles.
2. Five channels: AW, W, B, AR and R.
3. VALID/READY handshake; transfer occurs on `VALID && READY`.
4. Backpressure and payload stability.
5. Independent AW and W capture.
6. Nonblocking assignment timing for internal request generation.
7. AR acceptance versus R response completion.
8. Address decoding and local peripheral offsets.
9. DECERR versus SLVERR.
10. High-level write path through interface, decoder, peripheral and response router.

### Current learning checkpoint — Practice 9
A processor writes:
```text
Address = 0x00000005
Data    = 0x12345678
WSTRB   = 1111
```

Choices:
- A) OKAY
- B) SLVERR — address maps to register bank but is unaligned
- C) DECERR — no peripheral mapped
- D) EXOKAY

Correct answer: **B — SLVERR**, because the address is inside the register-bank region but is not word-aligned.

### Next learning sequence
1. Word alignment and why 32-bit register offsets advance by four.
2. Internal register-bus request/ready handshake.
3. Address decoder versus response router.
4. GPIO register behavior.
5. CSR semantics: RW, RO, W1C and self-clearing bits.
6. Full read/write transactions cycle by cycle.
7. FSM implementation and nonblocking assignment timing.
8. Testbench architecture and reference-model independence.
9. VCD waveform interpretation.
10. Yosys synthesis and timing analysis.
11. Source-level review of all seven RTL modules.
12. Interview preparation and accurate resume wording.

## 12. GitHub repository checklist

Keep these in the repository:
- `rtl/` — seven RTL modules.
- `tb/` — directed testbenches and randomized stress testbench.
- `sim/` — simulation outputs/waveforms as appropriate.
- `synth/` — synthesis scripts, logs and netlist.
- `docs/ARCHITECTURE.md`
- `RTL_QUALITY_AUDIT.md`
- `SYNTHESIS_STATISTICS.md`
- `TIMING_READINESS.md`
- `FPGA_PORTABILITY.md`
- `OPTIMIZATION_ROADMAP.md`
- `regression_report.md`
- `scripts/run_regression.ps1`
- `README.md`
- `PROJECT_PROGRESS.md`

---

**Next session starting point:** Continue at Practice 9, then begin a source-level walkthrough of `axi4_lite_slave_if.v`. The goal is to understand and defend the architecture, RTL, verification strategy and synthesis results—not merely to have a passing project.
