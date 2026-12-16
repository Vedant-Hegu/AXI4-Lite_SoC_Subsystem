# RTL Quality Audit Report

**Scope**: Static inspection and Yosys `0.66` / Icarus Verilog `13.0` (`-g2005 -Wall`) audit across all seven RTL modules in `rtl/`, with **zero functional RTL modifications**.

---

## 1. Module-by-Module Review

| Module | Lines | Style / Structure | Latches / Warnings | Audit Verdict |
| :--- | :---: | :--- | :---: | :--- |
| `axi4_lite_slave_if` | 222 | Two independent `always @(posedge aclk or negedge aresetn)` blocks (Write & Read) | 0 / 0 | Clean; registered outputs on all AXI channels. |
| `reg_bank` | 112 | `generate` per-byte `$adffe` FFs + combinational read mux | 0 / 0 | Clean; zero unpacked-array sensitivity or latch issues. |
| `ctrl_status_regs` | 228 | Single sequential CSR/counter block + combinational read/write decode | 0 / 0 | Clean; explicit priority (`soft_rst` > `match` > `w1c`). |
| `addr_decoder` | 80 | Pure continuous `assign` combinational decode | 0 / 0 | Clean; write/read channels decoupled and gated by `en`. |
| `gpio_periph` | 156 | `generate` byte-enable RW regs + 1-cycle `gpio_in_q` + combinational read mux | 0 / 0 | Clean; safe reset (`gpio_oe = 0`). |
| `resp_router` | 88 | `generate` masked OR-reduction chains | 0 / 0 | Clean for 3 slots; linear chain is noted for scaling. |
| `axi4_lite_soc_top` | 263 | Structural top-level interconnect | 0 / 0 | Clean; `reg_wr_prot` / `reg_rd_prot` currently unused sinks. |

---

## 2. Specific Technical Findings

### A. Unnecessary Logic & Unused Registers
1. **Unused protection registers (`reg_wr_prot[2:0]`, `reg_rd_prot[2:0]`)**:
   - In `rtl/axi4_lite_slave_if.v` (lines 78, 89, 154, 190), `s_axi_awprot` and `s_axi_arprot` are registered into `reg_wr_prot` and `reg_rd_prot` (`6` flip-flops total).
   - In `rtl/axi4_lite_soc_top.v` (lines 75, 81, 135, 140), those wires are declared and connected to `u_axi_slave_if` with no downstream consumer.
   - Confirmed by Yosys `synth -flatten`: flattening eliminates exactly `6` flip-flops (`612` hierarchical FFs -> `606` flattened FFs). No RTL defect—retained intentionally for future privilege/security filtering.
2. **Constant `wr_ready = 1'b1` / `rd_ready = 1'b1` checks in peripherals**:
   - `reg_bank.v` (lines 69–70, 84), `ctrl_status_regs.v` (lines 88–89, 93), and `gpio_periph.v` (lines 77–78, 81) gate writes with `wr_en && wr_ready` where `wr_ready` is tied `1'b1`. Yosys `OPT_EXPR` folds away the redundant `&& 1'b1` terms with zero hardware cost while preserving uniform peripheral bus signatures.
3. **Always-active combinational decode on peripheral `wr_resp`/`rd_resp`**:
   - Peripheral response signals decode `wr_addr`/`rd_addr` continuously regardless of `wr_en`/`rd_en`. This is functionally safe because `addr_decoder` gates `periph_wr_en`/`periph_rd_en` and `resp_router` masks unselected slots, though combinational toggling occurs when addresses change idle.

### B. Reset Implementation & Sequential Coding Practices
- **Consistent reset polarity and style**: All sequential modules (`axi4_lite_slave_if`, `reg_bank`, `ctrl_status_regs`, `gpio_periph`) use asynchronous active-low reset (`always @(posedge aclk or negedge aresetn)`).
- **Complete reset coverage**: Every flip-flop in the design has an explicit reset value (`THRESHOLD_RST = 32'h0000_000F` creates `4 $_DFFE_PN1P_` preset bits; all remaining `608` FFs reset to `0`).
- **Non-blocking assignments**: All sequential blocks strictly use `<=`; all combinational blocks strictly use `=`.
- **Single-clock domain**: Entire SoC operates synchronously on `aclk`, except external `gpio_in` pins which are sampled by 1 FF (`gpio_in_q`) without a multi-stage metastability synchronizer (see [FPGA_PORTABILITY.md](FPGA_PORTABILITY.md)).

### C. Incomplete Assignments & Latch Risks
- Verified via source inspection and Yosys `PROC_DLATCH`:
  - `ctrl_status_regs.v:194` and `gpio_periph.v:126` initialize `rd_data = 0; rd_resp = RESP_SLVERR;` at the top of `always @(*)` and cover all `case` branches with `default:`.
  - `reg_bank.v:104` uses a balanced `if/else`.
  - `ctrl_status_regs.v:99` and `gpio_periph.v:87` use complete `if/else` blocks.
  - **Result**: `0` inferred latches across all 7 modules in both standalone and hierarchical Yosys runs.

### D. Parameterization & Portability Review
1. **Structural limit on `NUM_SLOTS` in `addr_decoder.v` (`NUM_SLOTS = 3`)**: Although `NUM_SLOTS` is declared as a parameter (line 25), lines 48–64 and 69–77 hardcode three explicit comparators (`TAG_SLOT0..2`) and `periph_*_en[0..2]`. Increasing `NUM_SLOTS` requires expanding the decoder logic.
2. **32-bit assumption in `ctrl_status_regs.v` read packing**: Lines 177–192 (`{28'd0, ...}` and `{16'd0, ...}`) assume `DATA_WIDTH = 32`; changing `DATA_WIDTH` to `64` would truncate upper bits unless padded parameterically (`DATA_WIDTH - ...`).
3. **`reg_bank.v` width padding (`{{(32-(ADDR_WIDTH-2)){1'b0}}, wr_word_idx}`)**: Assumes `ADDR_WIDTH <= 34` and `NUM_REGS <= 2^(ADDR_WIDTH-2)` (holds cleanly for `ADDR_WIDTH=8`, `NUM_REGS=8`).
4. **Verilog-2001 compliance**: All RTL files compile cleanly under `iverilog -g2005 -Wall` and Yosys `read_verilog` with `0` warnings and zero vendor primitives.

### E. Architectural / Throughput Trade-Offs (Not Bugs)
- `axi4_lite_slave_if` enforces 1 outstanding write and 1 outstanding read (`3` clock cycles minimum per transaction) and uses registered internal-bus boundaries (`reg_wr_en` asserts one cycle after both `AW` and `W` arrive).
- `resp_router` uses a linear `NUM_SLOTS`-stage OR chain (`k = 0..2`), optimal for 3 slots but $O(N)$ depth if scaled to many peripherals.
