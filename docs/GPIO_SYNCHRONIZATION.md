# GPIO Two-Stage Input Synchronization (`gpio_periph`)

**Date:** 2026-12-15  
**Modified RTL:** `rtl/gpio_periph.v`  
**Updated Verification:** `tb/tb_gpio_periph.v`, `tb/tb_axi4_lite_soc_top.v`, `tb/axi4_lite_soc_ref_model.v`

---

## 1. Why Synchronization Is Necessary

External GPIO input pins (`gpio_in[31:0]`) can transition asynchronously with respect to the AXI4-Lite subsystem clock (`aclk`). Previously, `gpio_periph` sampled `gpio_in` directly into a single register stage (`gpio_in_q <= gpio_in`) whose output drove the read multiplexer (`rd_data`). If an external transition violated the setup or hold window of `gpio_in_q`, that single register could enter a metastable state whose unsettled voltage or delayed resolution propagates directly into downstream combinational read routing (`resp_router` -> `axi4_lite_slave_if`).

Adding a two-flip-flop synchronizer (`gpio_in_meta` -> `gpio_in_sync`) isolates the first sampling stage and allows an extra full `aclk` period for any metastable condition on `gpio_in_meta` to settle before `gpio_in_sync` captures it.

> **Important Note on Metastability:** A two-stage flip-flop synchronizer **does not eliminate metastability**, which is a fundamental physical phenomenon in bistable circuits. Instead, it **reduces the probability** of metastability propagating into downstream `aclk`-domain logic by providing one full clock cycle of resolution time between the two registers (exponentially improving Mean Time Between Failures, MTBF, on target silicon).

---

## 2. How the Two-Stage Synchronizer Works

In [gpio_periph.v](file:///e:/visual%20main/AXI4_Lite_Project/rtl/gpio_periph.v):

```verilog
(* ASYNC_REG = "TRUE" *) reg [DATA_WIDTH-1:0] gpio_in_meta;
(* ASYNC_REG = "TRUE" *) reg [DATA_WIDTH-1:0] gpio_in_sync;

always @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
        gpio_in_meta <= {DATA_WIDTH{1'b0}};
        gpio_in_sync <= {DATA_WIDTH{1'b0}};
    end else begin
        gpio_in_meta <= gpio_in;
        gpio_in_sync <= gpio_in_meta;
    end
end
```

- **Signal Flow:** External pad signal `gpio_in[31:0]` $\rightarrow$ Stage 1 FF `gpio_in_meta[31:0]` $\rightarrow$ Stage 2 FF `gpio_in_sync[31:0]` $\rightarrow$ `ADDR_GPIO_IN` (`0x08`) read multiplexer (`rd_data`).
- **No Combinational Feedthrough:** `gpio_in` connects exclusively to the `D` input of `gpio_in_meta`; no combinational path exists from `gpio_in` into control logic, `wr_resp`, `rd_resp`, or `rd_data`.
- **Preserved Functionality:** Register map (`0x00` `GPIO_OUT`, `0x04` `GPIO_OE`, `0x08` `GPIO_IN`, `0x0C` `SCRATCH`), AXI4-Lite slave interface (`axi4_lite_slave_if`), `WSTRB` behavior, and `gpio_out`/`gpio_oe` outputs remain unchanged.

---

## 3. Synchronization Latency & Reset Behavior

- **Synchronization Latency (`2` `aclk` rising edges):**
  - Rising edge 1 (`E1`): `gpio_in_meta` captures `gpio_in`; `gpio_in_sync` still holds the previous stable value.
  - Rising edge 2 (`E2`): `gpio_in_sync` captures `gpio_in_meta`, making the new input readable at `ADDR_GPIO_IN` (`0x08`).
  - Including the AXI4-Lite slave read FSM (`AR` capture $\rightarrow$ internal read $\rightarrow$ `RVALID`), external pin changes become observable after the synchronizer settles across two `aclk` edges.
- **Reset Behavior:** Under asynchronous active-low reset (`!aresetn`), both `gpio_in_meta` and `gpio_in_sync` immediately clear to `32'h0000_0000`, matching all other registers in `gpio_periph`. Neither register takes on X/Z values during or after reset deassertion.

---

## 4. Verification Summary

All verification checks ran via `powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1` after the final edit (`ExitCode = 0`, `0` compile warnings, `0` errors):

| Target | Result | GPIO Synchronizer Coverage |
| --- | :---: | :--- |
| `tb_gpio_periph` | **PASS** (`0` errors, `7` tests) | Explicitly verifies no combinational bypass before `E1`, stage-1 isolation after `E1` (`GPIO_IN` holds old value), synchronized capture on `E2`, between-edge transitions (`@(negedge aclk); #2`), simultaneous 32-bit changes, post-reset 2-cycle re-acquisition, and zero X/Z values. |
| `tb_axi4_lite_soc_top` | **PASS** (`0` errors, `111` txns across `14` test groups, `492` cycles, `0` proto violations) | `Test 6` validates mixed-direction loopback; `Test 14` verifies AXI read latency across 1st vs 2nd sync edge for between-edge transitions, multi-bit toggles, unchanged `gpio_out`/`gpio_oe`, and X/Z-free post-reset recovery. |
| `tb_axi4_lite_soc_rand_stress` | **PASS** (`0` errors, `52/52` coverage bins, `657` wr + `651` rd txns, `0` mismatches, `0` proto violations) | Updated `axi4_lite_soc_ref_model.v` (`ref_gpio_in_meta` -> `ref_gpio_in_sync`) matches DUT cycle-accurately across randomized `ext_gpio_drive` and `GPIO_OE` mutations. |
| Remaining Unit TBs (`5` suites) | **PASS** | `tb_axi4_lite_slave_if`, `tb_reg_bank`, `tb_ctrl_status_regs`, `tb_addr_decoder`, `tb_resp_router` all pass unchanged. |

---

## 5. Synthesis Observations (Yosys 0.66)

Generic Yosys synthesis (`synth -top axi4_lite_soc_top` via `synth/synth.ys` and standalone `synth -top gpio_periph`):

| Scope | Before (1-FF `gpio_in_q`) | After (2-FF `meta` + `sync`) | Delta |
| --- | :---: | :---: | :---: |
| **`gpio_periph` Total Cells** | `425` | `457` | `+32` |
| **`gpio_periph` Flip-Flops** | `128` (`96 $_DFFE_PN0P_`, `32 $_DFF_PN0_`) | `160` (`96 $_DFFE_PN0P_`, `64 $_DFF_PN0_`) | `+32 $_DFF_PN0_` |
| **`axi4_lite_soc_top` Total Cells** | `2039` | `2071` | `+32` |
| **`axi4_lite_soc_top` Flip-Flops** | `612` (`571 $_DFFE_PN0P_`, `4 $_DFFE_PN1P_`, `37 $_DFF_PN0_`) | `644` (`571 $_DFFE_PN0P_`, `4 $_DFFE_PN1P_`, `69 $_DFF_PN0_`) | `+32 $_DFF_PN0_` |
| **Latches / Yosys Problems** | `0` latches / `0` problems | `0` latches / `0` problems | Unchanged |

- **Preservation Confirmed:** Inspection of `synth/axi4_lite_soc_top_netlist.v` confirms both `gpio_in_meta[31:0]` and `gpio_in_sync[31:0]` remain intact after Yosys optimization (`gpio_in -> gpio_in_meta -> gpio_in_sync -> read mux`), and `ASYNC_REG = "TRUE"` attributes compiled cleanly with `iverilog -g2005 -Wall` (`0` warnings) and `yosys 0.66`.

---

## 6. FPGA Considerations & Remaining Limitations

- **Vendor Placement & Timing Constraints (Not Executed Here):** In FPGA flows (e.g., Vivado/Quartus), `(* ASYNC_REG = "TRUE" *)` guides close co-location of `gpio_in_meta` and `gpio_in_sync` within the same slice/LAB to maximize inter-flop resolution slack, paired with `set_false_path` / `set_max_delay` constraints on the asynchronous external `gpio_in` pin. **No FPGA synthesis, place-and-route, timing closure, or hardware deployment is claimed.**
- **Coherent Multi-Bit Buses:** Each bit of `gpio_in[31:0]` is independently 2-FF synchronized (`bit-by-bit CDC`). If software samples an externally generated multi-bit parallel word whose bits skew near an `aclk` edge, individual bits may resolve on adjacent clock cycles unless external handshake/valid strobing or Gray coding is used.
- **No Pulse-Stretching / Glitch Filtering:** Input pulses narrower than 1 `aclk` period may be missed between rising clock edges (standard behavior for level-sampling synchronizers without edge capture/debouncing).
- **Raw Async Reset Distribution:** `aresetn` remains directly async-distributed without a synchronous reset-release bridge.
