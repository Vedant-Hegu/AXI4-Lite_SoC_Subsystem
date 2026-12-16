// ============================================================================
// Testbench   : tb_resp_router
// Description : Self-checking testbench for resp_router.
//               Tests idle behavior, all 3 peripheral slots with OKAY/SLVERR,
//               wait-state ready=0 propagation without unselected cross-talk,
//               DECERR + FAULT_DATA on unmapped accesses, and simultaneous
//               independent read/write routing combinations.
// ============================================================================

`timescale 1ns / 1ps

module tb_resp_router;

    localparam NUM_SLOTS  = 3;
    localparam DATA_WIDTH = 32;

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;
    localparam [1:0] RESP_DECERR = 2'b11;

    reg  [NUM_SLOTS-1:0]            wr_sel;
    reg                             wr_decerr;
    reg  [NUM_SLOTS-1:0]            periph_wr_ready;
    reg  [NUM_SLOTS*2-1:0]          periph_wr_resp;
    wire                            reg_wr_ready;
    wire [1:0]                      reg_wr_resp;

    reg  [NUM_SLOTS-1:0]            rd_sel;
    reg                             rd_decerr;
    reg  [NUM_SLOTS-1:0]            periph_rd_ready;
    reg  [NUM_SLOTS*DATA_WIDTH-1:0] periph_rd_data;
    reg  [NUM_SLOTS*2-1:0]          periph_rd_resp;
    wire                            reg_rd_ready;
    wire [DATA_WIDTH-1:0]           reg_rd_data;
    wire [1:0]                      reg_rd_resp;

    integer err_count;
    integer test_num;

    resp_router #(
        .NUM_SLOTS (NUM_SLOTS),
        .DATA_WIDTH(DATA_WIDTH),
        .FAULT_DATA(32'hDEAD_BEEF)
    ) dut (
        .wr_sel         (wr_sel),
        .wr_decerr      (wr_decerr),
        .periph_wr_ready(periph_wr_ready),
        .periph_wr_resp (periph_wr_resp),
        .reg_wr_ready   (reg_wr_ready),
        .reg_wr_resp    (reg_wr_resp),
        .rd_sel         (rd_sel),
        .rd_decerr      (rd_decerr),
        .periph_rd_ready(periph_rd_ready),
        .periph_rd_data (periph_rd_data),
        .periph_rd_resp (periph_rd_resp),
        .reg_rd_ready   (reg_rd_ready),
        .reg_rd_data    (reg_rd_data),
        .reg_rd_resp    (reg_rd_resp)
    );

    task check_route;
        input                  exp_wr_rdy;
        input [1:0]            exp_wr_rsp;
        input                  exp_rd_rdy;
        input [31:0]           exp_rd_dat;
        input [1:0]            exp_rd_rsp;
        input [8*64-1:0]       msg;
        begin
            #1;
            if (reg_wr_ready !== exp_wr_rdy || reg_wr_resp !== exp_wr_rsp) begin
                $display("[FAIL] %0s | WR got ready=%b resp=%b, exp ready=%b resp=%b",
                         msg, reg_wr_ready, reg_wr_resp, exp_wr_rdy, exp_wr_rsp);
                err_count = err_count + 1;
            end
            if (reg_rd_ready !== exp_rd_rdy || reg_rd_data !== exp_rd_dat ||
                reg_rd_resp !== exp_rd_rsp) begin
                $display("[FAIL] %0s | RD got ready=%b data=0x%08h resp=%b, exp ready=%b data=0x%08h resp=%b",
                         msg, reg_rd_ready, reg_rd_data, reg_rd_resp,
                         exp_rd_rdy, exp_rd_dat, exp_rd_rsp);
                err_count = err_count + 1;
            end
            #9;
        end
    endtask

    initial begin
        $dumpfile("sim/tb_resp_router.vcd");
        $dumpvars(0, tb_resp_router);

        err_count       = 0;
        test_num        = 0;
        wr_sel          = 3'b000;
        wr_decerr       = 1'b0;
        periph_wr_ready = 3'b111;
        periph_wr_resp  = {RESP_OKAY, RESP_OKAY, RESP_OKAY};
        rd_sel          = 3'b000;
        rd_decerr       = 1'b0;
        periph_rd_ready = 3'b111;
        periph_rd_data  = {32'h2222_2222, 32'h1111_1111, 32'h0000_AAAA};
        periph_rd_resp  = {RESP_OKAY, RESP_OKAY, RESP_OKAY};

        // --------------------------------------------------------------------
        // Test 1: Idle State (No Slot Selected, No DECERR)
        // --------------------------------------------------------------------
        test_num = 1;
        $display("[TEST %0d] Idle state routing", test_num);
        periph_wr_resp = {RESP_SLVERR, RESP_SLVERR, RESP_SLVERR};
        periph_rd_resp = {RESP_SLVERR, RESP_SLVERR, RESP_SLVERR};
        check_route(1'b0, RESP_OKAY, 1'b0, 32'h0000_0000, RESP_OKAY, "Idle masks all peripherals");

        // --------------------------------------------------------------------
        // Test 2: Valid Routing for Each Peripheral Slot (OKAY & SLVERR)
        // --------------------------------------------------------------------
        test_num = 2;
        $display("[TEST %0d] Individual slot routing (OKAY & SLVERR)", test_num);
        // Slot 0 OKAY
        periph_wr_resp = {RESP_SLVERR, RESP_SLVERR, RESP_OKAY};
        periph_rd_resp = {RESP_SLVERR, RESP_SLVERR, RESP_OKAY};
        wr_sel = 3'b001; rd_sel = 3'b001;
        check_route(1'b1, RESP_OKAY, 1'b1, 32'h0000_AAAA, RESP_OKAY, "Slot 0 OKAY");

        // Slot 1 SLVERR
        periph_wr_resp = {RESP_OKAY, RESP_SLVERR, RESP_OKAY};
        periph_rd_resp = {RESP_OKAY, RESP_SLVERR, RESP_OKAY};
        wr_sel = 3'b010; rd_sel = 3'b010;
        check_route(1'b1, RESP_SLVERR, 1'b1, 32'h1111_1111, RESP_SLVERR, "Slot 1 SLVERR");

        // Slot 2 OKAY
        periph_wr_resp = {RESP_OKAY, RESP_SLVERR, RESP_SLVERR};
        periph_rd_resp = {RESP_OKAY, RESP_SLVERR, RESP_SLVERR};
        wr_sel = 3'b100; rd_sel = 3'b100;
        check_route(1'b1, RESP_OKAY, 1'b1, 32'h2222_2222, RESP_OKAY, "Slot 2 OKAY");

        // --------------------------------------------------------------------
        // Test 3: Selected Slot Wait-State (ready=0) Isolation
        // --------------------------------------------------------------------
        test_num = 3;
        $display("[TEST %0d] Wait-state ready=0 propagation", test_num);
        periph_wr_ready = 3'b101; // Slot 1 busy, Slots 0 & 2 ready
        periph_rd_ready = 3'b011; // Slot 2 busy, Slots 0 & 1 ready
        wr_sel = 3'b010;
        rd_sel = 3'b100;
        check_route(1'b0, RESP_SLVERR, 1'b0, 32'h2222_2222, RESP_OKAY, "Wait-state propagated");
        periph_wr_ready = 3'b111;
        periph_rd_ready = 3'b111;
        check_route(1'b1, RESP_SLVERR, 1'b1, 32'h2222_2222, RESP_OKAY, "Wait-state released");

        // --------------------------------------------------------------------
        // Test 4: Unmapped Address DECERR & FAULT_DATA
        // --------------------------------------------------------------------
        test_num = 4;
        $display("[TEST %0d] Unmapped address DECERR injection", test_num);
        wr_sel = 3'b000; wr_decerr = 1'b1;
        rd_sel = 3'b000; rd_decerr = 1'b1;
        check_route(1'b1, RESP_DECERR, 1'b1, 32'hDEAD_BEEF, RESP_DECERR, "Both channels DECERR");

        // --------------------------------------------------------------------
        // Test 5: Simultaneous Independent Read & Write Across Different Slots
        // --------------------------------------------------------------------
        test_num = 5;
        $display("[TEST %0d] Simultaneous independent read & write routing", test_num);
        periph_wr_resp = {RESP_OKAY, RESP_SLVERR, RESP_OKAY};
        periph_rd_resp = {RESP_SLVERR, RESP_OKAY, RESP_OKAY};
        // Write to Slot 0 (OKAY) while Read from Slot 1 (OKAY)
        wr_sel = 3'b001; wr_decerr = 1'b0;
        rd_sel = 3'b010; rd_decerr = 1'b0;
        check_route(1'b1, RESP_OKAY, 1'b1, 32'h1111_1111, RESP_OKAY, "Simul Slot0 wr + Slot1 rd");

        // Write unmapped (DECERR) while Read from Slot 2 (SLVERR)
        wr_sel = 3'b000; wr_decerr = 1'b1;
        rd_sel = 3'b100; rd_decerr = 1'b0;
        check_route(1'b1, RESP_DECERR, 1'b1, 32'h2222_2222, RESP_SLVERR, "Simul DECERR wr + Slot2 SLVERR rd");

        // Write Slot 1 (SLVERR) while Read unmapped (DECERR)
        wr_sel = 3'b010; wr_decerr = 1'b0;
        rd_sel = 3'b000; rd_decerr = 1'b1;
        check_route(1'b1, RESP_SLVERR, 1'b1, 32'hDEAD_BEEF, RESP_DECERR, "Simul Slot1 SLVERR wr + DECERR rd");

        if (err_count == 0) begin
            $display("============================================================");
            $display("ALL TESTS PASSED (tb_resp_router): 0 errors across 5 tests.");
            $display("============================================================");
        end else begin
            $display("============================================================");
            $display("TESTS FAILED (tb_resp_router): %0d error(s).", err_count);
            $display("============================================================");
        end
        $finish;
    end

endmodule
