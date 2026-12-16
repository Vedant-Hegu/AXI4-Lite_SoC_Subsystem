# Recommended Future Optimization Tasks

Prioritized engineering improvements identified during the RTL quality, synthesis, timing-readiness, and FPGA portability audit (none required for current functional correctness):

| Priority | Target Module(s) | Recommended Task | Expected Engineering Benefit |
| :---: | :--- | :--- | :--- |
| **P1** | `axi4_lite_soc_top` / `axi4_lite_slave_if` | Add a compile-time parameter (e.g. `FORWARD_PROT = 0`) or consume `reg_wr_prot`/`reg_rd_prot` for privileged CSR access control. | Eliminates `6` unused flip-flops in hierarchical synthesis (matching the `606` flattened FF count) or utilizes AXI protection bits cleanly. |
| **P1** | `fpga_top` (new board wrapper) | Add a 2-FF reset synchronizer for `aresetn`, 2-FF synchronizers for `gpio_in`, and top-level `IOBUF` / PLL wrapper. | Prevents reset-release metastability and async pin metastability when targeting physical FPGA hardware. |
| **P2** | `ctrl_status_regs` | Pipeline or register `match_event` / pre-compute `threshold_q` decrement or equality compare (`count_q == threshold_q` with safe clamp on write) instead of 32-bit `>=` feeding next-cycle counter mux. | Shortens the 32-bit carry-chain + mux combinational path for higher target `Fmax`. |
| **P2** | `axi4_lite_soc_top` / `axi4_lite_slave_if` | Optionally register peripheral read return (`rd_data`) or split `rd_resp`/`rd_data` muxing if scaling to many peripherals. | Breaks the `reg_rd_addr -> addr_decoder -> peripheral -> resp_router -> s_axi_rdata` combinational chain at the cost of +1 read latency cycle. |
| **P2** | `axi4_lite_slave_if` | Support back-to-back pipelined `AW`/`W`/`AR` acceptance (accepting next request on `b_hs` / `r_hs` or 2-deep skid buffers). | Improves peak throughput from 1 txn / 3 cycles toward 1 txn / cycle. |
| **P3** | `addr_decoder` / `resp_router` | Parameterize base/mask address tables and replace linear `resp_router` OR-chain with a balanced binary tree for `NUM_SLOTS > 4`. | Makes slot count truly parameterizable and scales combinational depth at $O(\log N)$. |
| **P3** | `ctrl_status_regs` | Parameterize reserved-bit zero padding in `ctrl_rd_val` / `status_rd_val` using `DATA_WIDTH`. | Enables clean reuse when `DATA_WIDTH = 64` without truncation/width mismatch. |
| **P3** | Verification | Port assertions to SVA / SymbiYosys (`sby` + `z3`) when formal tools are available, and run FPGA vendor synthesis/STA (`.xdc`/Vivado or `nextpnr`). | Adds formal proof of AXI handshake invariants and real device timing closure evidence. |
