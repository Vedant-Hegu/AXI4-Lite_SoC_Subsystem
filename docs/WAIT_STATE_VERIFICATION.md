# Integrated AXI4-Lite SoC Wait-State Verification

**Date:** 2026-12-15  
**Simulation-Only Components Added:**
- [tb/axi4_lite_soc_wait_wrapper.v](file:///e:/visual%20main/AXI4_Lite_Project/tb/axi4_lite_soc_wait_wrapper.v)
- [tb/tb_axi4_lite_soc_wait.v](file:///e:/visual%20main/AXI4_Lite_Project/tb/tb_axi4_lite_soc_wait.v)

**Production RTL Status:** All 7 RTL files (`rtl/*.v`) remain **unmodified**.

---

## 1. Objective

In production configuration, `reg_bank`, `ctrl_status_regs`, and `gpio_periph` all respond in zero internal wait states (`wr_ready = 1`, `rd_ready = 1`). Prior to this work, multi-cycle peripheral wait states (`reg_*_ready = 0`) were tested only in unit testbenches (`tb_axi4_lite_slave_if`, `tb_resp_router`, `tb_axi4_lite_scoreboard`), leaving end-to-end SoC routing (`axi4_lite_slave_if` <-> `addr_decoder` <-> `resp_router` <-> peripherals) under downstream backpressure unverified.

---

## 2. Simulation-Only Wait-State Wrapper (`axi4_lite_soc_wait_wrapper.v`)

`axi4_lite_soc_wait_wrapper` instantiates the six unmodified production RTL submodules identically to `rtl/axi4_lite_soc_top.v`, inserting configurable per-slot, per-channel wait-state and hang injectors between `addr_decoder` / peripherals / `resp_router`:

- **Configurable Delays:** `cfg_wr_wait_0..2` and `cfg_rd_wait_0..2` independently set wait cycles (`0..255`) for Slot 0 (`reg_bank`), Slot 1 (`ctrl_status_regs`), and Slot 2 (`gpio_periph`).
- **Hung-Slave Controls:** `cfg_wr_hang[2:0]` and `cfg_rd_hang[2:0]` hold peripheral `ready = 0` indefinitely to verify missing-transaction timeout detection.
- **Side-Effect-Safe Enable Gating:** During injected wait cycles (`wait_cnt < cfg_wait`), `gated_periph_en` is held `0` so single-shot/auto-reload `CSR` (`SOFT_RST`, `W1C`, `MATCH_COUNT`) and `reg_bank`/`GPIO` writes execute once on the acceptance edge rather than repeating every wait cycle.
- **Wait-Cycle Poisoning:** While `gated_periph_ready = 0`, the injector drives `32'hBAAD_DEAD` and `2'b01` (`EXOKAY`) into `resp_router`, verifying that `axi4_lite_slave_if` never latches intermediate wait-cycle data/responses and never leaks `EXOKAY`.
- **Unmapped `DECERR` Bypass:** Because `addr_decoder` drives `wr_decerr`/`rd_decerr` straight into `resp_router`, unmapped reads/writes (`0x0000_0300`) bypass peripheral wait states and return `DECERR` (`0xDEAD_BEEF`) immediately as in production RTL.

---

## 3. Integrated Verification Setup (`tb_axi4_lite_soc_wait.v`)

Passively monitors the wait-state SoC wrapper using:
1. **`axi4_lite_protocol_monitor` (`u_proto_mon`)** — verifies `VALID` retention, payload stability, `B`/`R` backpressure stability, X/Z safety, and transaction ordering.
2. **Independent Transaction Scoreboard (`u_scoreboard`, `RESP_TIMEOUT_CYCLES = 256`, `CHECK_PINS = 1`)** — verifies every AXI write/read response, `RDATA`, `WSTRB`, `W1C`, 2-FF synchronized `GPIO_IN`, `gpio_out`, `gpio_oe`, and `irq_out` under variable wait latencies.
3. **Short-Timeout Watchdog Checker (`u_sb_watchdog`, `RESP_TIMEOUT_CYCLES = 16`, `QUIET_ON_ERROR = 1`)** — verifies missing-transaction timeout and `check_quiescent` failure detection when `cfg_wr_hang` or `cfg_rd_hang` stalls a peripheral.
4. **Internal Wait-State Stability Monitor** — asserts `dbg_reg_wr_en`/`dbg_reg_rd_en` stay `1`, internal address/data/strb remain constant, and `BVALID`/`RVALID` stay `0` across every `reg_*_ready == 0` cycle.
5. **Functional Coverage Tracker (`u_cov`)** — logs exercised AXI/SoC scenarios (`52` bins).

---

## 4. Test Scenarios & Observed Results

Executed via `powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1`:

- **Total `tb_axi4_lite_soc_wait` runtime:** `1616` clock cycles (`0` errors, `0` protocol violations, `0` internal wait-state hold violations).
- **Observed downstream wait cycles injected:** `wr_wait = 391`, `rd_wait = 286`.
- **Main scoreboard checked transactions:** `139` write transactions, `137` read transactions (`0` mismatches, `0` missing, `0` unexpected, `check_quiescent` passed).
- **Watchdog diagnostic catches (`Test 8`):** `missing_catches = 3` (hung Slot 0 write timeout, hung Slot 2 read timeout, and `check_quiescent` pending read catch).
- **Functional coverage (`tb_axi4_lite_soc_wait`):** `46 / 52` bins hit during the wait-state suite (`addr_unaligned_wr`, `addr_unaligned_rd`, `reset_idle`, `gpio_all_out`, `csr_oneshot_complete`, `csr_match_sat_0xFF` are covered in the `52/52` `tb_axi4_lite_soc_rand_stress` suite).
- **Full `10`-Testbench Regression + Yosys Synthesis (`synth/synth.ys`):** **PASS** (`0` compile warnings under `-g2005 -Wall`, `0` simulation errors, `0` Yosys problems, `0` latches, `346` pre-synth / `2071` post-synth generic cells, `644` FFs).

### Summary of Test Cases (`tb_axi4_lite_soc_wait`)

| Test | Scenario Covered | Observed Outcome |
| :---: | :--- | :---: |
| **1** | Delayed write responses across Slot 0 (`wait=4`), Slot 1 (`wait=3`, `W1C`, `SOFT_RST`), Slot 2 (`wait=5`, `GPIO_OUT`/`OE`/`SCRATCH`/`RO`) | **PASS** |
| **2** | Delayed read responses (`wait=4/3/5`), poison (`0xBAAD_DEAD` / `EXOKAY`) rejection, and `0`-wait unmapped `DECERR` bypass | **PASS** |
| **3** | `AW`-before-`W` (`4` cycles), `W`-before-`AW` (`4` cycles), and queued 2nd write held off under `5`-cycle wait | **PASS** |
| **4** | Asymmetric concurrent `R`/`W` race (fast `R` finishes before slow `B`; fast `B` before slow `R`; equal-wait same-addr `R/W`) | **PASS** |
| **5** | Combined downstream wait states (`4`–`5` cycles) + `BREADY`/`RREADY` backpressure stalls (`11` cycles) | **PASS** |
| **6** | Asynchronous reset mid-wait-state (`8`-cycle wait interrupted at cycle `3`) + clean recovery across all 3 slots | **PASS** |
| **7** | `120` random writes + `120` random reads concurrently under asymmetric waits (`wr=3/2/4`, `rd=2/4/1`), `BREADY`/`RREADY` stalls & `GPIO_IN` sync | **PASS** |
| **8** | Hung Slot 0 write (`cfg_wr_hang[0]=1`) & hung Slot 2 read (`cfg_rd_hang[2]=1`) watchdog + `check_quiescent` verification | **PASS** |

---

## 5. Limitations

- **Simulation-only fault wrapper:** `axi4_lite_soc_wait_wrapper.v` validates `axi4_lite_slave_if`, `addr_decoder`, and `resp_router` under real multi-cycle wait states without changing production RTL; real peripherals in `rtl/*.v` remain zero-wait-state.
- **No RTL bus timeout hardware:** Production `axi4_lite_slave_if` still has no hardware watchdog timer; hung-slave timeout was demonstrated cleanly on the scoreboard watchdog (`u_sb_watchdog`), not as an internal RTL fault response.
- **`tb_axi4_lite_soc_wait` hits `46/52` coverage bins by itself:** Full `52/52` coverage across unaligned offsets, idle reset, full `gpio_all_out`, and `0xFF` counter saturation is obtained alongside `tb_axi4_lite_soc_rand_stress`.
