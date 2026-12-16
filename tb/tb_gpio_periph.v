// ============================================================================
// Testbench   : tb_gpio_periph
// Description : Self-checking testbench for gpio_periph.
//               Tests async active-low reset defaults, RW & RO permissions,
//               WSTRB byte-lane writes on GPIO_OUT/GPIO_OE/SCRATCH, direction
//               and loopback pin behavior, unaligned/out-of-range SLVERR,
//               simultaneous read+write, and mid-operation async reset.
// ============================================================================

`timescale 1ns / 1ps

module tb_gpio_periph;

    localparam ADDR_WIDTH = 8;
    localparam DATA_WIDTH = 32;
    localparam STRB_WIDTH = 4;

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;

    localparam [7:0] ADDR_GPIO_OUT = 8'h00;
    localparam [7:0] ADDR_GPIO_OE  = 8'h04;
    localparam [7:0] ADDR_GPIO_IN  = 8'h08;
    localparam [7:0] ADDR_SCRATCH  = 8'h0C;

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

    reg  [DATA_WIDTH-1:0] ext_pin_drive;
    wire [DATA_WIDTH-1:0] gpio_in;
    wire [DATA_WIDTH-1:0] gpio_out;
    wire [DATA_WIDTH-1:0] gpio_oe;

    // External bidirectional pad model: output bits loop back, input bits come from ext_pin_drive
    assign gpio_in = (gpio_oe & gpio_out) | (~gpio_oe & ext_pin_drive);

    integer err_count;
    integer test_num;

    // ------------------------------------------------------------------------
    // DUT Instantiation
    // ------------------------------------------------------------------------
    gpio_periph #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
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
        .gpio_in (gpio_in),
        .gpio_out(gpio_out),
        .gpio_oe (gpio_oe)
    );

    initial aclk = 1'b0;
    always #5 aclk = ~aclk;

    initial begin
        #20000;
        $display("[FATAL] Simulation timeout!");
        $finish;
    end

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

    task write_gpio;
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

    task read_gpio;
        input [7:0]  addr;
        input [31:0] exp_data;
        input [1:0]  exp_resp;
        input [8*64-1:0] msg;
        begin
            rd_en   <= 1'b1;
            rd_addr <= addr;
            @(posedge aclk);
            check_1 (rd_ready, 1'b1, "rd_ready asserted");
            check_2 (rd_resp, exp_resp, "read resp");
            check_32(rd_data, exp_data, msg);
            rd_en   <= 1'b0;
            @(posedge aclk);
        end
    endtask

    initial begin
        $dumpfile("sim/tb_gpio_periph.vcd");
        $dumpvars(0, tb_gpio_periph);

        err_count     = 0;
        test_num      = 0;
        aresetn       = 1'b0;
        wr_en         = 1'b0;
        wr_addr       = 8'h00;
        wr_data       = 32'd0;
        wr_strb       = 4'h0;
        rd_en         = 1'b0;
        rd_addr       = 8'h00;
        ext_pin_drive = 32'h0000_0000;

        // --------------------------------------------------------------------
        // Test 1: Reset Defaults
        // --------------------------------------------------------------------
        test_num = 1;
        $display("[TEST %0d] Reset defaults", test_num);
        repeat (3) @(posedge aclk);
        check_32(gpio_out, 32'h0000_0000, "gpio_out reset to 0");
        check_32(gpio_oe,  32'h0000_0000, "gpio_oe reset to 0 (safe input mode)");
        aresetn <= 1'b1;
        @(posedge aclk);
        read_gpio(ADDR_GPIO_OUT, 32'h0000_0000, RESP_OKAY, "GPIO_OUT reset read");
        read_gpio(ADDR_GPIO_OE,  32'h0000_0000, RESP_OKAY, "GPIO_OE reset read");
        read_gpio(ADDR_GPIO_IN,  32'h0000_0000, RESP_OKAY, "GPIO_IN reset read");
        read_gpio(ADDR_SCRATCH,  32'h0000_0000, RESP_OKAY, "SCRATCH reset read");

        // --------------------------------------------------------------------
        // Test 2: Direction Control, Output Loopback, & External Input Capture
        // --------------------------------------------------------------------
        test_num = 2;
        $display("[TEST %0d] Direction control, output, and input sampling", test_num);
        // With OE=0, all pins are inputs reflecting ext_pin_drive after 2-FF sync
        ext_pin_drive <= 32'hCAFE_1234;
        @(posedge aclk); // Edge 1: gpio_in_meta captures 0xCAFE_1234; gpio_in_sync still 0
        read_gpio(ADDR_GPIO_IN, 32'h0000_0000, RESP_OKAY, "GPIO_IN holds prior value after 1 clock (stage 1 only)");
        // Edge 2 inside preceding read_gpio promoted 0xCAFE_1234 into gpio_in_sync
        read_gpio(ADDR_GPIO_IN, 32'hCAFE_1234, RESP_OKAY, "GPIO_IN captures ext pins after 2-FF sync");

        // Pre-load GPIO_OUT before enabling OE on lower 16 bits
        write_gpio(ADDR_GPIO_OUT, 32'h55AA_ABCD, 4'b1111, RESP_OKAY);
        check_32(gpio_out, 32'h55AA_ABCD, "gpio_out port reflects GPIO_OUT");
        check_32(gpio_oe,  32'h0000_0000, "gpio_oe still 0");

        // Enable outputs on bits [15:0] only (byte lanes 1:0)
        // Edge 1 occurs during write_gpio's trailing cycle; Edge 2 below syncs gpio_in_sync
        write_gpio(ADDR_GPIO_OE, 32'h0000_FFFF, 4'b1111, RESP_OKAY);
        check_32(gpio_oe, 32'h0000_FFFF, "gpio_oe port updated");
        @(posedge aclk);
        // Low 16 bits come from gpio_out (0xABCD), high 16 bits come from ext_pin_drive (0xCAFE)
        read_gpio(ADDR_GPIO_IN, 32'hCAFE_ABCD, RESP_OKAY, "Mixed direction pad loopback");

        // --------------------------------------------------------------------
        // Test 3: WSTRB Partial-Byte & Zero-Byte Writes
        // --------------------------------------------------------------------
        test_num = 3;
        $display("[TEST %0d] WSTRB byte-lane writes across RW registers", test_num);
        write_gpio(ADDR_GPIO_OUT, 32'h1122_3344, 4'b1010, RESP_OKAY); // Bytes 3 & 1
        check_32  (gpio_out,      32'h11AA_33CD, "GPIO_OUT partial WSTRB 1010");
        read_gpio (ADDR_GPIO_OUT, 32'h11AA_33CD, RESP_OKAY, "GPIO_OUT readback");

        write_gpio(ADDR_GPIO_OE,  32'hFF00_0000, 4'b1000, RESP_OKAY); // Enable byte 3 outputs too
        check_32  (gpio_oe,       32'hFF00_FFFF, "GPIO_OE partial WSTRB 1000");

        write_gpio(ADDR_SCRATCH,  32'hDEAD_BEEF, 4'b1111, RESP_OKAY);
        write_gpio(ADDR_SCRATCH,  32'h0011_2233, 4'b0101, RESP_OKAY); // Bytes 2 & 0
        read_gpio (ADDR_SCRATCH,  32'hDE11_BE33, RESP_OKAY, "SCRATCH partial WSTRB 0101");
        write_gpio(ADDR_SCRATCH,  32'hFFFF_FFFF, 4'b0000, RESP_OKAY); // Zero-byte no-op
        read_gpio (ADDR_SCRATCH,  32'hDE11_BE33, RESP_OKAY, "SCRATCH zero WSTRB no-op");

        // --------------------------------------------------------------------
        // Test 4: RO Protection (GPIO_IN) & Invalid / Unaligned Addresses
        // --------------------------------------------------------------------
        test_num = 4;
        $display("[TEST %0d] RO protection & invalid/unaligned SLVERR", test_num);
        write_gpio(ADDR_GPIO_IN, 32'h0000_0000, 4'b1111, RESP_SLVERR);
        read_gpio (ADDR_GPIO_IN, 32'h11FE_33CD, RESP_OKAY, "GPIO_IN uncorrupted after RO write");

        write_gpio(8'h10, 32'hBAD0_0010, 4'b1111, RESP_SLVERR);
        write_gpio(8'hFC, 32'hBAD0_00FC, 4'b0000, RESP_SLVERR);
        write_gpio(8'h01, 32'hBAD0_0001, 4'b1111, RESP_SLVERR);
        write_gpio(8'h0E, 32'hBAD0_000E, 4'b1111, RESP_SLVERR);
        read_gpio (8'h10, 32'h0000_0000, RESP_SLVERR, "Out-of-range read 0x10");
        read_gpio (8'hFF, 32'h0000_0000, RESP_SLVERR, "Unaligned read 0xFF");

        // --------------------------------------------------------------------
        // Test 5: Simultaneous Read & Write
        // --------------------------------------------------------------------
        test_num = 5;
        $display("[TEST %0d] Simultaneous read and write", test_num);
        wr_en   <= 1'b1;
        wr_addr <= ADDR_SCRATCH;
        wr_data <= 32'h1234_5678;
        wr_strb <= 4'b1111;
        rd_en   <= 1'b1;
        rd_addr <= ADDR_SCRATCH;
        @(posedge aclk);
        check_2 (wr_resp, RESP_OKAY,    "Simul write resp");
        check_2 (rd_resp, RESP_OKAY,    "Simul read resp");
        check_32(rd_data, 32'hDE11_BE33,"Simul same-reg read gets pre-write value");
        wr_en <= 1'b0;
        rd_en <= 1'b0;
        @(posedge aclk);
        read_gpio(ADDR_SCRATCH, 32'h1234_5678, RESP_OKAY, "Post-simul updated SCRATCH");

        // --------------------------------------------------------------------
        // Test 6: Asynchronous Active-Low Reset Recovery
        // --------------------------------------------------------------------
        test_num = 6;
        $display("[TEST %0d] Asynchronous active-low reset recovery", test_num);
        #2;
        aresetn = 1'b0;
        #1;
        check_32(gpio_out, 32'h0000_0000, "gpio_out clears immediately on async reset");
        check_32(gpio_oe,  32'h0000_0000, "gpio_oe clears immediately on async reset");
        @(posedge aclk);
        aresetn <= 1'b1;
        @(posedge aclk);
        read_gpio(ADDR_GPIO_OUT, 32'h0000_0000, RESP_OKAY, "GPIO_OUT post-reset");
        read_gpio(ADDR_GPIO_OE,  32'h0000_0000, RESP_OKAY, "GPIO_OE post-reset");
        read_gpio(ADDR_SCRATCH,  32'h0000_0000, RESP_OKAY, "SCRATCH post-reset");

        // --------------------------------------------------------------------
        // Test 7: 2-Stage Synchronizer Latency, Between-Edge Transitions & X/Z Safety
        // --------------------------------------------------------------------
        test_num = 7;
        $display("[TEST %0d] 2-FF synchronizer timing, between-edge changes, and X/Z checks", test_num);
        write_gpio(ADDR_GPIO_OE,  32'h0000_0000, 4'b1111, RESP_OKAY);
        write_gpio(ADDR_GPIO_OUT, 32'hA1B2_C3D4, 4'b1111, RESP_OKAY);
        ext_pin_drive <= 32'h0000_0000;
        repeat (2) @(posedge aclk);
        read_gpio(ADDR_GPIO_IN, 32'h0000_0000, RESP_OKAY, "Sync baseline 0x0000_0000");

        // Transition all 32 bits between clock edges (2ns after negedge)
        @(negedge aclk);
        #2;
        ext_pin_drive = 32'hFFFF_FFFF;
        rd_en   = 1'b1;
        rd_addr = ADDR_GPIO_IN;
        #1;
        check_32(rd_data, 32'h0000_0000, "No combinational bypass from raw gpio_in");

        @(posedge aclk); // Edge 1: gpio_in_meta captures 0xFFFF_FFFF
        #1;
        check_32(rd_data, 32'h0000_0000, "Still 0 after 1 clock (meta stage only)");

        @(posedge aclk); // Edge 2: gpio_in_sync captures 0xFFFF_FFFF
        #1;
        check_32(rd_data, 32'hFFFF_FFFF, "Updated after 2 clocks (sync stage)");
        check_1 (^rd_data === 1'bx, 1'b0, "No X/Z on GPIO_IN after 2-FF sync");
        rd_en <= 1'b0;
        @(posedge aclk);

        // Multi-bit simultaneous 0->1 and 1->0 transition between edges
        @(negedge aclk);
        #2;
        ext_pin_drive = 32'hA55A_3C96;
        repeat (2) @(posedge aclk);
        read_gpio(ADDR_GPIO_IN,  32'hA55A_3C96, RESP_OKAY, "Multi-bit toggle synced after 2 clocks");
        check_32 (gpio_out,      32'hA1B2_C3D4,            "gpio_out preserved across input sync");
        check_32 (gpio_oe,       32'h0000_0000,            "gpio_oe preserved across input sync");

        // Reset assertion and post-reset 2-cycle re-acquisition with non-zero input
        #2;
        aresetn = 1'b0;
        #1;
        rd_en   = 1'b1;
        rd_addr = ADDR_GPIO_IN;
        #1;
        check_32(rd_data, 32'h0000_0000, "GPIO_IN resets async to 0");
        check_1 (^rd_data === 1'bx, 1'b0, "No X/Z during reset");
        @(negedge aclk);
        aresetn = 1'b1;
        @(posedge aclk); // Post-reset Edge 1: meta captures 0xA55A_3C96; sync captures 0
        #1;
        check_32(rd_data, 32'h0000_0000, "Post-reset edge 1 holds 0 cleanly (no X/Z)");
        check_1 (^rd_data === 1'bx, 1'b0, "No X/Z after reset release");
        @(posedge aclk); // Post-reset Edge 2: sync captures 0xA55A_3C96
        #1;
        check_32(rd_data, 32'hA55A_3C96, "Post-reset edge 2 reflects input");
        rd_en <= 1'b0;
        @(posedge aclk);

        if (err_count == 0) begin
            $display("============================================================");
            $display("ALL TESTS PASSED (tb_gpio_periph): 0 errors across 7 tests.");
            $display("============================================================");
        end else begin
            $display("============================================================");
            $display("TESTS FAILED (tb_gpio_periph): %0d error(s).", err_count);
            $display("============================================================");
        end
        $finish;
    end

endmodule
