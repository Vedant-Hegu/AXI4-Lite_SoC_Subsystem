# AXI4-Lite Protocol Audit — AXI4-Lite SoC Subsystem

**Audit Date:** 2026-12-15  
**Primary Modules Audited:** `rtl/axi4_lite_slave_if.v`, `rtl/addr_decoder.v`, `rtl/resp_router.v`, `rtl/axi4_lite_soc_top.v`, and peripheral response paths (`rtl/reg_bank.v`, `rtl/ctrl_status_regs.v`, `rtl/gpio_periph.v`).  
**Scope & Disclaimer:** Protocol conformance is evaluated by inspecting the RTL against AMBA AXI4-Lite channel rules (handshake dependencies, ordering, stability, reset, responses). **No official ARM AXI VIP compliance certification or formal verification is claimed.**

---

## 1. Protocol Compliance Matrix

| AXI4-Lite Requirement | Status in RTL | Evidence & Behavior | Classification |
| --- | :---: | :--- | --- |
| **AW & W Channel Independence (No Cyclic Wait)** | Compliant | `s_axi_awready` and `s_axi_wready` are driven by independent capture flags (`aw_captured`, `w_captured`, `rtl/axi4_lite_slave_if.v:151-174`). Neither waits for the other's `VALID`. | Verified in RTL |
| **AW-first / W-first / Simultaneous Ordering** | Compliant | Combinational `aw_done = aw_captured \|\| aw_hs` and `w_done = w_captured \|\| w_hs` trigger `reg_wr_en <= 1'b1` once both channels complete (`lines 108-112, 165-174`). | Verified in RTL |
| **`BVALID` Dependency on Both `AW` & `W` Handshakes** | Compliant | `reg_wr_en` asserts only after `aw_done && w_done`, and `s_axi_bvalid` asserts only after `reg_wr_en && reg_wr_ready` (`lines 131-140`). | Verified in RTL |
| **`AR` -> `RVALID` Dependency (No `RREADY` Pre-Condition)** | Compliant | `s_axi_arready` asserts regardless of `s_axi_rready`; `s_axi_rvalid` asserts after `ar_hs` + `reg_rd_en && reg_rd_ready` (`lines 187-199`). | Verified in RTL |
| **`VALID` Persistence & Payload Stability (`B`, `R`)** | Compliant | `s_axi_bvalid`/`s_axi_bresp` and `s_axi_rvalid`/`s_axi_rdata`/`s_axi_rresp` are registered at internal acceptance and held unchanged while `!s_axi_bready` / `!s_axi_rready` (`lines 131-149, 192-208`). | Verified in RTL |
| **Read & Write Channel Concurrency** | Compliant | Separate write (`lines 117-177`) and read (`lines 182-220`) FSMs run concurrently; `addr_decoder` and `resp_router` keep independent `wr`/`rd` paths (`rtl/addr_decoder.v:45-78`, `rtl/resp_router.v:65-86`). | Verified in RTL |
| **AXI4-Lite Legal Responses (`OKAY`, `SLVERR`, `DECERR`; No `EXOKAY`)** | Compliant | `sanitize_resp` (`rtl/axi4_lite_slave_if.v:97-105`) maps `2'b01` (`EXOKAY`) to `2'b10` (`SLVERR`). Unmapped addresses return `DECERR` (`2'b11`) in `resp_router`. | Verified in RTL |
| **Reset Output State (`BVALID=0`, `RVALID=0`)** | Compliant | Async active-low reset clears `s_axi_bvalid`, `s_axi_rvalid`, `reg_wr_en`, `reg_rd_en`, `aw_captured`, `w_captured` (`lines 119-130, 183-186`). | Verified in RTL |
| **`AWREADY`/`WREADY`/`ARREADY` Held HIGH During Reset** | Legal but Non-Ideal | Reset sets `s_axi_awready=1`, `s_axi_wready=1`, `s_axi_arready=1` (`lines 120-121, 184`). Spec allows any `READY` state during reset while master drives `VALID=0`, though VIPs commonly prefer `READY=0` during reset. | Minor Architectural Note |
| **Protection Attributes (`AWPROT`, `ARPROT`)** | Ignored Downstream | Captured in `reg_wr_prot` (`line 154`) and `reg_rd_prot` (`line 190`), left unconnected at top level (`rtl/axi4_lite_soc_top.v:75, 81`). | Intentional Limitation |
| **Outstanding Transactions / Back-to-Back Throughput** | Single-Outstanding (Non-Pipelined) | `AWREADY`/`WREADY` and `ARREADY` remain `0` after acceptance until the cycle after `b_hs` / `r_hs` (`lines 136-148, 197-207`). | Intentional Limitation |
| **Liveness Guard on Internal Wait States** | Missing | No timeout watchdog if an external/future peripheral stalls `reg_wr_ready` or `reg_rd_ready` indefinitely (`BVALID`/`RVALID` never assert). | Protocol Liveness Risk |

---

## 2. Detailed Protocol Analysis

### 2.1 Write Channel Ordering & Backpressure (`AW`, `W`, `B`)

1. **Address and Data Arrival Flexibility:**
   - When `s_axi_awvalid && s_axi_awready` (`aw_hs`), `s_axi_awaddr` and `s_axi_awprot` are captured into `reg_wr_addr` and `reg_wr_prot`, `s_axi_awready` clears to `0`, and `aw_captured` sets to `1` if `W` is not yet complete (`rtl/axi4_lite_slave_if.v:151-159`).
   - Symmetrically, `w_hs` captures `s_axi_wdata` and `s_axi_wstrb`, clears `s_axi_wready`, and sets `w_captured` (`lines 160-164`).
   - Regardless of whether `AW` leads `W` by $N$ cycles, `W` leads `AW` by $N$ cycles, or both arrive in the same cycle, `aw_done && w_done` (`line 165`) becomes true on the cycle the second half completes, asserting `reg_wr_en <= 1'b1` cleanly on the next rising clock edge while forcing both `s_axi_awready <= 1'b0` and `s_axi_wready <= 1'b0` (`lines 166-172`).
   - **Important subtle consequence (Verified Correct):** Once `aw_hs` completes while `WVALID=0`, `s_axi_awready` drops immediately to `0`, preventing a subsequent `AW` beat from corrupting `reg_wr_addr` before `W` arrives.

2. **Response Stability & `EXOKAY` Prevention:**
   - During downstream wait states (`reg_wr_en=1, reg_wr_ready=0`), `reg_wr_en` and all captured write payload signals remain registered and untouched (`lines 131-140`).
   - On the clock edge where `reg_wr_en && reg_wr_ready`, `reg_wr_en` clears, `s_axi_bvalid <= 1'b1`, and `s_axi_bresp <= sanitize_resp(reg_wr_resp)`.
   - While `s_axi_bvalid && !s_axi_bready`, no registers are rewritten; only `b_hs` (`s_axi_bvalid && s_axi_bready`) clears `s_axi_bvalid` and restores `s_axi_awready <= 1'b1`, `s_axi_wready <= 1'b1` (`lines 142-148`).

### 2.2 Read Channel (`AR`, `R`)

- `ar_hs` latches `s_axi_araddr` into `reg_rd_addr`, drops `s_axi_arready` to `0`, and raises `reg_rd_en <= 1'b1` (`rtl/axi4_lite_slave_if.v:187-191`).
- After `reg_rd_en && reg_rd_ready`, `s_axi_rvalid` asserts alongside latched `s_axi_rdata` and sanitized `s_axi_rresp`.
- `s_axi_rvalid`, `s_axi_rdata`, and `s_axi_rresp` remain rock-solid throughout any duration of `s_axi_rready == 0` (`lines 199-207`).

### 2.3 Address Decoding, Permissions & Response Semantics

- **Write-Strobe `4'b0000` (Zero-Byte Write):** In `reg_bank`, `ctrl_status_regs`, and `gpio_periph`, an aligned write to a valid RW offset with `WSTRB = 4'b0000` succeeds as a legal no-op (`OKAY`), whereas a write with `WSTRB = 4'b0000` to an unaligned, out-of-range, or RO offset returns `SLVERR` (`rtl/reg_bank.v:87`, `rtl/ctrl_status_regs.v:88-90`, `rtl/gpio_periph.v:134-141`), and to an unmapped page returns `DECERR` (`rtl/resp_router.v:82`).
- **Simultaneous Same-Address Read & Write:** Because all peripherals have zero-wait combinational `rd_data` driven from registered flops (`reg_bank`, `ctrl_status_regs`, `gpio_periph`), an internal simultaneous `reg_wr_en && reg_rd_en` to the same register deterministically yields the pre-write value on that cycle's `R` capture while committing the write on that clock edge. Note that external `AW`/`W`/`AR` phase skews do not violate AXI4-Lite ordering because AXI defines no ordering guarantee between independent simultaneous write and read channels until their respective handshakes finish.

### 2.4 Genuine Protocol Risks vs. Intentional Architectural Limitations

#### A. Genuine Protocol / Integration Gaps
1. **Stall / Deadlock Vulnerability on `reg_*_ready`:** AXI4-Lite requires slaves to eventually complete accepted requests (`BVALID` / `RVALID` liveness). `axi4_lite_slave_if` provides no internal timeout fallback; if a future peripheral added behind `resp_router` fails to assert `reg_wr_ready` or `reg_rd_ready`, the AXI bus hangs permanently until hardware reset.
2. **Reset-Time `READY = 1` Behavior:** `axi4_lite_slave_if` drives `s_axi_awready = 1`, `s_axi_wready = 1`, and `s_axi_arready = 1` asynchronously while `aresetn == 0` (`lines 120-121, 184`). While AMBA AXI4-Lite allows `READY` to take any defined value during reset (provided masters hold `VALID = 0` until after reset deassertion and first rising edge), some third-party interconnects and VIP monitors expect `READY = 0` during reset so spurious early master `VALID` cannot appear accepted on the release edge.
3. **Lack of `AWPROT` / `ARPROT` Access Control Enforcement:** Although AXI4-Lite includes `AWPROT[2:0]` and `ARPROT[2:0]`, this subsystem treats all masters identically (`reg_wr_prot`/`reg_rd_prot` are unconnected in `axi4_lite_soc_top.v`).

#### B. Intentional Architectural Limitations (Protocol-Valid)
1. **1 Outstanding Transaction per Direction & 3-Cycle Zero-Wait Minimum Latency:**
   - Cycle $T_0$: `aw_hs` + `w_hs` accepted (`AWREADY`/`WREADY` drop at $T_0 \to T_1$).
   - Cycle $T_1$: `reg_wr_en = 1`, zero-wait `reg_wr_ready = 1` sampled -> `BVALID` drives at $T_2$.
   - Cycle $T_2$: `b_hs` accepted (`BVALID` drops, `AWREADY`/`WREADY` return HIGH at $T_3$).
   - Cycle $T_3$: Earliest cycle a second write can handshake `AW`/`W` -> minimum **3 clock cycles per zero-wait write or read** (throughput capped at 1 transaction every 3 cycles per channel, rather than 1 per cycle with skid buffers or overlapped `READY` re-assertion on `b_hs`/`r_hs`).
   - This is fully AXI4-Lite legal (slaves may assert `READY=0` between transactions), intentionally trading peak bandwidth for minimal FSM complexity.
2. **No Bursts / Narrow `SIZE` / Exclusive Accesses / IDs:** Omitted because AXI4-Lite restricts all transfers to fixed data-bus width (`32`-bit), length `1`, and no IDs or exclusive locks (`AWLEN`, `AWSIZE`, `AWBURST`, `AWLOCK`, `AWID` do not exist in AXI4-Lite).
