# FPGA Portability Report

**Status**: RTL is written in generic, vendor-neutral synthesizable Verilog-2001. **No physical FPGA synthesis, place-and-route, or board deployment has been performed.**

---

## 1. Suitability for Common FPGA Synthesis Flows

- **Vendor-neutral HDL**: Uses standard IEEE 1364-2001/2005 constructs (`module`, `parameter`, `localparam`, `generate`, `always @(posedge aclk or negedge aresetn)`, `always @(*)`, indexed part-select `[b*8 +: 8]`) compatible with Xilinx Vivado, Intel Quartus, Lattice Radiant/IceStorm (`yosys` + `nextpnr`), and Microchip Libero.
- **Vendor-specific dependencies**: **None** (zero vendor IP cores, `IOBUF`/`BUFG` primitives, `BRAM` macros, PLLs, or `(* attribute *)` pragmas).
- **Latch & tri-state cleanliness**: Zero inferred latches (`0` in Yosys `PROC_DLATCH`) and zero internal `z` tri-state drivers (`gpio_out` and `gpio_oe` are split unidirectional buses, which FPGA synthesis maps cleanly to external IOB primitives).

---

## 2. Reset & I/O Implementation Assumptions

1. **Asynchronous active-low reset (`aresetn`)**:
   - All `612` flip-flops map to asynchronous-reset/preset registers (`$_DFFE_PN0P_`, `$_DFFE_PN1P_`, `$_DFF_PN0_`).
   - **FPGA architecture note**: Some FPGA families (especially Xilinx UltraScale/7-Series) prefer synchronous resets so control sets share resources and pack cleanly into DSP/BRAM/SRL structures, whereas async reset blocks certain packing optimizations and requires **reset recovery/removal timing checks** on release. If `aresetn` comes from an external push-button or asynchronous bus bridge, releasing `aresetn` asynchronously can leave different flip-flops exiting reset on different clock edges!
2. **External GPIO (`gpio_in`, `gpio_out`, `gpio_oe`)**:
   - `gpio_in` connects straight into a single flip-flop stage (`gpio_in_q`). If connected to external off-chip switches/sensors asynchronous to `aclk`, a single flip-flop risks **metastability** when `gpio_in` transitions near the rising edge of `aclk`.
   - `gpio_out` and `gpio_oe` are unidirectional ports; physical bidirectional FPGA pins (`inout [31:0] gpio_pad`) require vendor `IOBUF` / tri-state buffer wrappers at the FPGA board top level.
3. **Single-cycle `reg_bank` storage (`256` FFs)**:
   - Synthesizes cleanly as distributed flip-flops/LUT-RAM (`8` registers is tiny, so FF implementation is appropriate for FPGA fabric rather than wasting a full Block RAM).

---

## 3. Changes Required Before Deploying to an FPGA Board

1. **Add an FPGA Board Wrapper (`fpga_top.v`)**:
   - Instantiate a **clocking wizard / PLL / MMCM** (or `BUFG` on raw board clock) to derive a clean `aclk` and locked reset condition.
   - Add a **2-flip-flop reset synchronizer** (asynchronous assert on board/AXI reset, synchronous deassert aligned to `aclk`) driving `aresetn` of `axi4_lite_soc_top`.
   - Add **2-flip-flop metastability synchronizers** on asynchronous `gpio_in` pins (or place `ASYNC_REG` attributes on sync stages) before feeding `axi4_lite_soc_top.gpio_in`.
   - Instantiate **bidirectional `IOBUF` primitives** (or behavioral `assign gpio_pad[i] = gpio_oe[i] ? gpio_out[i] : 1'bz; assign gpio_in[i] = gpio_pad[i];` at the very top FPGA pin wrapper) if connecting to physical bidirectional pins.
2. **Connect an On-Chip AXI4-Lite Master**:
   - Connect `s_axi_*` to a soft/hard processor or AXI master (e.g., MicroBlaze, Zynq PS AXI GP port, VexRiscv AXI bridge, or JTAG-to-AXI master) with matching `32`-bit address/data widths.
3. **Add Target Constraints (`.xdc` / `.sdc` / `.pcf`)**:
   - Pin locations (`PACKAGE_PIN`), I/O voltage standards (`LVCMOS33` / `LVCMOS18`), clock period (`create_clock`), and I/O timing / `ASYNC_REG` constraints.
4. **Run Vendor Synthesis, Place-and-Route, and Bitstream Checks**:
   - Confirm zero timing violations (positive WNS/WHS), acceptable LUT/FF utilization, and optionally probe live AXI transactions with ILA/SignalTap before claiming FPGA deployment.
