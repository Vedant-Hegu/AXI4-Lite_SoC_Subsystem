# Independent Technical Audit — AXI4-Lite SoC Subsystem

**Audit Date:** 2026-12-15  
**Target Workspace:** `e:\visual main\AXI4_Lite_Project`  
**Scope:** Independent source-code inspection of all seven Verilog RTL modules (`rtl/*.v`) and audit of Yosys synthesis outputs (`synth/synth.ys`, `synth/synth.log`, `synth/module_stats.log`, and a read-only flattened synthesis check).  
**Integrity Note:** Zero RTL, testbench, or pre-existing documentation files were modified. All findings below are derived directly from observed source code and tool outputs. Generic Yosys cell counts are explicitly distinguished from physical FPGA LUT usage, routing delay, and static timing closure ($F_{\max}$).

---

## 1. Executive Summary

Across all seven RTL modules:
- **Latches and Synthesis Checks:** `0` inferred latches and `0` problems reported by Yosys `check` across both standalone module synthesis (`synth/module_stats.log`) and full hierarchical SoC synthesis (`synth/synth.log`).
- **Coding Discipline:** All clocked `always @(posedge aclk or negedge aresetn)` blocks consistently use nonblocking assignments (`<=`); combinational `always @(*)` blocks use blocking assignments (`=`) with complete default assignments prior to conditional branches.
- **Concrete RTL & Architectural Weaknesses Identified:**
  1. **Dead Sequential Logic (`6` unused flip-flops):** `axi4_lite_slave_if` captures `reg_wr_prot[2:0]` (`rtl/axi4_lite_slave_if.v:154`) and `reg_rd_prot[2:0]` (`rtl/axi4_lite_slave_if.v:190`), and `axi4_lite_soc_top` declares and connects them (`rtl/axi4_lite_soc_top.v:75, 81, 135, 140`) with no downstream consumer. Hierarchical synthesis (`synth/synth.log:3075`) preserves them; flattened synthesis prunes them (`612` -> `606` flip-flops).
  2. **Broken/Incomplete Parameterization:** `addr_decoder` declares `parameter NUM_SLOTS = 3` (`rtl/addr_decoder.v:25`) while hardcoding `TAG_SLOT0..2` and `periph_wr_en[0..2]`/`periph_rd_en[0..2]` (`lines 48-50, 62-64`). `reg_bank` uses `32-(ADDR_WIDTH-2)` bit-slice padding (`rtl/reg_bank.v:59-60`), which fails elaboration if `ADDR_WIDTH > 34`. `ctrl_status_regs` hardcodes 32-bit concatenations `{28'd0, ...}` and `{16'd0, ...}` (`rtl/ctrl_status_regs.v:177-192`) despite parameterizing `DATA_WIDTH = 32`.
  3. **Non-Pipelined 1-Outstanding-Transaction Throughput:** `axi4_lite_slave_if` holds `s_axi_awready`, `s_axi_wready`, and `s_axi_arready` LOW until the cycle *after* `b_hs`/`r_hs` (`rtl/axi4_lite_slave_if.v:136-148, 197-207`), enforcing at least 3 cycles per zero-wait transaction (4-cycle minimum turnaround to the next `B` handshake) and zero transaction pipelining.
  4. **No Peripheral Handshake Timeout Guard:** If any attached or future peripheral fails to assert `reg_wr_ready` or `reg_rd_ready`, `axi4_lite_slave_if` remains permanently stalled (`reg_wr_en=1` or `reg_rd_en=1`), hanging the AXI write or read channel with no hardware recovery short of `aresetn`.
  5. **Single-Flop External GPIO Input Sampling & Unsynchronized Async Reset:** `gpio_periph` feeds `gpio_in` straight into a single register stage `gpio_in_q` (`rtl/gpio_periph.v:115-121`) with no 2-FF metastability synchronizer for asynchronous external pins, and all modules use raw asynchronous active-low reset (`negedge aresetn`) with no reset-release synchronizer.
  6. **Linear `O(NUM_SLOTS)` Response Muxing & Unregistered Decode-to-Readback Path:** `resp_router` uses a sequential `generate` OR chain (`rtl/resp_router.v:65-79`) rather than a balanced tree, sitting in series with `addr_decoder` and peripheral read muxes (`reg_bank` uses 224 `$_MUX_` cells for its 8:1 read mux) before data is latched in `axi4_lite_slave_if`.

---

## 2. Phase 1 — Module-by-Module RTL Source Inspection

### 2.1 `rtl/axi4_lite_slave_if.v` (222 lines)

- **Role & Architecture:** Converts 5-channel AXI4-Lite slave signals (`AW`, `W`, `B`, `AR`, `R`) into an internal valid/ready peripheral bus (`reg_wr_*`, `reg_rd_*`). Parameterized with `ADDR_WIDTH = 32`, `DATA_WIDTH = 32`, `STRB_WIDTH = 4` (`lines 19-21`).
- **FSM & Handshake Correctness:**
  - Write and read paths reside in two independent clocked blocks (`lines 117-177` and `182-220`) on `posedge aclk or negedge aresetn`.
  - Write address (`AW`) and write data (`W`) acceptance use independent capture flags `aw_captured` and `w_captured` (`lines 91-92, 151-174`). Simultaneous arrival (`aw_hs && w_hs`), AW-first (`aw_hs` before `w_hs`), and W-first (`w_hs` before `aw_hs`) all assert `reg_wr_en <= 1'b1` cleanly on the following clock edge without race conditions, while dropping `s_axi_awready` / `s_axi_wready` immediately upon channel handshake so extra beats cannot overwrite buffered payload.
  - Read path accepts `AR` when `ar_hs` (`s_axi_arvalid && s_axi_arready`) occurs (`lines 187-191`), lowers `s_axi_arready`, and raises `reg_rd_en`.
  - Once `reg_wr_en && reg_wr_ready` (or `reg_rd_en && reg_rd_ready`), response payload (`s_axi_bresp`, `s_axi_rdata`, `s_axi_rresp`) is latched into output registers and `s_axi_bvalid` / `s_axi_rvalid` is held until `b_hs` / `r_hs` (`lines 131-149, 192-208`).
- **Error Handling & Reset Behavior:**
  - `sanitize_resp` (`lines 97-105`) maps `RESP_EXOKAY` (`2'b01`) to `RESP_SLVERR` (`2'b10`), preventing illegal AXI4-Lite `EXOKAY` responses from exiting the slave.
  - Asynchronous active-low reset clears all valid flags (`reg_wr_en`, `reg_rd_en`, `s_axi_bvalid`, `s_axi_rvalid`), clears `aw_captured`/`w_captured`, and drives `s_axi_awready = 1`, `s_axi_wready = 1`, `s_axi_arready = 1` (`lines 119-130, 183-186`). (See `AXI_PROTOCOL_AUDIT.md` regarding `READY` state during reset.)
- **Weaknesses Found:**
  1. **Dead protection registers:** `reg_wr_prot` (`line 154`) and `reg_rd_prot` (`line 190`) are registered and held across wait states, costing 6 flip-flops, yet have zero consumers in the SoC.
  2. **De-pipelined turnaround:** Because `s_axi_awready`, `s_axi_wready`, and `s_axi_arready` are only re-enabled inside the `else if (s_axi_bvalid) if (b_hs)` / `else if (s_axi_rvalid) if (r_hs)` branches (`lines 142-148, 200-206`), new address/data beats cannot be queued while `BVALID` or `RVALID` is pending, forcing an idle cycle between response acceptance and the next request capture.
  3. **No bus timeout/error fallback:** No mechanism bounds how long `reg_wr_en` or `reg_rd_en` can wait on `reg_*_ready`.

### 2.2 `rtl/reg_bank.v` (112 lines)

- **Role & Architecture:** Eight-register (`NUM_REGS = 8`, `ADDR_WIDTH = 8`, `DATA_WIDTH = 32`, `RESET_VAL = 32'd0`) general-purpose memory-mapped slave with byte-lane write enables (`wr_strb`).
- **Functional & Structural Review:**
  - Address decoding extracts word index `wr_addr[ADDR_WIDTH-1:2]` and checks alignment (`[1:0] == 2'b00`) plus range (`wr_word_idx < NUM_REGS`, `lines 55-64`). Because `wr_valid_addr` is qualified inside the clocked loop (`lines 82-84`) and `rd_data`/`rd_resp` are purely combinational (`lines 95-110`), out-of-range or unaligned writes never corrupt register contents and immediately yield `RESP_SLVERR` (`2'b10`).
  - Uses per-byte `generate` blocks (`gen_reg[0..NUM_REGS-1].gen_byte[0..3]`, `lines 72-90`) so Yosys maps directly to 256 `$_DFFE_PN0P_` flip-flops (`32 * 8`).
  - Zero-wait-state design: `wr_ready = 1'b1`, `rd_ready = 1'b1` (`lines 49-50`). Note that `wr_strb = 4'b0000` to a valid aligned address returns `OKAY` cleanly as a no-op write.
- **Weaknesses Found:**
  1. **Fragile width arithmetic (`lines 59-60`):** `{{(32-(ADDR_WIDTH-2)){1'b0}}, wr_word_idx} < NUM_REGS` fails to compile with negative replication width if `ADDR_WIDTH > 34`.
  2. **Hardcoded byte width assumptions:** `wr_strb` is fixed `[3:0]` (`line 30`) and byte loop `b < 4` (`line 74`) is hardcoded instead of `DATA_WIDTH / 8`.
  3. **Readback Mux Area:** Flattened bit-slice indexing `regs_flat[rd_word_idx*DATA_WIDTH +: DATA_WIDTH]` (`line 106`) synthesizes to `224 $_MUX_` cells (`synth/synth.log:3113`), which lies on the combinational read path through `resp_router` into `axi4_lite_slave_if`.

### 2.3 `rtl/ctrl_status_regs.v` (228 lines)

- **Role & Architecture:** Control/status and programmable 32-bit timer/counter peripheral at offsets `0x00` (`CTRL`), `0x04` (`STATUS`), `0x08` (`THRESHOLD`), `0x0C` (`COUNT`), `0x10` (`PERIPH_ID`).
- **Functional & Structural Review:**
  - `CTRL` (`0x00`, RW): `ctrl_enable_q` (`[0]`), `ctrl_auto_reload_q` (`[1]`), `ctrl_irq_en_q` (`[2]`); bit `[3]` (`SOFT_RST`) is self-clearing (`wire soft_rst_pulse = ctrl_wr_hit && wr_strb[0] && wr_data[3]`, `line 104`). Reserved bits `[31:4]` are ignored on write and read back as `0`.
  - `STATUS` (`0x04`, RO + W1C): `ovf_sticky_q` (`[1]`) is W1C (`w1c_ovf_clear = wr_valid && (wr_addr == ADDR_STATUS) && wr_strb[0] && wr_data[1]`, `line 107`). Priority order (`lines 150-156`) is unambiguous: `match_event` sets `ovf_sticky_q <= 1'b1`, dominating simultaneous `w1c_ovf_clear`, preventing silent loss of a concurrent overflow event.
  - Counter logic (`lines 109-170`): `match_event = counter_active && !soft_rst_pulse && (count_q >= threshold_q)`. Using `>=` rather than `==` protects against missed matches if software lowers `THRESHOLD` below `count_q` while running (or writes partial bytes via `WSTRB` to `THRESHOLD`). On `match_event`, `match_count_q` increments with `8'hFF` saturation (`lines 158-162`); in one-shot mode (`!ctrl_auto_reload_q`), `ctrl_enable_q` clears automatically (`line 125`); in auto-reload mode, `count_q` resets to `0` (`line 168`).
  - `COUNT` (`0x0C`) and `PERIPH_ID` (`0x10`) are strictly RO: writes return `SLVERR` without altering state (`lines 82-89, 200-202`).
  - `irq_out = ovf_sticky_q & ctrl_irq_en_q` (`line 226`).
- **Weaknesses Found:**
  1. **Combinational path on counter + comparator (`>=`):** The 32-bit magnitude comparator `(count_q >= threshold_q)` feeds `match_event`, which drives clock enables/muxes for `count_q` (32 FFs), `ovf_sticky_q`, `match_count_q` (8 FFs), and `ctrl_enable_q`, creating a potentially critical synchronous path at higher frequencies.
  2. **Hardcoded 32-bit read formatting & no counter width parameter:** `ctrl_rd_val = {28'd0, ...}` and `status_rd_val = {16'd0, ...}` (`lines 177-192`) hardcode 32-bit widths despite `parameter DATA_WIDTH = 32`.
  3. **Partial `WSTRB` write hazard on `THRESHOLD` (`lines 134-139`):** Because `THRESHOLD` supports byte writes while `count_q` runs continuously, updating a multi-byte `THRESHOLD` across multiple byte-strobe transactions while `ENABLE=1` exposes intermediate threshold values to `match_event` (benign if software disables timer before reconfiguration, but undocumented in RTL comments).
  4. **Unused read-only parameter check:** `THRESHOLD` resets to `THRESHOLD_RST = 32'h0000_000F`, producing the only `4 $_DFFE_PN1P_` preset flip-flops in the entire SoC (`synth/synth.log:3132`).

### 2.4 `rtl/addr_decoder.v` (80 lines)

- **Role & Architecture:** Purely combinational dual-channel decoder mapping 32-bit AXI addresses into `NUM_SLOTS = 3` (`0x0000_00xx` -> Slot 0 `reg_bank`, `0x0000_01xx` -> Slot 1 `ctrl_status_regs`, `0x0000_02xx` -> Slot 2 `gpio_periph`), splitting off `OFFSET_WIDTH = 8` local byte offsets (`lines 41-42`) and raising `wr_decerr`/`rd_decerr` on unmapped pages (`lines 66, 78`).
- **Functional & Structural Review:**
  - Read and write channels decode completely independently (`wr_hit*` vs `rd_hit*`).
  - `periph_wr_en[i]` and `periph_rd_en[i]` are one-hot at most (mutually exclusive 24-bit tag comparisons `TAG_SLOT0..2`), and gated by `wr_en`/`rd_en` (`lines 62-64, 74-76`), preventing spurious peripheral enables or writes to unmapped space (`wr_decerr = wr_en && !wr_any_hit`).
- **Weaknesses Found:**
  1. **Broken `NUM_SLOTS` parameterization:** `parameter NUM_SLOTS = 3` (`line 25`) sizes output ports `[NUM_SLOTS-1:0]`, yet the body hardcodes `TAG_SLOT0`, `TAG_SLOT1`, `TAG_SLOT2` and indices `[0]`, `[1]`, `[2]` (`lines 48-78`). Changing `NUM_SLOTS` to `4` will leave slot 3 unmapped/undriven; changing it to `2` breaks bit indices `[2]`.
  2. **Sparse/fixed 256B page stride:** Every peripheral receives an identical 256-byte slot (`[31:8]` tag), leaving large unused upper address ranges (`0x0000_0300–0xFFFF_FFFF`) decoded with two separate 24-bit equality comparators per slot (`wr` and `rd`, 48 comparator bits per slot in total -> `64` cells after optimization).

### 2.5 `rtl/gpio_periph.v` (156 lines)

- **Role & Architecture:** 32-bit memory-mapped GPIO peripheral with `GPIO_OUT` (`0x00`, RW), `GPIO_OE` (`0x04`, RW), `GPIO_IN` (`0x08`, RO), and `SCRATCH` (`0x0C`, RW).
- **Functional & Structural Review:**
  - Outputs reset safely to `gpio_out = 32'h0` and `gpio_oe = 32'h0` (high-Z input mode) under `negedge aresetn` (`lines 103-112`).
  - `GPIO_OUT`, `GPIO_OE`, and `SCRATCH` implement full per-byte `wr_strb[3:0]` writes (`lines 114-127`).
  - Writes to `GPIO_IN` (`0x08`) or invalid/unaligned offsets produce `wr_resp = RESP_SLVERR` with zero state update (`lines 75-78, 134-141`); reads to invalid/unaligned offsets return `RESP_SLVERR` and `0x0000_0000` (`lines 145-153`).
- **Weaknesses Found:**
  1. **Single-stage external input capture (`line 119`):** `gpio_in_q <= gpio_in` samples potentially asynchronous off-chip inputs with only 1 flip-flop stage. On real hardware, asynchronous transitions on `gpio_in` violate setup/hold timing on `gpio_in_q` and can propagate metastability directly onto the synchronous `rd_data` bus.
  2. **Fixed port width `32` (`lines 39-41`):** `gpio_in`, `gpio_out`, `gpio_oe` are fixed 32-bit vectors regardless of `DATA_WIDTH`.
  3. **No atomic bit set/clear (`SET`/`CLR` or masked-write) registers:** Software must execute read-modify-write sequences (or byte-level `WSTRB` writes) to toggle individual pins safely.

### 2.6 `rtl/resp_router.v` (88 lines)

- **Role & Architecture:** Combinational response multiplexer aggregating `periph_wr_ready`, `periph_wr_resp`, `periph_rd_ready`, `periph_rd_resp`, and `periph_rd_data` from `NUM_SLOTS = 3` peripherals, overriding with `ready = 1'b1`, `RESP_DECERR` (`2'b11`), and `FAULT_DATA = 32'hDEAD_BEEF` when `wr_decerr`/`rd_decerr` is asserted (`lines 81-86`).
- **Functional & Structural Review:**
  - Uses `periph_wr_sel` / `periph_rd_sel` to mask each slot's signals before combining via linear `generate` OR chains (`lines 65-79`). Because `addr_decoder` guarantees one-hot selection (or all-zero on decode error), masked AND-OR routing avoids multi-driver contention cleanly and guarantees deterministic outputs.
  - Because `periph_*_sel` equals `periph_*_en` (`axi4_lite_soc_top.v:217, 224`), valid responses pass straight through with zero extra latency.
- **Weaknesses Found:**
  1. **Linear `O(NUM_SLOTS)` OR-chain depth (`lines 65-79`):** For `NUM_SLOTS = 3`, chain depth is short, but scaling to e.g. 16 or 32 slots turns `wr_ready_chain` / `rd_data_chain` into an unbalanced `N`-deep serial OR chain.
  2. **Reliance on external one-hot invariant:** `resp_router` performs masked OR without asserting or prioritizing if more than one `sel` bit is ever high simultaneously (safe with `addr_decoder`, fragile if reused elsewhere).
  3. **No read-protection for `FAULT_DATA` during valid `OKAY` vs `SLVERR`:** `resp_router` passes peripheral `SLVERR` read data as-is (`0x0000_0000` in all three current peripherals) and only injects `FAULT_DATA = 32'hDEAD_BEEF` on `DECERR`.

### 2.7 `rtl/axi4_lite_soc_top.v` (263 lines)

- **Role & Architecture:** Structural top-level integrating `axi4_lite_slave_if`, `addr_decoder`, `reg_bank`, `ctrl_status_regs`, `gpio_periph`, and `resp_router`.
- **Functional & Structural Review:**
  - Cleanly exposes AXI4-Lite slave ports plus `gpio_in[31:0]`, `gpio_out[31:0]`, `gpio_oe[31:0]`, and `irq_out`.
  - Correctly slices `periph_wr_en[0..2]` and `periph_rd_en[0..2]` to the three slots and packs packed flat vectors (`slot_wr_ready`, `slot_wr_resp`, `slot_rd_ready`, `slot_rd_resp`, `slot_rd_data`, `lines 203-239`) into `resp_router`.
  - Read and write address/data paths operate strictly independently end-to-end.
- **Weaknesses Found:**
  1. **Unconnected protection signals (`lines 75, 81, 135, 140`):** `reg_wr_prot` and `reg_rd_prot` leave `u_axi_slave_if` and terminate unused at the top level (`AWPROT`/`ARPROT` have no effect on access permissions; privileged/secure checks are not enforced).
  2. **Hardcoded slot packing:** `slot_*` packing vectors (`lines 203-239`) manually concatenate indices `2, 1, 0`, coupling top-level wiring tightly to `NUM_SLOTS = 3`.
  3. **Combinational loop assumption:** Correctly assumes peripherals never make `reg_wr_ready`/`reg_rd_ready` combinationally dependent on `periph_*_en` in a way that violates AXI (and current peripherals tie `ready = 1'b1`), though `axi4_lite_slave_if` registers `reg_wr_en`/`reg_rd_en` anyway, breaking any potential combinational loop back from `AWVALID`/`WVALID`/`ARVALID`.

---

## 3. Phase 4 — Synthesis and Timing Audit

### 3.1 Observed Yosys Synthesis Statistics (`synth/synth.ys`, `synth/synth.log`, `synth/module_stats.log`)

Synthesis was executed with Yosys `0.66` targeting generic standard gates (`synth -top axi4_lite_soc_top` in `synth/synth.ys:1-20` and standalone per module in `synth/module_stats.log`), plus a read-only flattened verification run (`synth -flatten -top axi4_lite_soc_top`). **Important:** These numbers represent *generic ABC gate primitives* (`$_AND_`, `$_NAND_`, `$_DFFE_PN0P_`, etc.), **not** FPGA LUTs, ALM/SLICE counts, routing utilization, or physical silicon area.

| Module | Pre-Synth Cells (`proc; opt`) | Post-Synth Cells (`synth`) | Flip-Flops (Type Breakdown) | Major Cell Contributors |
| --- | :---: | :---: | :---: | :--- |
| `axi4_lite_slave_if` | `73` | `187` | `151` (`146 $_DFFE_PN0P_`, `5 $_DFF_PN0_`) | Write/read payload capture (`awaddr`, `wdata`, `wstrb`, `araddr`, `rdata`, `prot` = 6 dead FFs) |
| `reg_bank` | `92` | `573` *(572 standalone)* | `256` (`256 $_DFFE_PN0P_`) | `8 x 32` byte-enabled FFs + `224 $_MUX_` (`8:1 x 32b` read mux) + `78 $_AND_` |
| `ctrl_status_regs` | `77` | `562` *(566 standalone)* | `77` (`73 $_DFFE_PN0P_`, `4 $_DFFE_PN1P_`) | `count_q` (32), `threshold_q` (32, `4` reset to 1), `match_count_q` (8), `ctrl/ovf` (4); 32-bit `>=` and `+1` carry chains (`39 $_XOR_/$_XNOR_` + AND/NAND tree) |
| `addr_decoder` | `20` | `64` | `0` | Two 24-bit equality comparators across 3 slots (write + read) |
| `gpio_periph` | `53` | `425` | `128` (`96 $_DFFE_PN0P_`, `32 $_DFF_PN0_`) | `GPIO_OUT` (32), `GPIO_OE` (32), `SCRATCH` (32), `GPIO_IN` (32 `$_DFF_PN0_`) + read mux logic |
| `resp_router` | `30` | `228` | `0` | Dual-channel slot mask + `DECERR`/`FAULT_DATA` muxing (`114 $_NAND_`, `76 $_AND_`, `38 $_NOR_`) |
| **Hierarchical Total (`axi4_lite_soc_top`, `synth/synth.log:3178-3217`)** | **345** | **2039** | **612** (`571 $_DFFE_PN0P_`, `4 $_DFFE_PN1P_`, `37 $_DFF_PN0_`) | Register storage (`612` FFs) + combinational read/decode/ALU gates |
| **Flattened SoC (read-only `synth -flatten`)** | — | **2212** *(incl. 6 `$scopeinfo`)* | **606** (`563 $_DFFE_PN0P_`, `4 $_DFFE_PN1P_`, `39 $_DFF_PN0_`) | `opt_clean` removes `119` unused cells/wires (`-6` net FFs from dead `reg_wr_prot`/`reg_rd_prot`, plus cross-boundary gate reshuffling) |

### 3.2 Critical Architectural Observations on Logic & Area

1. **Sequential vs. Combinational Split:** In hierarchical SoC synthesis (`2039` cells), `612` cells (`30.0%`) are flip-flops (`$_DFFE_PN0P_`, `$_DFFE_PN1P_`, `$_DFF_PN0_`) and `1427` cells (`70.0%`) are combinational gates (`505 $_AND_`, `446 $_NAND_`, `224 $_MUX_`, `88 $_NOR_`, `55 $_ORNOT_`, `46 $_ANDNOT_`, `31 $_XOR_`, `20 $_OR_`, `8 $_XNOR_`, `4 $_NOT_`).
2. **Dead FFs Visible via Boundary Comparison:** Hierarchical synthesis locks `axi4_lite_slave_if`'s ports (`612` FFs total). Flattened synthesis cuts the FF count from `612` to `606` (`-6` FFs) directly matching the 6 unused bits `reg_wr_prot[2:0]` + `reg_rd_prot[2:0]`. (An explicit `opt_clean` pass during hierarchical synthesis cannot cross module boundaries when output ports exist on `axi4_lite_slave_if`.)
3. **Why `reg_bank` Has `224 $_MUX_` Gates:** Each of the 32 read-data bits requires an 8-to-1 mux (`7` 2-to-1 muxes per bit x `32` bits = `224 $_MUX_` cells, `synth/synth.log:3113`). On Xilinx/Intel FPGAs, an 8:1 mux per bit maps efficiently to ~2–3 LUT6/MUXF7 primitives per bit, whereas ABC leaves them as explicit `$_MUX_` cells when unmapped.

### 3.3 Likely Critical Timing Paths (Structural Analysis Only — No $F_{\max}$ / Delay Claimed)

1. **Path A — Registered Read Address to AXI Read Data Latch (`axi4_lite_slave_if` -> `addr_decoder` -> `reg_bank`/`ctrl_status_regs`/`gpio_periph` -> `resp_router` -> `axi4_lite_slave_if`):**
   - Starts at `u_axi_slave_if.reg_rd_addr_q[31:0]` (`posedge aclk`).
   - Traverses 24-bit tag comparators in `addr_decoder` -> `periph_rd_en[0..2]` -> 8-bit offset decode + 8:1 32-bit mux (`reg_bank`, 3 mux levels) or 5-way mux (`ctrl_status_regs`) -> slot AND-OR chain (`resp_router`) -> `sanitize_resp` -> setup of `s_axi_rdata` / `s_axi_rresp` FFs in `u_axi_slave_if`.
   - Note: `axi4_lite_slave_if` registers `reg_rd_addr` *before* `addr_decoder` and registers `s_axi_rdata`/`s_axi_rresp` *after* `resp_router`, so external AXI `ARADDR`/`RDATA` master logic is isolated from this internal loop, keeping the path entirely register-to-register (`1` clock cycle). However, scaling `NUM_SLOTS` or `NUM_REGS` deepens this purely combinational chain directly.
2. **Path B — Counter Compare & Control Loop (`ctrl_status_regs`):**
   - Starts at `count_q[31:0]` / `threshold_q[31:0]` FFs.
   - Traverses 32-bit magnitude comparator (`count_q >= threshold_q`), combined with combinational decode of incoming `wr_en`/`wr_addr`/`wr_strb`/`wr_data` (`soft_rst_pulse`, `w1c_ovf_clear`), feeding next-state muxes and clock-enables of `count_q` (32 FFs), `match_count_q` (8 FFs), `ovf_sticky_q`, and `ctrl_enable_q`.
   - Adding a single-cycle `SOFT_RST` override directly into the `match_event` combinational path ties bus write decode onto the 32-bit comparator critical path.
3. **Path C — Write Address Decode + Validation to Byte-Enable FFs:**
   - Starts at `u_axi_slave_if.reg_wr_addr_q` -> `addr_decoder` (`wr_hit*`) -> peripheral offset/alignment check -> FF clock-enable (`CE`) of 256 FFs in `reg_bank` + `96` RW FFs in `gpio_periph` + `ctrl_status_regs` FFs, alongside `resp_router` -> `s_axi_bresp`.

### 3.4 What Generic Yosys Synthesis Does NOT Prove

- Generic Yosys synthesis (`synth` without target-device `synth_xilinx`/`synth_ice40`/`synth_ecp5` + vendor place-and-route + STA) provides **zero** information about:
  - Target FPGA LUT/FF/CARRY4 packing efficiency or routing congestion.
  - Setup/hold slack under concrete clock constraints (`.sdc`/`.xdc`), clock skew, or I/O pad delay (`gpio_in`, `gpio_out`, `gpio_oe`, `irq_out`).
  - Asynchronous reset recovery/removal timing checks (`negedge aresetn`).
  - Clock-domain crossing integrity on unsynchronized `gpio_in`.
