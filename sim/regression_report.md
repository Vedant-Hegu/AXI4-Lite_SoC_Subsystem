# AXI4-Lite SoC Subsystem — Regression Report

- **Started**: 2026-12-15 23:01:17
- **Finished**: 2026-12-15 23:01:22
- **Overall Status**: **PASSED**
- **Seed**: Default reproducible seed (`0x20261215` / `539365909`)

## Testbench Results

| Target | Compile (`-g2005 -Wall`) | Simulation | Summary |
| :--- | :---: | :---: | :--- |
| `tb_axi4_lite_slave_if` | PASS | **PASS** | ALL TESTS PASSED (tb_axi4_lite_slave_if): 0 errors across 10 tests (133 cycles, 0 proto violations). |
| `tb_reg_bank` | PASS | **PASS** | ALL TESTS PASSED (tb_reg_bank): 0 errors across 9 tests. |
| `tb_ctrl_status_regs` | PASS | **PASS** | ALL TESTS PASSED (tb_ctrl_status_regs): 0 errors across 8 tests. |
| `tb_addr_decoder` | PASS | **PASS** | ALL TESTS PASSED (tb_addr_decoder): 0 errors across 5 tests. |
| `tb_gpio_periph` | PASS | **PASS** | ALL TESTS PASSED (tb_gpio_periph): 0 errors across 7 tests. |
| `tb_resp_router` | PASS | **PASS** | ALL TESTS PASSED (tb_resp_router): 0 errors across 5 tests. |
| `tb_axi4_lite_scoreboard` | PASS | **PASS** | ALL TESTS PASSED (tb_axi4_lite_scoreboard): 0 errors across 8 tests. |
| `tb_axi4_lite_soc_top` | PASS | **PASS** | SYSTEM TESTS PASSED (tb_axi4_lite_soc_top): 0 errors, 111 AXI txns across 14 test groups (493 cycles, 0 proto violations, scoreboard wr=56 rd=55). |
| `tb_axi4_lite_soc_rand_stress` | PASS | **PASS** | STATUS: ALL RANDOMIZED & STRESS TESTS PASSED (0 errors). |
| `tb_axi4_lite_soc_wait` | PASS | **PASS** | WAIT TESTS PASSED (tb_axi4_lite_soc_wait): 0 errors across 8 tests (1616 cycles, wr=139 rd=137). |

## Synthesis Check (synth/synth.ys)

- **Status**: **PASS**
- **Exit Code**: 0
- **Latches Inferred**: False
- **Log File**: [synth/synth.log](../synth/synth.log)

## Randomized & Stress Run Output

```text
VCD info: dumpfile sim/tb_axi4_lite_soc_rand_stress.vcd opened for output.
[INFO] Running Randomized & Stress Suite with SEED=0x20261215 (539365909)
[PHASE A] Launching 600 random writes + 600 random reads concurrently...
[PHASE A] Completed 600 random writes + 600 random reads (ref mismatches=0, proto violations=0)
[PHASE B] Running negative & stress suite...
================ FUNCTIONAL COVERAGE SUMMARY ================
  (Simulation scenario coverage only; not formal verification)
  aw_before_w                      :    202  [HIT]
  w_before_aw                      :    205  [HIT]
  aw_w_simultaneous                :    251  [HIT]
  rw_same_cycle_hs                 :    130  [HIT]
  rw_active_overlap                :   2894  [HIT]
  bready_stall                     :   1563  [HIT]
  bready_long_stall                :     79  [HIT]
  rready_stall                     :   1475  [HIT]
  rready_long_stall                :     77  [HIT]
  reg_bank_wr                      :    248  [HIT]
  reg_bank_rd                      :    252  [HIT]
  csr_wr                           :    167  [HIT]
  csr_rd                           :    171  [HIT]
  gpio_wr                          :    146  [HIT]
  gpio_rd                          :    155  [HIT]
  unmapped_wr                      :     96  [HIT]
  unmapped_rd                      :     73  [HIT]
  addr_valid_wr                    :    412  [HIT]
  addr_valid_rd                    :    461  [HIT]
  addr_unaligned_wr                :     50  [HIT]
  addr_unaligned_rd                :     60  [HIT]
  addr_periph_oob_wr               :     36  [HIT]
  addr_periph_oob_rd               :     57  [HIT]
  ro_write_attempt                 :     63  [HIT]
  bresp_okay                       :    412  [HIT]
  bresp_slverr                     :    149  [HIT]
  bresp_decerr                     :     96  [HIT]
  rresp_okay                       :    461  [HIT]
  rresp_slverr                     :    117  [HIT]
  rresp_decerr                     :     73  [HIT]
  wstrb_full_1111                  :    231  [HIT]
  wstrb_zero_0000                  :     69  [HIT]
  wstrb_lane0_0001                 :     62  [HIT]
  wstrb_lane1_0010                 :     68  [HIT]
  wstrb_lane2_0100                 :     43  [HIT]
  wstrb_lane3_1000                 :     64  [HIT]
  wstrb_partial_multi              :    120  [HIT]
  reset_idle                       :      1  [HIT]
  reset_active_wr                  :      3  [HIT]
  reset_active_rd                  :      1  [HIT]
  gpio_all_in                      :    898  [HIT]
  gpio_all_out                     :    888  [HIT]
  gpio_mixed_dir                   :   3975  [HIT]
  gpio_dir_change                  :     25  [HIT]
  csr_threshold_prog               :     34  [HIT]
  csr_oneshot_complete             :     11  [HIT]
  csr_autoreload_multi             :     34  [HIT]
  csr_irq_assert                   :      8  [HIT]
  csr_irq_masked                   :      6  [HIT]
  csr_w1c_clear                    :     14  [HIT]
  csr_soft_rst                     :      5  [HIT]
  csr_match_sat_0xFF               :      2  [HIT]
-------------------------------------------------------------
Coverage Bins Hit: 52 / 52 (0 missed)
=============================================================
==================== VERIFICATION SUMMARY ====================
  Seed                   : 0x20261215 (539365909)
  Total Clock Cycles     : 5931
  Checked Write Txns     : 657 (random=600)
  Checked Read Txns      : 651 (random=600)
  Protocol Violations    : 0
  Scoreboard Mismatches  : 0 (missing=0, unexpected=0)
  Missed Coverage Bins   : 0
  Directed Stress Errors : 0
STATUS: ALL RANDOMIZED & STRESS TESTS PASSED (0 errors).
==============================================================
tb/tb_axi4_lite_soc_rand_stress.v:869: $finish called at 59305000 (1ps)
```

