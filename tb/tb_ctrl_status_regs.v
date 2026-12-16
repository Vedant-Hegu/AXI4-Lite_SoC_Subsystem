// ============================================================================
// Testbench   : tb_ctrl_status_regs
// Description : Self-checking testbench for ctrl_status_regs.
//               Tests reset defaults, RW/RO/W1C register semantics, WSTRB
//               byte-lane writes, SLVERR on RO writes and invalid/unaligned
//               offsets, one-shot & auto-reload counting, IRQ masking,
//               same-cycle hardware-set vs W1C-clear priority, SOFT_RST,
//               THRESHOLD=0, MATCH_COUNT saturation at 0xFF, and async reset.
// ============================================================================

`timescale 1ns / 1ps

module tb_ctrl_status_regs;

    localparam ADDR_WIDTH = 8;
    localparam DATA_WIDTH = 32;
    localparam STRB_WIDTH = 4;

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;

    localparam [7:0] ADDR_CTRL      = 8'h00;
    localparam [7:0] ADDR_STATUS    = 8'h04;
    localparam [7:0] ADDR_THRESHOLD = 8'h08;
    localparam [7:0] ADDR_COUNT     = 8'h0C;
    localparam [7:0] ADDR_PERIPH_ID = 8'h10;

    reg                   aclk;
    reg                   aresetn;

    reg                   wr_en;
    wire                  wr_ready;
    reg  [ADDR_WIDTH-1:0] wr_addr;
    reg  [DATA_WIDTH-1:0] wr_data;
    reg  [STRB_WIDTH-1:0] wr_strb;
    wire [1:0]            wr_resp;

    reg                   rd_en;
    wire                  rd_ready;
    reg  [ADDR_WIDTH-1:0] rd_addr;
    wire [DATA_WIDTH-1:0] rd_data;
    wire [1:0]            rd_resp;

    wire                  irq_out;

    integer err_count;
    integer test_num;
    reg [31:0] rval;
    reg [31:0] prev_cnt;

    // ------------------------------------------------------------------------
    // DUT Instantiation
    // ------------------------------------------------------------------------
    ctrl_status_regs #(
        .ADDR_WIDTH   (ADDR_WIDTH),
        .DATA_WIDTH   (DATA_WIDTH),
        .THRESHOLD_RST(32'h0000_000F),
        .PERIPH_ID_VAL(32'hA410_0100)
    ) dut (
        .aclk    (aclk),
        .aresetn (aresetn),
        .wr_en   (wr_en),
        .wr_ready(wr_ready),
        .wr_addr (wr_addr),
        .wr_data (wr_data),
        .wr_strb (wr_strb),
        .wr_resp (wr_resp),
        .rd_en   (rd_en),
        .rd_ready(rd_ready),
        .rd_addr (rd_addr),
        .rd_data (rd_data),
        .rd_resp (rd_resp),
        .irq_out (irq_out)
    );

    // ------------------------------------------------------------------------
    // Clock Generator (100 MHz)
    // ------------------------------------------------------------------------
    initial aclk = 1'b0;
    always #5 aclk = ~aclk;

    // ------------------------------------------------------------------------
    // Global Timeout Guard
    // ------------------------------------------------------------------------
    initial begin
        #50000;
        $display("[FATAL] Simulation timeout!");
        $finish;
    end

    // ------------------------------------------------------------------------
    // Helper Tasks
    // ------------------------------------------------------------------------
    task check_32;
        input [31:0] got;
        input [31:0] exp;
        input [8*64-1:0] msg;
        begin
            if (got !== exp) begin
                $display("[FAIL] t=%0t %0s | got=0x%08h exp=0x%08h", $time, msg, got, exp);
                err_count = err_count + 1;
            end
        end
    endtask

    task check_2;
        input [1:0] got;
        input [1:0] exp;
        input [8*64-1:0] msg;
        begin
            if (got !== exp) begin
                $display("[FAIL] t=%0t %0s | got=%b exp=%b", $time, msg, got, exp);
                err_count = err_count + 1;
            end
        end
    endtask

    task check_1;
        input got;
        input exp;
        input [8*64-1:0] msg;
        begin
            if (got !== exp) begin
                $display("[FAIL] t=%0t %0s | got=%b exp=%b", $time, msg, got, exp);
                err_count = err_count + 1;
            end
        end
    endtask

    task write_csr;
        input [7:0]  addr;
        input [31:0] data;
        input [3:0]  strb;
        input [1:0]  exp_resp;
        begin
            wr_en   <= 1'b1;
            wr_addr <= addr;
            wr_data <= data;
            wr_strb <= strb;
            @(posedge aclk);
            check_1(wr_ready, 1'b1, "wr_ready asserted");
            check_2(wr_resp, exp_resp, "write resp");
            wr_en   <= 1'b0;
            @(posedge aclk);
        end
    endtask

    task read_csr;
        input  [7:0]  addr;
        output [31:0] data_out;
        input  [1:0]  exp_resp;
        begin
            rd_en   <= 1'b1;
            rd_addr <= addr;
            @(posedge aclk);
            check_1(rd_ready, 1'b1, "rd_ready asserted");
            check_2(rd_resp, exp_resp, "read resp");
            data_out = rd_data;
            rd_en   <= 1'b0;
            @(posedge aclk);
        end
    endtask

    task read_check_csr;
        input [7:0]  addr;
        input [31:0] exp_data;
        input [1:0]  exp_resp;
        input [8*64-1:0] msg;
        reg [31:0] tmp;
        begin
            read_csr(addr, tmp, exp_resp);
            check_32(tmp, exp_data, msg);
        end
    endtask

    // ------------------------------------------------------------------------
    // Main Test Sequence
    // ------------------------------------------------------------------------
    initial begin
        $dumpfile("sim/tb_ctrl_status_regs.vcd");
        $dumpvars(0, tb_ctrl_status_regs);

        err_count = 0;
        test_num  = 0;
        aresetn   = 1'b0;
        wr_en     = 1'b0;
        wr_addr   = 8'h00;
        wr_data   = 32'h0000_0000;
        wr_strb   = 4'h0;
        rd_en     = 1'b0;
        rd_addr   = 8'h00;

        // --------------------------------------------------------------------
        // Test 1: Reset Defaults
        // --------------------------------------------------------------------
        test_num = 1;
        $display("[TEST %0d] Reset defaults", test_num);
        repeat (3) @(posedge aclk);
        check_1(irq_out, 1'b0, "irq_out low during reset");
        aresetn <= 1'b1;
        @(posedge aclk);
        read_check_csr(ADDR_CTRL,      32'h0000_0000, RESP_OKAY, "CTRL reset");
        read_check_csr(ADDR_STATUS,    32'h0000_0000, RESP_OKAY, "STATUS reset");
        read_check_csr(ADDR_THRESHOLD, 32'h0000_000F, RESP_OKAY, "THRESHOLD reset");
        read_check_csr(ADDR_COUNT,     32'h0000_0000, RESP_OKAY, "COUNT reset");
        read_check_csr(ADDR_PERIPH_ID, 32'hA410_0100, RESP_OKAY, "PERIPH_ID reset");

        // --------------------------------------------------------------------
        // Test 2: RO Write Protection & Invalid / Unaligned Offsets
        // --------------------------------------------------------------------
        test_num = 2;
        $display("[TEST %0d] RO protection & invalid/unaligned SLVERR", test_num);
        write_csr(ADDR_COUNT,     32'h1234_5678, 4'b1111, RESP_SLVERR);
        write_csr(ADDR_PERIPH_ID, 32'hDEAD_BEEF, 4'b1111, RESP_SLVERR);
        write_csr(8'h14,          32'h0000_0001, 4'b1111, RESP_SLVERR);
        write_csr(8'hFC,          32'h0000_0001, 4'b0000, RESP_SLVERR);
        write_csr(8'h01,          32'h0000_0001, 4'b1111, RESP_SLVERR);
        write_csr(8'h0A,          32'h0000_0001, 4'b1111, RESP_SLVERR);
        read_check_csr(ADDR_COUNT,     32'h0000_0000, RESP_OKAY,   "COUNT unchanged after RO write");
        read_check_csr(ADDR_PERIPH_ID, 32'hA410_0100, RESP_OKAY,   "PERIPH_ID unchanged after RO write");
        read_check_csr(8'h14,          32'h0000_0000, RESP_SLVERR, "Unimplemented offset read");
        read_check_csr(8'h03,          32'h0000_0000, RESP_SLVERR, "Unaligned offset read");

        // --------------------------------------------------------------------
        // Test 3: RW Register WSTRB Byte-Writes & Reserved Field Protection
        // --------------------------------------------------------------------
        test_num = 3;
        $display("[TEST %0d] RW WSTRB byte writes & reserved bits", test_num);
        write_csr(ADDR_THRESHOLD, 32'h1122_3344, 4'b1111, RESP_OKAY);
        write_csr(ADDR_THRESHOLD, 32'hAABB_CCDD, 4'b0101, RESP_OKAY); // Bytes 2 & 0
        read_check_csr(ADDR_THRESHOLD, 32'h11BB_33DD, RESP_OKAY, "THRESHOLD partial WSTRB");
        write_csr(ADDR_THRESHOLD, 32'hFFFF_FFFF, 4'b0000, RESP_OKAY); // Zero WSTRB no-op
        read_check_csr(ADDR_THRESHOLD, 32'h11BB_33DD, RESP_OKAY, "THRESHOLD zero WSTRB");

        // Writing CTRL upper bytes (wr_strb=4'b1110) must NOT change CTRL[2:0]
        write_csr(ADDR_CTRL, 32'hFFFF_FFF7, 4'b1110, RESP_OKAY);
        read_check_csr(ADDR_CTRL, 32'h0000_0000, RESP_OKAY, "CTRL untouched when wr_strb[0]=0");

        // Writing reserved upper bits [31:4] with wr_strb=4'b1111 reads back 0
        write_csr(ADDR_CTRL, 32'hFFFF_FFF4, 4'b1111, RESP_OKAY); // IRQ_EN=1 only
        read_check_csr(ADDR_CTRL, 32'h0000_0004, RESP_OKAY, "CTRL reserved bits read 0");
        write_csr(ADDR_CTRL, 32'h0000_0000, 4'b0001, RESP_OKAY);

        // --------------------------------------------------------------------
        // Test 4: Counter Run, Pause, and One-Shot Match + IRQ Masking + W1C
        // --------------------------------------------------------------------
        test_num = 4;
        $display("[TEST %0d] Counter progression, pause, one-shot, IRQ mask, W1C", test_num);
        write_csr(ADDR_THRESHOLD, 32'd10, 4'b1111, RESP_OKAY);
        write_csr(ADDR_CTRL,      32'h0000_0001, 4'b0001, RESP_OKAY); // ENABLE=1, AUTO_RELOAD=0, IRQ_EN=0

        repeat (3) @(posedge aclk);
        read_csr(ADDR_STATUS, rval, RESP_OKAY);
        check_1(rval[0], 1'b1, "STATUS.RUNNING=1 while counting");
        read_csr(ADDR_COUNT, prev_cnt, RESP_OKAY);
        if (prev_cnt == 32'd0 || prev_cnt >= 32'd10) begin
            $display("[FAIL] Unexpected mid-run COUNT=%0d", prev_cnt);
            err_count = err_count + 1;
        end

        // Pause counter (ENABLE=0) and verify COUNT freezes
        write_csr(ADDR_CTRL, 32'h0000_0000, 4'b0001, RESP_OKAY);
        read_csr(ADDR_COUNT, prev_cnt, RESP_OKAY);
        repeat (4) @(posedge aclk);
        read_check_csr(ADDR_COUNT,  prev_cnt,      RESP_OKAY, "COUNT frozen when paused");
        read_check_csr(ADDR_STATUS, 32'h0000_0000, RESP_OKAY, "STATUS.RUNNING=0 when paused");

        // Resume one-shot and wait for overflow match (IRQ_EN=0 -> irq_out masked)
        write_csr(ADDR_CTRL, 32'h0000_0001, 4'b0001, RESP_OKAY);
        repeat (15) @(posedge aclk);
        check_1(irq_out, 1'b0, "irq_out masked when IRQ_EN=0");
        // Expect: RUNNING=0, OVF_STICKY=1, IRQ_PENDING=0, MATCH_COUNT=1 -> 0x0000_0102
        read_check_csr(ADDR_STATUS, 32'h0000_0102, RESP_OKAY, "STATUS after one-shot match");
        read_check_csr(ADDR_COUNT,  32'h0000_0000, RESP_OKAY, "COUNT wrapped to 0 on match");

        // Unmask IRQ_EN=1 while OVF_STICKY=1 -> irq_out asserts immediately
        write_csr(ADDR_CTRL, 32'h0000_0005, 4'b0001, RESP_OKAY);
        check_1(irq_out, 1'b1, "irq_out asserts when IRQ_EN set with OVF_STICKY=1");
        read_check_csr(ADDR_STATUS, 32'h0000_0106, RESP_OKAY, "STATUS.IRQ_PENDING=1");

        // Writing 0 to OVF_STICKY and writing RO bits must NOT clear OVF_STICKY or change MATCH_COUNT
        write_csr(ADDR_STATUS, 32'hFFFF_FF00, 4'b1111, RESP_OKAY);
        check_1(irq_out, 1'b1, "Writing 0 to W1C bit leaves OVF_STICKY=1");
        read_check_csr(ADDR_STATUS, 32'h0000_0106, RESP_OKAY, "STATUS RO bits protected");

        // Writing 1 to OVF_STICKY with wr_strb[0]=0 must NOT clear OVF_STICKY
        write_csr(ADDR_STATUS, 32'h0000_0002, 4'b1110, RESP_OKAY);
        check_1(irq_out, 1'b1, "W1C ignored when wr_strb[0]=0");

        // Proper W1C clear (data[1]=1, wr_strb[0]=1)
        write_csr(ADDR_STATUS, 32'h0000_0002, 4'b0001, RESP_OKAY);
        check_1(irq_out, 1'b0, "irq_out cleared after W1C");
        read_check_csr(ADDR_STATUS, 32'h0000_0100, RESP_OKAY, "STATUS after W1C clear");

        // Re-arm one-shot by toggling ENABLE 0 -> 1
        write_csr(ADDR_CTRL, 32'h0000_0004, 4'b0001, RESP_OKAY);
        write_csr(ADDR_CTRL, 32'h0000_0005, 4'b0001, RESP_OKAY);
        repeat (15) @(posedge aclk);
        check_1(irq_out, 1'b1, "Second one-shot irq_out");
        read_check_csr(ADDR_STATUS, 32'h0000_0206, RESP_OKAY, "MATCH_COUNT incremented to 2");
        write_csr(ADDR_STATUS, 32'h0000_0002, 4'b0001, RESP_OKAY);

        // --------------------------------------------------------------------
        // Test 5: Auto-Reload Mode & Same-Cycle Hardware-Set vs W1C Priority
        // --------------------------------------------------------------------
        test_num = 5;
        $display("[TEST %0d] Auto-reload & same-cycle HW-set vs W1C priority", test_num);
        write_csr(ADDR_CTRL,      32'h0000_0000, 4'b0001, RESP_OKAY);
        write_csr(ADDR_THRESHOLD, 32'd3,         4'b1111, RESP_OKAY);
        // Issue SOFT_RST=1 alongside ENABLE=1, AUTO_RELOAD=1, IRQ_EN=1 (0xF)
        write_csr(ADDR_CTRL,      32'h0000_000F, 4'b0001, RESP_OKAY);
        // Verify SOFT_RST reads back 0
        read_check_csr(ADDR_CTRL, 32'h0000_0007, RESP_OKAY, "SOFT_RST self-clears to 0");

        // Wait until first auto-reload match occurs (OVF_STICKY=1)
        while (!irq_out) @(posedge aclk);

        // Align to count_q == 2 so on the NEXT posedge count_q == 3 (match_event=1)
        // AND w1c_ovf_clear=1 occur simultaneously!
        while (dut.count_q !== 32'd2) @(posedge aclk);
        wr_en   <= 1'b1;
        wr_addr <= ADDR_STATUS;
        wr_data <= 32'h0000_0002;
        wr_strb <= 4'b0001;
        @(posedge aclk); // Now count_q == 3 (match_event=1) and wr_en=1 (w1c_ovf_clear=1)
        check_1(dut.match_event,   1'b1, "match_event=1 on collision edge");
        check_1(dut.w1c_ovf_clear, 1'b1, "w1c_ovf_clear=1 on collision edge");
        wr_en   <= 1'b0;
        @(posedge aclk);
        check_1(irq_out, 1'b1, "HW match_event beats simultaneous W1C clear");

        // Now clear W1C on a non-match cycle (when count_q != 3)
        while (dut.count_q !== 32'd0) @(posedge aclk);
        wr_en   <= 1'b1;
        wr_addr <= ADDR_STATUS;
        wr_data <= 32'h0000_0002;
        wr_strb <= 4'b0001;
        @(posedge aclk); // count_q == 1 (match_event=0) and w1c_ovf_clear=1
        check_1(dut.match_event,   1'b0, "match_event=0 on non-match W1C edge");
        check_1(dut.w1c_ovf_clear, 1'b1, "w1c_ovf_clear=1 on non-match W1C edge");
        wr_en   <= 1'b0;
        @(posedge aclk);
        check_1(dut.ovf_sticky_q, 1'b0, "W1C clears OVF_STICKY on non-match cycle");

        // --------------------------------------------------------------------
        // Test 6: SOFT_RST Mid-Count & THRESHOLD=0 Edge Case
        // --------------------------------------------------------------------
        test_num = 6;
        $display("[TEST %0d] SOFT_RST mid-count & THRESHOLD=0", test_num);
        write_csr(ADDR_THRESHOLD, 32'd100,       4'b1111, RESP_OKAY);
        write_csr(ADDR_CTRL,      32'h0000_000B, 4'b0001, RESP_OKAY); // ENABLE=1, AUTO_RELOAD=1, IRQ_EN=0, SOFT_RST=1
        repeat (5) @(posedge aclk);
        // Soft reset while counting
        write_csr(ADDR_CTRL,      32'h0000_0008, 4'b0001, RESP_OKAY); // ENABLE=0, SOFT_RST=1
        read_check_csr(ADDR_COUNT, 32'h0000_0000, RESP_OKAY, "COUNT=0 immediately after SOFT_RST");

        // THRESHOLD=0 one-shot
        write_csr(ADDR_STATUS,    32'h0000_0002, 4'b0001, RESP_OKAY); // Clear sticky
        write_csr(ADDR_THRESHOLD, 32'd0,         4'b1111, RESP_OKAY);
        write_csr(ADDR_CTRL,      32'h0000_0005, 4'b0001, RESP_OKAY); // ENABLE=1, AUTO_RELOAD=0, IRQ_EN=1
        repeat (3) @(posedge aclk);
        check_1(irq_out, 1'b1, "THRESHOLD=0 triggers 1-cycle one-shot IRQ");
        read_csr(ADDR_STATUS, rval, RESP_OKAY);
        check_1(rval[0], 1'b0, "THRESHOLD=0 one-shot stops cleanly");
        check_1(rval[1], 1'b1, "THRESHOLD=0 sets OVF_STICKY");

        // --------------------------------------------------------------------
        // Test 7: MATCH_COUNT Saturation at 0xFF (255)
        // --------------------------------------------------------------------
        test_num = 7;
        $display("[TEST %0d] MATCH_COUNT saturation at 0xFF", test_num);
        write_csr(ADDR_CTRL, 32'h0000_0007, 4'b0001, RESP_OKAY); // ENABLE=1, AUTO_RELOAD=1, IRQ_EN=1, THRESHOLD=0
        repeat (270) @(posedge aclk);
        write_csr(ADDR_CTRL, 32'h0000_0004, 4'b0001, RESP_OKAY); // Stop
        read_csr(ADDR_STATUS, rval, RESP_OKAY);
        check_32({24'd0, rval[15:8]}, 32'h0000_00FF, "MATCH_COUNT saturated at 0xFF");

        // --------------------------------------------------------------------
        // Test 8: Asynchronous Active-Low Reset Mid-Operation
        // --------------------------------------------------------------------
        test_num = 8;
        $display("[TEST %0d] Asynchronous active-low reset recovery", test_num);
        #2; // Assert reset asynchronously between clock edges
        aresetn = 1'b0;
        #1;
        check_1(irq_out, 1'b0, "irq_out clears immediately on async reset");
        @(posedge aclk);
        aresetn <= 1'b1;
        @(posedge aclk);
        read_check_csr(ADDR_CTRL,      32'h0000_0000, RESP_OKAY, "CTRL post-async-reset");
        read_check_csr(ADDR_STATUS,    32'h0000_0000, RESP_OKAY, "STATUS post-async-reset");
        read_check_csr(ADDR_THRESHOLD, 32'h0000_000F, RESP_OKAY, "THRESHOLD post-async-reset");
        read_check_csr(ADDR_COUNT,     32'h0000_0000, RESP_OKAY, "COUNT post-async-reset");

        // --------------------------------------------------------------------
        // Summary
        // --------------------------------------------------------------------
        if (err_count == 0) begin
            $display("============================================================");
            $display("ALL TESTS PASSED (tb_ctrl_status_regs): 0 errors across 8 tests.");
            $display("============================================================");
        end else begin
            $display("============================================================");
            $display("TESTS FAILED (tb_ctrl_status_regs): %0d error(s).", err_count);
            $display("============================================================");
        end
        $finish;
    end

endmodule
