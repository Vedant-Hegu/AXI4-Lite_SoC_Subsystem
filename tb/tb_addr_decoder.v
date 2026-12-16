// ============================================================================
// Testbench   : tb_addr_decoder
// Description : Self-checking testbench for addr_decoder.
//               Tests idle suppression (en=0), all mapped regions and exact
//               boundary addresses, local offset generation, unaligned mapped
//               addresses, unmapped/upper-bit invalid addresses, and
//               simultaneous independent read/write combinations.
// ============================================================================

`timescale 1ns / 1ps

module tb_addr_decoder;

    localparam ADDR_WIDTH   = 32;
    localparam OFFSET_WIDTH = 8;
    localparam NUM_SLOTS    = 3;

    reg                     wr_en;
    reg  [ADDR_WIDTH-1:0]   wr_addr;
    wire [NUM_SLOTS-1:0]    periph_wr_en;
    wire [OFFSET_WIDTH-1:0] periph_wr_addr;
    wire                    wr_decerr;

    reg                     rd_en;
    reg  [ADDR_WIDTH-1:0]   rd_addr;
    wire [NUM_SLOTS-1:0]    periph_rd_en;
    wire [OFFSET_WIDTH-1:0] periph_rd_addr;
    wire                    rd_decerr;

    integer err_count;
    integer test_num;

    // ------------------------------------------------------------------------
    // DUT Instantiation
    // ------------------------------------------------------------------------
    addr_decoder #(
        .ADDR_WIDTH  (ADDR_WIDTH),
        .OFFSET_WIDTH(OFFSET_WIDTH),
        .NUM_SLOTS   (NUM_SLOTS)
    ) dut (
        .wr_en         (wr_en),
        .wr_addr       (wr_addr),
        .periph_wr_en  (periph_wr_en),
        .periph_wr_addr(periph_wr_addr),
        .wr_decerr     (wr_decerr),
        .rd_en         (rd_en),
        .rd_addr       (rd_addr),
        .periph_rd_en  (periph_rd_en),
        .periph_rd_addr(periph_rd_addr),
        .rd_decerr     (rd_decerr)
    );

    // ------------------------------------------------------------------------
    // Assertion Helpers
    // ------------------------------------------------------------------------
    task check_decode;
        input                  t_wr_en;
        input [31:0]           t_wr_addr;
        input [2:0]            exp_wr_sel;
        input [7:0]            exp_wr_off;
        input                  exp_wr_decerr;
        input                  t_rd_en;
        input [31:0]           t_rd_addr;
        input [2:0]            exp_rd_sel;
        input [7:0]            exp_rd_off;
        input                  exp_rd_decerr;
        input [8*64-1:0]       msg;
        begin
            wr_en   = t_wr_en;
            wr_addr = t_wr_addr;
            rd_en   = t_rd_en;
            rd_addr = t_rd_addr;
            #1;
            if (periph_wr_en !== exp_wr_sel) begin
                $display("[FAIL] %0s | periph_wr_en=%b exp=%b (wr_addr=0x%08h)",
                         msg, periph_wr_en, exp_wr_sel, t_wr_addr);
                err_count = err_count + 1;
            end
            if (periph_wr_addr !== exp_wr_off) begin
                $display("[FAIL] %0s | periph_wr_addr=0x%02h exp=0x%02h",
                         msg, periph_wr_addr, exp_wr_off);
                err_count = err_count + 1;
            end
            if (wr_decerr !== exp_wr_decerr) begin
                $display("[FAIL] %0s | wr_decerr=%b exp=%b (wr_addr=0x%08h)",
                         msg, wr_decerr, exp_wr_decerr, t_wr_addr);
                err_count = err_count + 1;
            end
            if (periph_rd_en !== exp_rd_sel) begin
                $display("[FAIL] %0s | periph_rd_en=%b exp=%b (rd_addr=0x%08h)",
                         msg, periph_rd_en, exp_rd_sel, t_rd_addr);
                err_count = err_count + 1;
            end
            if (periph_rd_addr !== exp_rd_off) begin
                $display("[FAIL] %0s | periph_rd_addr=0x%02h exp=0x%02h",
                         msg, periph_rd_addr, exp_rd_off);
                err_count = err_count + 1;
            end
            if (rd_decerr !== exp_rd_decerr) begin
                $display("[FAIL] %0s | rd_decerr=%b exp=%b (rd_addr=0x%08h)",
                         msg, rd_decerr, exp_rd_decerr, t_rd_addr);
                err_count = err_count + 1;
            end
            // Ensure mutual exclusion: at most one bit set in periph enables
            if ((periph_wr_en & (periph_wr_en - 3'd1)) !== 3'b000) begin
                $display("[FAIL] %0s | periph_wr_en not one-hot: %b", msg, periph_wr_en);
                err_count = err_count + 1;
            end
            if ((periph_rd_en & (periph_rd_en - 3'd1)) !== 3'b000) begin
                $display("[FAIL] %0s | periph_rd_en not one-hot: %b", msg, periph_rd_en);
                err_count = err_count + 1;
            end
            #9;
        end
    endtask

    initial begin
        $dumpfile("sim/tb_addr_decoder.vcd");
        $dumpvars(0, tb_addr_decoder);

        err_count = 0;
        test_num  = 0;
        wr_en     = 1'b0;
        wr_addr   = 32'd0;
        rd_en     = 1'b0;
        rd_addr   = 32'd0;

        // --------------------------------------------------------------------
        // Test 1: Idle Suppression (en=0 prevents peripheral writes/decerr)
        // --------------------------------------------------------------------
        test_num = 1;
        $display("[TEST %0d] Idle suppression when wr_en=0 / rd_en=0", test_num);
        check_decode(1'b0, 32'h0000_0000, 3'b000, 8'h00, 1'b0,
                     1'b0, 32'h0000_0104, 3'b000, 8'h04, 1'b0, "Idle valid addrs");
        check_decode(1'b0, 32'h0000_0300, 3'b000, 8'h00, 1'b0,
                     1'b0, 32'hFFFF_FFFC, 3'b000, 8'hFC, 1'b0, "Idle unmapped addrs");

        // --------------------------------------------------------------------
        // Test 2: Boundary Addresses Across All 4 Regions
        // --------------------------------------------------------------------
        test_num = 2;
        $display("[TEST %0d] Boundary addresses across Slot 0, 1, 2, Unmapped", test_num);
        // Slot 0 boundaries: 0x0000_0000 .. 0x0000_00FF
        check_decode(1'b1, 32'h0000_0000, 3'b001, 8'h00, 1'b0,
                     1'b1, 32'h0000_00FF, 3'b001, 8'hFF, 1'b0, "Slot 0 start/end");
        // Slot 1 boundaries: 0x0000_0100 .. 0x0000_01FF
        check_decode(1'b1, 32'h0000_0100, 3'b010, 8'h00, 1'b0,
                     1'b1, 32'h0000_01FF, 3'b010, 8'hFF, 1'b0, "Slot 1 start/end");
        // Slot 2 boundaries: 0x0000_0200 .. 0x0000_02FF
        check_decode(1'b1, 32'h0000_0200, 3'b100, 8'h00, 1'b0,
                     1'b1, 32'h0000_02FF, 3'b100, 8'hFF, 1'b0, "Slot 2 start/end");
        // First unmapped address 0x0000_0300 and top of 32-bit space 0xFFFF_FFFF
        check_decode(1'b1, 32'h0000_0300, 3'b000, 8'h00, 1'b1,
                     1'b1, 32'hFFFF_FFFF, 3'b000, 8'hFF, 1'b1, "Unmapped start/top");

        // --------------------------------------------------------------------
        // Test 3: Unaligned Mapped & Unmapped Addresses
        // --------------------------------------------------------------------
        test_num = 3;
        $display("[TEST %0d] Unaligned mapped & unmapped addresses", test_num);
        check_decode(1'b1, 32'h0000_0001, 3'b001, 8'h01, 1'b0,
                     1'b1, 32'h0000_0102, 3'b010, 8'h02, 1'b0, "Unaligned in Slot 0/1");
        check_decode(1'b1, 32'h0000_0203, 3'b100, 8'h03, 1'b0,
                     1'b1, 32'h0000_0301, 3'b000, 8'h01, 1'b1, "Unaligned Slot 2 vs Unmapped");

        // --------------------------------------------------------------------
        // Test 4: Invalid Upper-Bit Alias Addresses (Full 32-bit Tag Check)
        // --------------------------------------------------------------------
        test_num = 4;
        $display("[TEST %0d] Invalid upper-bit alias addresses", test_num);
        check_decode(1'b1, 32'h0001_0000, 3'b000, 8'h00, 1'b1,
                     1'b1, 32'h8000_0104, 3'b000, 8'h04, 1'b1, "Upper-bit aliases Slot 0/1");
        check_decode(1'b1, 32'hFFFF_0208, 3'b000, 8'h08, 1'b1,
                     1'b1, 32'h0000_0400, 3'b000, 8'h00, 1'b1, "Upper-bit alias Slot 2 & 0x400");

        // --------------------------------------------------------------------
        // Test 5: Independent Simultaneous Read & Write Routing
        // --------------------------------------------------------------------
        test_num = 5;
        $display("[TEST %0d] Independent simultaneous read and write routing", test_num);
        // Valid write to Slot 2 while read hits unmapped hole
        check_decode(1'b1, 32'h0000_020C, 3'b100, 8'h0C, 1'b0,
                     1'b1, 32'h0000_1000, 3'b000, 8'h00, 1'b1, "Valid wr + unmapped rd");
        // Unmapped write while valid read hits Slot 0
        check_decode(1'b1, 32'hDEAD_0000, 3'b000, 8'h00, 1'b1,
                     1'b1, 32'h0000_001C, 3'b001, 8'h1C, 1'b0, "Unmapped wr + valid rd");
        // Write only to Slot 1 while read idle
        check_decode(1'b1, 32'h0000_0108, 3'b010, 8'h08, 1'b0,
                     1'b0, 32'h0000_0300, 3'b000, 8'h00, 1'b0, "Active wr + idle rd");

        if (err_count == 0) begin
            $display("============================================================");
            $display("ALL TESTS PASSED (tb_addr_decoder): 0 errors across 5 tests.");
            $display("============================================================");
        end else begin
            $display("============================================================");
            $display("TESTS FAILED (tb_addr_decoder): %0d error(s).", err_count);
            $display("============================================================");
        end
        $finish;
    end

endmodule
