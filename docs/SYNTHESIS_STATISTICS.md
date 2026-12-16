# Module-Wise Yosys Synthesis Statistics

**Tool**: Yosys `0.66` (`git sha1 7f8fdfd8d7bc08c749a2a969388d3425d4f369d5`)  
**Logs**: [synth/synth.log](../synth/synth.log) (hierarchical SoC) and [synth/module_stats.log](../synth/module_stats.log) (standalone modules).

---

## 1. Pre-Synthesis vs. Post-Synthesis Cell Counts (Standalone Modules)

Each module was elaborated standalone (`read_verilog; hierarchy -check; proc; opt; check; stat`) and synthesized (`synth -top <mod>; check; stat`):

| Module | Pre-Synth RTLIL Cells | Post-Synth Generic Cells | Flip-Flops | Combinational Cells | Latch / Check Problems |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `axi4_lite_slave_if` | `73` | `187` | `151` (`146 $_DFFE_PN0P_`, `5 $_DFF_PN0_`) | `36` | `0` / `0` |
| `reg_bank` | `92` | `572` *(standalone)* / `573` *(SoC)* | `256` (`256 $_DFFE_PN0P_`) | `316` *(standalone)* / `317` *(SoC)* | `0` / `0` |
| `ctrl_status_regs` | `77` | `566` *(standalone)* / `562` *(SoC)* | `77` (`73 $_DFFE_PN0P_`, `4 $_DFFE_PN1P_`) | `489` *(standalone)* / `485` *(SoC)* | `0` / `0` |
| `addr_decoder` | `20` | `64` | `0` | `64` | `0` / `0` |
| `gpio_periph` | `53` | `425` | `128` (`96 $_DFFE_PN0P_`, `32 $_DFF_PN0_`) | `297` | `0` / `0` |
| `resp_router` | `30` | `228` | `0` | `228` | `0` / `0` |

*(Minor differences between standalone and `$paramod` SoC counts for `reg_bank` and `ctrl_status_regs` arise from parameter specialization and ABC gate-mapping heuristics.)*

---

## 2. Complete SoC Hierarchical vs. Flattened Synthesis (`axi4_lite_soc_top`)

| Synthesis Mode | Total Cells | Flip-Flops | Combinational Cells | `check` Problems |
| :--- | :---: | :---: | :---: | :---: |
| **Hierarchical Pre-Synth** (`proc; opt`) | `345` (`6` submodules) | `74` byte/word `$adff`/`$adffe` cells (`612` bits) | `271` RTLIL ops | `0` |
| **Hierarchical Post-Synth** (`synth -top axi4_lite_soc_top`) | `2039` | **`612`** (`571 $_DFFE_PN0P_`, `4 $_DFFE_PN1P_`, `37 $_DFF_PN0_`) | `1427` (`224 $_MUX_`, `1203` logic gates) | `0` |
| **Flattened Post-Synth** (`synth -flatten -top axi4_lite_soc_top`) | `2212` *(incl. `6 $scopeinfo`)* | **`606`** (`563 $_DFFE_PN0P_`, `4 $_DFFE_PN1P_`, `39 $_DFF_PN0_`) | `1600` logic gates | `0` |

### Why Flattening Reduces Flip-Flops (`612 -> 606`)
When synthesized hierarchically, Yosys preserves `axi4_lite_slave_if`'s output ports `reg_wr_prot[2:0]` and `reg_rd_prot[2:0]`. When flattened (`synth -flatten`), Yosys detects that `reg_wr_prot` and `reg_rd_prot` have no downstream consumers in `axi4_lite_soc_top` and sweeps away those `6` flip-flops (`612 - 6 = 606`).

---

## 3. Exact Breakdown of the `612` Flip-Flops (Hierarchical Build)

1. **`reg_bank` — `256` FFs (`41.8%`)**:
   - `8` × 32-bit `gen_reg[0..7].reg_q` (`256 $_DFFE_PN0P_`). Largest contributor by flip-flop count and second-largest by total cell count (`573`).
2. **`axi4_lite_slave_if` — `151` FFs (`24.7%`)**:
   - **Write path (`79` FFs)**: `reg_wr_addr` (32) + `reg_wr_data` (32) + `reg_wr_strb` (4) + `reg_wr_prot` (3) + `s_axi_bresp` (2) + `s_axi_bvalid` (1) + `s_axi_awready` (1) + `s_axi_wready` (1) + `aw_captured` (1) + `w_captured` (1) + `reg_wr_en` (1).
   - **Read path (`72` FFs)**: `reg_rd_addr` (32) + `reg_rd_prot` (3) + `s_axi_rdata` (32) + `s_axi_rresp` (2) + `s_axi_rvalid` (1) + `s_axi_arready` (1) + `reg_rd_en` (1).
3. **`gpio_periph` — `128` FFs (`20.9%`)**:
   - `gpio_out_q` (32) + `gpio_oe_q` (32) + `scratch_q` (32) = `96 $_DFFE_PN0P_`.
   - `gpio_in_q` (32) = `32 $_DFF_PN0_`.
4. **`ctrl_status_regs` — `77` FFs (`12.6%`)**:
   - `threshold_q` (32: `4 $_DFFE_PN1P_` for reset `4'hF` + `28 $_DFFE_PN0P_`) + `count_q` (32) + `match_count_q` (8) + `ctrl_enable_q` (1) + `ctrl_auto_reload_q` (1) + `ctrl_irq_en_q` (1) + `ovf_sticky_q` (1) + `one_shot_done_q` (1).
5. **`addr_decoder` and `resp_router` — `0` FFs (`0%`)**: Purely combinational fabric logic.

### Largest Modules Ranking
- **By Flip-Flops**: `reg_bank` (`256`) > `axi4_lite_slave_if` (`151`) > `gpio_periph` (`128`) > `ctrl_status_regs` (`77`).
- **By Total Post-Synth Cells**: `reg_bank` (`573`) > `ctrl_status_regs` (`562`) > `gpio_periph` (`425`) > `resp_router` (`228`) > `axi4_lite_slave_if` (`187`) > `addr_decoder` (`64`).
