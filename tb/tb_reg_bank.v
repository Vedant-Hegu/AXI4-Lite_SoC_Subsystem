// ============================================================================
// Testbench   : tb_reg_bank
// Description : Self-checking unit testbench for reg_bank.
//               Verifies reset values, all 8 registers R/W, single/multi-byte
//               and zero WSTRB patterns, wr_en gating, unaligned & out-of-range
//               SLVERR handling, simultaneous read/write (diff & same addr),
//               and mid-operation reset recovery.
// ============================================================================

`timescale 1ns / 1ps

module tb_reg_bank;

    localparam ADDR_WIDTH = 8;
    localparam DATA_WIDTH = 32;
    localparam STRB_WIDTH = 4;
    localparam NUM_REGS   = 8;

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;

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

    integer err_count;
    integer test_num;
    integer i;

    reg [DATA_WIDTH-1:0] expected_regs [0:NUM_REGS-1];

    // ------------------------------------------------------------------------
    // DUT Instantiation
    // ------------------------------------------------------------------------
    reg_bank #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .NUM_REGS  (NUM_REGS),
        .RESET_VAL (32'h0000_0000)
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
        .rd_resp (rd_resp)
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
        #20000;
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

    task write_reg;
        input [ADDR_WIDTH-1:0] addr;
        input [DATA_WIDTH-1:0] data;
        input [STRB_WIDTH-1:0] strb;
        input [1:0]            exp_resp;
        begin
            wr_en   <= 1'b1;
            wr_addr <= addr;
            wr_data <= data;
            wr_strb <= strb;
            @(posedge aclk);
            check_1(wr_ready, 1'b1, "wr_ready asserted");
            check_2(wr_resp, exp_resp, "write response");
            wr_en   <= 1'b0;
            @(posedge aclk);
        end
    endtask

    task read_reg;
        input [ADDR_WIDTH-1:0] addr;
        input [DATA_WIDTH-1:0] exp_data;
        input [1:0]            exp_resp;
        begin
            rd_en   <= 1'b1;
            rd_addr <= addr;
            @(posedge aclk);
            check_1(rd_ready, 1'b1, "rd_ready asserted");
            check_2(rd_resp, exp_resp, "read response");
            check_32(rd_data, exp_data, "read data");
            rd_en   <= 1'b0;
            @(posedge aclk);
            check_32(rd_data, 32'h0000_0000, "rd_data gated to 0 when rd_en=0");
        end
    endtask

    task verify_all_regs;
        integer k;
        begin
            for (k = 0; k < NUM_REGS; k = k + 1) begin
                read_reg(k * 4, expected_regs[k], RESP_OKAY);
            end
        end
    endtask

    // ------------------------------------------------------------------------
    // Main Directed & Edge-Case Test Sequence
    // ------------------------------------------------------------------------
    initial begin
        $dumpfile("sim/tb_reg_bank.vcd");
        $dumpvars(0, tb_reg_bank);

        err_count = 0;
        test_num  = 0;
        aresetn   = 1'b0;
        wr_en     = 1'b0;
        wr_addr   = 8'h00;
        wr_data   = 32'h0000_0000;
        wr_strb   = 4'h0;
        rd_en     = 1'b0;
        rd_addr   = 8'h00;

        for (i = 0; i < NUM_REGS; i = i + 1) begin
            expected_regs[i] = 32'h0000_0000;
        end

        // --------------------------------------------------------------------
        // Test 1: Reset Initialization
        // --------------------------------------------------------------------
        test_num = 1;
        $display("[TEST %0d] Reset default values across all 8 registers", test_num);
        repeat (3) @(posedge aclk);
        aresetn <= 1'b1;
        @(posedge aclk);
        verify_all_regs();

        // --------------------------------------------------------------------
        // Test 2: Full-Word Write/Read Across All 8 Registers (WSTRB=4'b1111)
        // --------------------------------------------------------------------
        test_num = 2;
        $display("[TEST %0d] Full-word write/read across all 8 registers", test_num);
        for (i = 0; i < NUM_REGS; i = i + 1) begin
            expected_regs[i] = 32'hA500_0010 + (i * 32'h0101_1101);
            write_reg(i * 4, expected_regs[i], 4'b1111, RESP_OKAY);
        end
        verify_all_regs();

        // --------------------------------------------------------------------
        // Test 3: Single-Byte Write Strobes (0001, 0010, 0100, 1000)
        // --------------------------------------------------------------------
        test_num = 3;
        $display("[TEST %0d] Single-byte WSTRB lanes", test_num);
        write_reg(8'h00, 32'h1122_3344, 4'b1111, RESP_OKAY);
        expected_regs[0] = 32'h1122_3344;

        write_reg(8'h00, 32'hAABB_CCDD, 4'b0001, RESP_OKAY); // Byte 0 only
        expected_regs[0] = 32'h1122_33DD;
        read_reg(8'h00, expected_regs[0], RESP_OKAY);

        write_reg(8'h00, 32'hAAEE_BBCC, 4'b0010, RESP_OKAY); // Byte 1 only
        expected_regs[0] = 32'h1122_BBDD;
        read_reg(8'h00, expected_regs[0], RESP_OKAY);

        write_reg(8'h00, 32'h5566_7788, 4'b0100, RESP_OKAY); // Byte 2 only
        expected_regs[0] = 32'h1166_BBDD;
        read_reg(8'h00, expected_regs[0], RESP_OKAY);

        write_reg(8'h00, 32'h99AA_BBCC, 4'b1000, RESP_OKAY); // Byte 3 only
        expected_regs[0] = 32'h9966_BBDD;
        read_reg(8'h00, expected_regs[0], RESP_OKAY);

        // --------------------------------------------------------------------
        // Test 4: Multi-Byte, Alternating, and Zero WSTRB
        // --------------------------------------------------------------------
        test_num = 4;
        $display("[TEST %0d] Multi-byte, alternating, and zero WSTRB", test_num);
        write_reg(8'h04, 32'h0000_0000, 4'b1111, RESP_OKAY);
        write_reg(8'h04, 32'hCAFE_BABE, 4'b0011, RESP_OKAY); // Lower halfword
        expected_regs[1] = 32'h0000_BABE;
        read_reg(8'h04, expected_regs[1], RESP_OKAY);

        write_reg(8'h04, 32'hDEAD_BEEF, 4'b1100, RESP_OKAY); // Upper halfword
        expected_regs[1] = 32'hDEAD_BABE;
        read_reg(8'h04, expected_regs[1], RESP_OKAY);

        write_reg(8'h04, 32'h1234_5678, 4'b1010, RESP_OKAY); // Bytes 3 and 1
        expected_regs[1] = 32'h12AD_56BE;
        read_reg(8'h04, expected_regs[1], RESP_OKAY);

        write_reg(8'h04, 32'h9ABC_DEF0, 4'b0101, RESP_OKAY); // Bytes 2 and 0
        expected_regs[1] = 32'h12BC_56F0;
        read_reg(8'h04, expected_regs[1], RESP_OKAY);

        // WSTRB = 4'b0000: valid OKAY no-op write
        write_reg(8'h04, 32'hFFFF_FFFF, 4'b0000, RESP_OKAY);
        read_reg(8'h04, expected_regs[1], RESP_OKAY);

        // --------------------------------------------------------------------
        // Test 5: wr_en = 0 Gating Protection
        // --------------------------------------------------------------------
        test_num = 5;
        $display("[TEST %0d] wr_en=0 protection", test_num);
        wr_en   <= 1'b0;
        wr_addr <= 8'h08;
        wr_data <= 32'hFFFF_FFFF;
        wr_strb <= 4'b1111;
        repeat (3) @(posedge aclk);
        read_reg(8'h08, expected_regs[2], RESP_OKAY);

        // --------------------------------------------------------------------
        // Test 6: Unaligned Address Errors -> SLVERR
        // --------------------------------------------------------------------
        test_num = 6;
        $display("[TEST %0d] Unaligned address SLVERR handling", test_num);
        write_reg(8'h01, 32'hBAD0_0001, 4'b1111, RESP_SLVERR);
        write_reg(8'h02, 32'hBAD0_0002, 4'b1111, RESP_SLVERR);
        write_reg(8'h03, 32'hBAD0_0003, 4'b1111, RESP_SLVERR);
        write_reg(8'h1D, 32'hBAD0_001D, 4'b1111, RESP_SLVERR);
        read_reg (8'h01, 32'h0000_0000, RESP_SLVERR);
        read_reg (8'h02, 32'h0000_0000, RESP_SLVERR);
        read_reg (8'h1F, 32'h0000_0000, RESP_SLVERR);
        verify_all_regs();

        // --------------------------------------------------------------------
        // Test 7: Out-of-Range Offset Errors -> SLVERR
        // --------------------------------------------------------------------
        test_num = 7;
        $display("[TEST %0d] Out-of-range offset SLVERR handling", test_num);
        write_reg(8'h20, 32'hBAD0_0020, 4'b1111, RESP_SLVERR);
        write_reg(8'h24, 32'hBAD0_0024, 4'b0000, RESP_SLVERR); // Even WSTRB=0 must SLVERR
        write_reg(8'h80, 32'hBAD0_0080, 4'b1111, RESP_SLVERR);
        write_reg(8'hFC, 32'hBAD0_00FC, 4'b1111, RESP_SLVERR);
        read_reg (8'h20, 32'h0000_0000, RESP_SLVERR);
        read_reg (8'h40, 32'h0000_0000, RESP_SLVERR);
        read_reg (8'hFC, 32'h0000_0000, RESP_SLVERR);
        verify_all_regs();

        // --------------------------------------------------------------------
        // Test 8: Simultaneous Read & Write (Different & Same Register)
        // --------------------------------------------------------------------
        test_num = 8;
        $display("[TEST %0d] Simultaneous read and write", test_num);
        // 8a: Different registers (write reg3 @ 0x0C, read reg4 @ 0x10)
        wr_en   <= 1'b1;
        wr_addr <= 8'h0C;
        wr_data <= 32'h1357_9BDF;
        wr_strb <= 4'b1111;
        rd_en   <= 1'b1;
        rd_addr <= 8'h10;
        @(posedge aclk);
        check_2 (wr_resp, RESP_OKAY,        "Simul diff-reg write resp");
        check_2 (rd_resp, RESP_OKAY,        "Simul diff-reg read resp");
        check_32(rd_data, expected_regs[4], "Simul diff-reg read data");
        expected_regs[3] = 32'h1357_9BDF;
        wr_en <= 1'b0;
        rd_en <= 1'b0;
        @(posedge aclk);

        // 8b: Same register (write reg3 @ 0x0C, read reg3 @ 0x0C simultaneously)
        //     Read returns pre-write value (0x1357_9BDF) on this edge; new value visible next cycle.
        wr_en   <= 1'b1;
        wr_addr <= 8'h0C;
        wr_data <= 32'h2468_ACE0;
        wr_strb <= 4'b1111;
        rd_en   <= 1'b1;
        rd_addr <= 8'h0C;
        @(posedge aclk);
        check_2 (wr_resp, RESP_OKAY,     "Simul same-reg write resp");
        check_2 (rd_resp, RESP_OKAY,     "Simul same-reg read resp");
        check_32(rd_data, 32'h1357_9BDF, "Simul same-reg read returns pre-write value");
        expected_regs[3] = 32'h2468_ACE0;
        wr_en <= 1'b0;
        rd_en <= 1'b0;
        @(posedge aclk);
        read_reg(8'h0C, expected_regs[3], RESP_OKAY);

        // --------------------------------------------------------------------
        // Test 9: Mid-Operation Reset Recovery
        // --------------------------------------------------------------------
        test_num = 9;
        $display("[TEST %0d] Mid-operation reset recovery", test_num);
        aresetn <= 1'b0;
        wr_en   <= 1'b1;
        wr_addr <= 8'h1C;
        wr_data <= 32'hDEAD_BEEF;
        wr_strb <= 4'b1111;
        repeat (2) @(posedge aclk);
        wr_en   <= 1'b0;
        aresetn <= 1'b1;
        @(posedge aclk);
        for (i = 0; i < NUM_REGS; i = i + 1) begin
            expected_regs[i] = 32'h0000_0000;
        end
        verify_all_regs();

        // --------------------------------------------------------------------
        // Summary
        // --------------------------------------------------------------------
        if (err_count == 0) begin
            $display("============================================================");
            $display("ALL TESTS PASSED (tb_reg_bank): 0 errors across 9 tests.");
            $display("============================================================");
        end else begin
            $display("============================================================");
            $display("TESTS FAILED (tb_reg_bank): %0d error(s).", err_count);
            $display("============================================================");
        end
        $finish;
    end

endmodule
