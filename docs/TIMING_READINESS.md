# Timing-Readiness Report

This report analyzes structural combinational paths from the RTL and explains what is required before static timing closure can be claimed. **No clock frequencies, nanosecond path delays, or timing slack numbers are fabricated**, because generic Yosys synthesis does not model target silicon delays.

---

## 1. Boundary Isolation (Positive Timing Property)

Because `axi4_lite_slave_if` registers all incoming AXI requests (`reg_wr_addr`, `reg_wr_data`, `reg_wr_strb`, `reg_rd_addr`) and registers all outgoing AXI responses and ready flags (`s_axi_awready`, `s_axi_wready`, `s_axi_bvalid`, `s_axi_bresp`, `s_axi_arready`, `s_axi_rvalid`, `s_axi_rdata`, `s_axi_rresp`), there are **zero combinational feedthrough paths from AXI input ports to AXI output ports**. Internal decode, peripheral read muxing, and response routing sit strictly between flip-flops.

---

## 2. Likely Timing-Critical Combinational Paths

### Path 1: Internal Read Decode -> Peripheral Mux -> Response Router -> `RDATA` / `RRESP` / `RVALID`
- **Launch FF**: `u_axi_slave_if.reg_rd_addr[31:0]` and `reg_rd_en` (plus peripheral register FFs such as `u_reg_bank/gen_reg[*].reg_q` or `u_ctrl_status_regs/count_q`).
- **Combinational Chain**:
  1. `u_addr_decoder`: 24-bit tag equality comparisons (`rd_tag == TAG_SLOT0..2`), `rd_any_hit`, `periph_rd_en[2:0]`, `rd_decerr`.
  2. **Selected Peripheral Read Logic**:
     - `u_reg_bank`: word alignment + bounds check + 8:1 × 32-bit read mux (`224 $_MUX_` cells) + `rd_en` gating.
     - `u_ctrl_status_regs`: offset `case` decode + `STATUS` assembly (`irq_pending`, `counter_active`).
     - `u_gpio_periph`: offset `case` decode + 4:1 × 32-bit mux.
  3. `u_resp_router`: per-slot `rd_sel` masking + 3-slot OR reduction chain (`rd_data_chain`, `rd_resp_chain`, `rd_ready_chain`) + `rd_decerr` mux (`FAULT_DATA` / `DECERR`).
  4. `u_axi_slave_if`: `reg_rd_ready` enable gating and `EXOKAY` check into `s_axi_rdata`, `s_axi_rresp`, `s_axi_rvalid`.
- **Why it matters**: This is the widest multi-module fan-in/fan-out path in the subsystem and is the primary candidate to limit maximum clock frequency (`Fmax`) once mapped to FPGA LUTs and routing.

### Path 2: CSR 32-Bit Counter Compare & Next-State Path (`ctrl_status_regs`)
- **Launch FFs**: `count_q[31:0]`, `threshold_q[31:0]`, `ctrl_enable_q`, `one_shot_done_q`, and `u_axi_slave_if.reg_wr_*` (`soft_rst_pulse`).
- **Combinational Chain**:
  1. 32-bit magnitude comparator (`count_q >= threshold_q`, carry chain in FPGA fabric) ANDed with `counter_active && !soft_rst_pulse` to form `match_event`.
  2. `match_event` feeds the 32-bit `count_q + 1` adder mux, `ovf_sticky_q` priority mux, `match_count_q` 8-bit saturating incrementer, and `one_shot_done_q` control logic.
- **Why it matters**: A 32-bit `>=` comparator followed by control fan-out to a 32-bit counter mux sits in series with carry-chain propagation and depends on `reg_wr_en`/`reg_wr_addr` decode for `soft_rst_pulse`.

### Path 3: Internal Write Decode -> Peripheral Write Enable / Response Path
- **Launch FFs**: `u_axi_slave_if.reg_wr_addr[31:0]`, `reg_wr_en`, `reg_wr_strb[3:0]`, `reg_wr_data[31:0]`.
- **Combinational Chain**:
  - `u_addr_decoder` (24-bit tag compare) -> `periph_wr_en[2:0]` -> peripheral alignment/bounds decode (`reg_bank`, `ctrl_status_regs`, `gpio_periph`) -> `u_resp_router` (`wr_ready`, `wr_resp`) -> `u_axi_slave_if.s_axi_bresp` / `s_axi_bvalid` AND peripheral register clock-enables.

### Path 4: External Input Capture Path (`gpio_in -> gpio_in_q`)
- Unregistered external pad signal `gpio_in[31:0]` feeds `gpio_in_q` directly; external board timing (`set_input_delay`) directly constrains this path.

---

## 3. Why Generic Yosys Statistics Do Not Establish Timing Closure

1. **No physical library or device delay model**: `synth -top axi4_lite_soc_top` maps to abstract Yosys gates (`$_AND_`, `$_NAND_`, `$_MUX_`, `$_DFFE_PN0P_`) rather than vendor LUTs (e.g., 4-input or 6-input LUTs), carry chains (`CARRY4`/`CARRY8`), or ASIC standard cells.
2. **No interconnect / routing delay**: On modern FPGAs, routing delay often dominates logic delay; unplaced generic netlists contain zero wire-load or place-and-route delay estimates.
3. **No clock network / skew / reset recovery modeling**: Clock tree insertion delay, jitter, uncertainty, and async reset (`aresetn`) recovery/removal checks are absent.

---

## 4. Required Tools & Constraints for Static Timing Analysis (STA)

Before claiming timing closure on a target device, run vendor place-and-route and STA (e.g., **Xilinx Vivado**, **Intel Quartus Prime**, or **Yosys + `nextpnr`** with device timing models) with:
1. **Clock constraint** (`create_clock` defining `aclk` period, duty cycle, and clock uncertainty/jitter).
2. **I/O delay constraints** (`set_input_delay` / `set_output_delay` on `s_axi_*`, `gpio_in`, `gpio_out`, `gpio_oe`, `irq_out`, or false-path/async-group exceptions where appropriate for asynchronous `gpio_in` / `aresetn` after proper synchronization).
3. **Timing exception review**: Verify false-path or multi-cycle status of asynchronous `aresetn` (post-synchronizer) and external GPIO pins, then inspect worst negative slack (WNS), total negative slack (TNS), and hold slack across PVT corners.
