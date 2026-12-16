# AXI4-Lite SoC Subsystem — Architecture & Design Specification

## 1. Project Goal

I built this 32-bit **AXI4-Lite SoC Subsystem** in IEEE 1364-2001/2005 Verilog (`-g2005 -Wall` and Yosys `read_verilog`) to practice designing a clean memory-mapped bus interconnect and verifying it step by step. The hardware design connects a 5-channel AXI4-Lite slave interface, an independent read/write address decoder, three memory-mapped peripherals (`reg_bank`, `ctrl_status_regs`, and `gpio_periph`), and a response router that separates peripheral errors (`SLVERR`) from decode faults (`DECERR`).

---

## 2. Block Architecture

```text
                     +-----------------------------------------------------------+
                     |                    axi4_lite_soc_top                      |
                     |                                                           |
  AXI4-Lite Master   |  +-------------------+        +------------------------+  |
  ==================>|  | axi4_lite_slave_if|------->|      addr_decoder      |  |
  AW, W, B, AR, R    |  | (5-ch handshake,  |  wr/rd |  (independent wr & rd  |  |
                     |  |  indep. AW/W,     |  addr  |   slot decode + decerr)|  |
                     |  |  registered resp) |        +-----------+------------+  |
                     |  +---------+---------+                    | periph_*_en   |
                     |            ^                              | & offset[7:0] |
                     |            |                              v               |
                     |            |     +----------------------------------+     |
                     |            |     |      Memory-Mapped Peripherals   |     |
                     |            |     |  [0] reg_bank (0x0000..0x00FF)   |     |
                     |   wr_resp  |     |  [1] ctrl_status_regs (0x0100..) |---->| irq_out
                     |   rd_data  |     |  [2] gpio_periph (0x0200..0x02FF)|<===>| gpio_in/out/oe
                     |   rd_resp  |     +----------------+-----------------+     |
                     |            |                      |                       |
                     |            |     +----------------v-----------------+     |
                     |            +-----|           resp_router            |     |
                     |                  | (muxes ready/data/resp; injects  |     |
                     |                  |  DECERR on unmapped addresses)   |     |
                     |                  +----------------------------------+     |
                     +-----------------------------------------------------------+
```

---

## 3. Memory Map & Register Specification (32-bit Byte-Addressed)

The default parameterization uses `ADDR_WIDTH = 32`, `DATA_WIDTH = 32` (`STRB_WIDTH = 4`), dividing the bottom of the address space into three 256-byte (`0x100`) peripheral windows inside `0x0000_0000`–`0x0000_02FF`:

| Address Range | Slot | Module | Description |
| :--- | :---: | :--- | :--- |
| `0x0000_0000` – `0x0000_00FF` | 0 | `reg_bank` | 8 x 32-bit general-purpose `RW` registers (`0x00`..`0x1C`) with byte `WSTRB`; offsets `>= 0x20` or unaligned offsets return `SLVERR` (`2'b10`). |
| `0x0000_0100` – `0x0000_01FF` | 1 | `ctrl_status_regs` | Control/Status & Timer/Counter CSR bank (`CTRL`, `STATUS`, `THRESHOLD`, `COUNT`, `PERIPH_ID`); unaligned, out-of-range, or `RO` writes return `SLVERR` (`2'b10`). |
| `0x0000_0200` – `0x0000_02FF` | 2 | `gpio_periph` | 32-bit GPIO & scratchpad peripheral (`GPIO_OUT`, `GPIO_OE`, `GPIO_IN`, `SCRATCH`); unaligned, out-of-range, or `GPIO_IN` writes return `SLVERR` (`2'b10`). |
| `0x0000_0300` – `0xFFFF_FFFF` | — | Unmapped | `addr_decoder` asserts `wr_decerr`/`rd_decerr` and gates all peripheral enables to `0`; `resp_router` returns `DECERR` (`2'b11`) and `32'hDEAD_BEEF` on read. |

### Slot 1 (`ctrl_status_regs`) Register Details
- `0x0100` `CTRL` (`RW`, reset `0x0000_0000`): `[0] ENABLE`, `[1] AUTO_RELOAD`, `[2] IRQ_EN`, `[3] SOFT_RST` (self-clearing 1-cycle pulse, always reads `0`), `[31:4]` reserved (`0`).
- `0x0104` `STATUS` (`RO`/`W1C`, reset `0x0000_0000`): `[0] RUNNING` (`RO`), `[1] OVF_STICKY` (`W1C`; hardware match-set takes priority over simultaneous `W1C`), `[2] IRQ_PENDING` (`RO`), `[15:8] MATCH_COUNT` (`RO`, saturates at `0xFF`).
- `0x0108` `THRESHOLD` (`RW`, reset `0x0000_000F`): 32-bit match threshold (`count_q >= threshold_q`), supports `WSTRB`.
- `0x010C` `COUNT` (`RO`, reset `0x0000_0000`): Live 32-bit hardware counter; writes return `SLVERR`.
- `0x0110` `PERIPH_ID` (`RO`, fixed `0xA410_0100`): Read-only peripheral ID; writes return `SLVERR`.

### Slot 2 (`gpio_periph`) Register Details
- `0x0200` `GPIO_OUT` (`RW`, reset `0x0000_0000`): Drives `gpio_out[31:0]`, supports `WSTRB`.
- `0x0204` `GPIO_OE` (`RW`, reset `0x0000_0000`): Drives `gpio_oe[31:0]` (`1` = output enabled, `0` = input), supports `WSTRB`.
- `0x0208` `GPIO_IN` (`RO`, reset `0x0000_0000`): Synchronized input sample register (`gpio_in[31:0]` passes through two `aclk`-clocked flip-flop stages `gpio_in_meta` -> `gpio_in_sync`; 2-cycle latency, writes return `SLVERR`).
- `0x020C` `SCRATCH` (`RW`, reset `0x0000_0000`): 32-bit scratchpad register, supports `WSTRB`.

---

## 4. Module Responsibilities & Internal Bus Interface

| Step | Module | Source File | What It Does |
| :---: | :--- | :--- | :--- |
| 1 | `axi4_lite_slave_if` | `rtl/axi4_lite_slave_if.v` | Captures `AW` and `W` independently, handles `AR`/`R` separately, holds `B`/`R` outputs stable under backpressure, waits on `reg_*_ready`, and maps illegal `EXOKAY` (`2'b01`) to `SLVERR`. |
| 2 | `reg_bank` | `rtl/reg_bank.v` | Implements 8 x 32-bit `RW` registers with per-byte `WSTRB`, word-alignment and bounds checks, and asynchronous active-low reset (`aresetn`). |
| 3 | `ctrl_status_regs` | `rtl/ctrl_status_regs.v` | Implements control/status registers, a 32-bit up-counter (one-shot and auto-reload), `irq_out` masking, `SOFT_RST`, and `W1C` sticky status bits. |
| 4 | `addr_decoder` | `rtl/addr_decoder.v` | Decodes write and read addresses combinationally across all four regions, slices the `[7:0]` offset, gates peripheral enables with `wr_en`/`rd_en`, and asserts `wr_decerr`/`rd_decerr`. |
| 5 | `gpio_periph` | `rtl/gpio_periph.v` | Implements `GPIO_OUT`, `GPIO_OE`, 2-stage synchronized `GPIO_IN`, and `SCRATCH` with byte strobes, read-only protection, and async active-low reset. |
| 6 | `resp_router` | `rtl/resp_router.v` | Muxes read/write `ready`, `resp`, and `rd_data` from the active slot back onto the internal bus, injecting `DECERR` (`2'b11`) and `32'hDEAD_BEEF` on decode misses. |
| 7 | `axi4_lite_soc_top` | `rtl/axi4_lite_soc_top.v` | Connects all six modules and exposes the top-level AXI4-Lite ports, `gpio_in/out/oe`, and `irq_out`. |

### Internal Register Bus
- **Internal Write Bus**: `wr_en` (held HIGH until `wr_ready` goes high), `wr_ready`, `wr_addr[31:0]`, `wr_data[31:0]`, `wr_strb[3:0]`, `wr_prot[2:0]` (all held steady while `wr_en` waits on `wr_ready`), and `wr_resp[1:0]` (sampled on acceptance).
- **Internal Read Bus**: `rd_en` (held HIGH until `rd_ready` goes high), `rd_ready`, `rd_addr[31:0]`, `rd_prot[2:0]` (held steady while `rd_en` waits), `rd_data[31:0]`, and `rd_resp[1:0]`.
- **AXI Response Encodings**: `2'b00` (`OKAY`), `2'b10` (`SLVERR`), `2'b11` (`DECERR`). `2'b01` (`EXOKAY`) is not allowed in AXI4-Lite and is converted to `SLVERR`.

---

## 5. Verification & Synthesis Summary

- **HDL Dialect**: Synthesizable IEEE 1364-2001/2005 Verilog (`iverilog -g2005 -Wall` and Yosys `0.66` `read_verilog`).
- **Simulation Suites**: All 10 self-checking testbenches (`tb_axi4_lite_slave_if`, `tb_reg_bank`, `tb_ctrl_status_regs`, `tb_addr_decoder`, `tb_gpio_periph`, `tb_resp_router`, `tb_axi4_lite_scoreboard`, `tb_axi4_lite_soc_top`, `tb_axi4_lite_soc_rand_stress`, and `tb_axi4_lite_soc_wait`) pass with `0` warnings and `0` errors.
- **Yosys Synthesis (`synth/synth.ys`)**: `axi4_lite_soc_top` synthesizes with `0` RTL warnings, `0` inferred latches, `0` `check` problems, `346` pre-synthesis RTL cells, and `2071` post-synthesis generic cells (`644` flip-flops across all submodules, including `64` FFs in `gpio_in_meta` + `gpio_in_sync`, up `+32` FFs from the initial single-stage input capture).

---

## 6. Known Limitations

1. **Non-pipelined interface (1 outstanding write + 1 outstanding read)**: `axi4_lite_slave_if` keeps one active transaction per direction (`3`-cycle minimum turnaround) rather than deep pipelining, which makes control logic simpler at the cost of peak throughput.
2. **Same-cycle read/write ordering**: When an internal write and read hit the same register on the exact same clock edge, the combinational peripheral read mux returns the pre-write value while the write takes effect on that clock edge.
3. **Unused `AWPROT`/`ARPROT` downstream**: `axi4_lite_slave_if` latches protection bits into `reg_wr_prot`/`reg_rd_prot`, but peripherals do not enforce privileged or secure access checks.
4. **No hardware bus timeout in production RTL**: Production peripherals respond in `0` wait states (`wr_ready = 1`, `rd_ready = 1`). Wait-state stalls and hung-slave timeout detection were tested via the simulation-only `axi4_lite_soc_wait_wrapper`, while the production RTL itself has no bus watchdog timer.
5. **No formal verification, VIP certification, or FPGA deployment**: Testing relies on Icarus Verilog simulation and Yosys generic synthesis only; no SymbiYosys formal proof, official ARM VIP run, or FPGA place-and-route timing closure was performed.
