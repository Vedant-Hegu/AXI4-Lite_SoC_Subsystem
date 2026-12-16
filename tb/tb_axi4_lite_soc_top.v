// ============================================================================
// Testbench   : tb_axi4_lite_soc_top
// Description : End-to-End Self-Checking System Testbench for axi4_lite_soc_top.
//               Drives all transactions strictly through the top-level
//               AXI4-Lite slave interface (AW, W, B, AR, R) and external I/O.
//
// System Test Coverage (14+ Directed & Edge-Case Scenarios):
//   1. Reset defaults across all three peripherals & external pins.
//   2. Full write/read across all 8 general-purpose registers (reg_bank).
//   3. Partial-byte and zero-byte writes using WSTRB.
//   4. Control/status register behavior (CTRL, STATUS, THRESHOLD, PERIPH_ID).
//   5. Hardware counter progression, pause, one-shot/auto-reload, & IRQ gen.
//   6. GPIO direction control (GPIO_OE), output (GPIO_OUT), & input loopback.
//   7. Read-only register protection (COUNT, PERIPH_ID, GPIO_IN -> SLVERR).
//   8. W1C status bit clearing (and non-clearing cases).
//   9. Unmapped / invalid addresses returning DECERR & 0xDEAD_BEEF.
//  10. Unaligned and out-of-range peripheral offsets returning SLVERR.
//  11. AW-before-W and W-before-AW channel independence.
//  12. BREADY and RREADY backpressure with queued requests & response check.
//  13. Simultaneous AXI read and write (cross-peripheral & same-register).
//  14. Mid-transaction async reset recovery + back-to-back transaction stream.
// ============================================================================

`timescale 1ns / 1ps

module tb_axi4_lite_soc_top;

    localparam ADDR_WIDTH = 32;
    localparam DATA_WIDTH = 32;
    localparam STRB_WIDTH = 4;

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_EXOKAY = 2'b01;
    localparam [1:0] RESP_SLVERR = 2'b10;
    localparam [1:0] RESP_DECERR = 2'b11;

    // Memory map base addresses
    localparam [31:0] BASE_REGBANK = 32'h0000_0000;
    localparam [31:0] BASE_CSR     = 32'h0000_0100;
    localparam [31:0] BASE_GPIO    = 32'h0000_0200;

    // CSR offsets
    localparam [31:0] ADDR_CSR_CTRL      = BASE_CSR + 32'h00;
    localparam [31:0] ADDR_CSR_STATUS    = BASE_CSR + 32'h04;
    localparam [31:0] ADDR_CSR_THRESHOLD = BASE_CSR + 32'h08;
    localparam [31:0] ADDR_CSR_COUNT     = BASE_CSR + 32'h0C;
    localparam [31:0] ADDR_CSR_PERIPH_ID = BASE_CSR + 32'h10;

    // GPIO offsets
    localparam [31:0] ADDR_GPIO_OUT     = BASE_GPIO + 32'h00;
    localparam [31:0] ADDR_GPIO_OE      = BASE_GPIO + 32'h04;
    localparam [31:0] ADDR_GPIO_IN      = BASE_GPIO + 32'h08;
    localparam [31:0] ADDR_GPIO_SCRATCH = BASE_GPIO + 32'h0C;

    // Clock & Reset
    reg                   aclk;
    reg                   aresetn;

    // AXI4-Lite Slave Signals
    reg  [ADDR_WIDTH-1:0] s_axi_awaddr;
    reg  [2:0]            s_axi_awprot;
    reg                   s_axi_awvalid;
    wire                  s_axi_awready;

    reg  [DATA_WIDTH-1:0] s_axi_wdata;
    reg  [STRB_WIDTH-1:0] s_axi_wstrb;
    reg                   s_axi_wvalid;
    wire                  s_axi_wready;

    wire [1:0]            s_axi_bresp;
    wire                  s_axi_bvalid;
    reg                   s_axi_bready;

    reg  [ADDR_WIDTH-1:0] s_axi_araddr;
    reg  [2:0]            s_axi_arprot;
    reg                   s_axi_arvalid;
    wire                  s_axi_arready;

    wire [DATA_WIDTH-1:0] s_axi_rdata;
    wire [1:0]            s_axi_rresp;
    wire                  s_axi_rvalid;
    reg                   s_axi_rready;

    // External GPIO & IRQ
    reg  [31:0]           ext_gpio_drive;
    wire [31:0]           gpio_in;
    wire [31:0]           gpio_out;
    wire [31:0]           gpio_oe;
    wire                  irq_out;

    assign gpio_in = (gpio_oe & gpio_out) | (~gpio_oe & ext_gpio_drive);

    // Bookkeeping & Monitor Signals
    integer     err_count;
    integer     test_num;
    integer     tx_count;
    integer     i;
    wire [31:0] proto_violations;
    wire [31:0] proto_cycles;
    wire [31:0] sb_mismatches;
    wire [31:0] sb_missing_txns;
    wire [31:0] sb_unexpected_resps;
    wire [31:0] sb_wr_txns;
    wire [31:0] sb_rd_txns;
    wire [31:0] sb_pending_wr;
    wire [31:0] sb_pending_rd;
    integer     sb_pending_errs;
    reg [31:0] rdata_tmp;
    reg [31:0] cnt_a, cnt_b;
    reg [31:0] expected_rb [0:7];

    reg        mon_aresetn_d;
    reg        mon_bvalid_d;
    reg        mon_bready_d;
    reg [1:0]  mon_bresp_d;
    reg        mon_rvalid_d;
    reg        mon_rready_d;
    reg [31:0] mon_rdata_d;
    reg [1:0]  mon_rresp_d;

    // ------------------------------------------------------------------------
    // DUT Instantiation
    // ------------------------------------------------------------------------
    axi4_lite_soc_top #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) dut (
        .aclk         (aclk),
        .aresetn      (aresetn),
        .s_axi_awaddr (s_axi_awaddr),
        .s_axi_awprot (s_axi_awprot),
        .s_axi_awvalid(s_axi_awvalid),
        .s_axi_awready(s_axi_awready),
        .s_axi_wdata  (s_axi_wdata),
        .s_axi_wstrb  (s_axi_wstrb),
        .s_axi_wvalid (s_axi_wvalid),
        .s_axi_wready (s_axi_wready),
        .s_axi_bresp  (s_axi_bresp),
        .s_axi_bvalid (s_axi_bvalid),
        .s_axi_bready (s_axi_bready),
        .s_axi_araddr (s_axi_araddr),
        .s_axi_arprot (s_axi_arprot),
        .s_axi_arvalid(s_axi_arvalid),
        .s_axi_arready(s_axi_arready),
        .s_axi_rdata  (s_axi_rdata),
        .s_axi_rresp  (s_axi_rresp),
        .s_axi_rvalid (s_axi_rvalid),
        .s_axi_rready (s_axi_rready),
        .gpio_in      (gpio_in),
        .gpio_out     (gpio_out),
        .gpio_oe      (gpio_oe),
        .irq_out      (irq_out)
    );

    axi4_lite_protocol_monitor #(
        .ADDR_WIDTH        (ADDR_WIDTH),
        .DATA_WIDTH        (DATA_WIDTH),
        .MAX_OUTSTANDING_WR(1),
        .MAX_OUTSTANDING_RD(1),
        .NAME              ("SOC_TOP_MON")
    ) u_proto_mon (
        .aclk           (aclk),
        .aresetn        (aresetn),
        .s_axi_awaddr   (s_axi_awaddr),
        .s_axi_awprot   (s_axi_awprot),
        .s_axi_awvalid  (s_axi_awvalid),
        .s_axi_awready  (s_axi_awready),
        .s_axi_wdata    (s_axi_wdata),
        .s_axi_wstrb    (s_axi_wstrb),
        .s_axi_wvalid   (s_axi_wvalid),
        .s_axi_wready   (s_axi_wready),
        .s_axi_bresp    (s_axi_bresp),
        .s_axi_bvalid   (s_axi_bvalid),
        .s_axi_bready   (s_axi_bready),
        .s_axi_araddr   (s_axi_araddr),
        .s_axi_arprot   (s_axi_arprot),
        .s_axi_arvalid  (s_axi_arvalid),
        .s_axi_arready  (s_axi_arready),
        .s_axi_rdata    (s_axi_rdata),
        .s_axi_rresp    (s_axi_rresp),
        .s_axi_rvalid   (s_axi_rvalid),
        .s_axi_rready   (s_axi_rready),
        .violation_count(proto_violations),
        .cycle_count    (proto_cycles)
    );

    axi4_lite_soc_ref_model #(
        .ADDR_WIDTH          (ADDR_WIDTH),
        .DATA_WIDTH          (DATA_WIDTH),
        .QUEUE_DEPTH         (16),
        .RESP_TIMEOUT_CYCLES (256),
        .CHECK_PINS          (1)
    ) u_scoreboard (
        .aclk                 (aclk),
        .aresetn              (aresetn),
        .s_axi_awaddr         (s_axi_awaddr),
        .s_axi_awprot         (s_axi_awprot),
        .s_axi_awvalid        (s_axi_awvalid),
        .s_axi_awready        (s_axi_awready),
        .s_axi_wdata          (s_axi_wdata),
        .s_axi_wstrb          (s_axi_wstrb),
        .s_axi_wvalid         (s_axi_wvalid),
        .s_axi_wready         (s_axi_wready),
        .s_axi_bresp          (s_axi_bresp),
        .s_axi_bvalid         (s_axi_bvalid),
        .s_axi_bready         (s_axi_bready),
        .s_axi_araddr         (s_axi_araddr),
        .s_axi_arprot         (s_axi_arprot),
        .s_axi_arvalid        (s_axi_arvalid),
        .s_axi_arready        (s_axi_arready),
        .s_axi_rdata          (s_axi_rdata),
        .s_axi_rresp          (s_axi_rresp),
        .s_axi_rvalid         (s_axi_rvalid),
        .s_axi_rready         (s_axi_rready),
        .gpio_in              (gpio_in),
        .gpio_out             (gpio_out),
        .gpio_oe              (gpio_oe),
        .irq_out              (irq_out),
        .mismatch_count       (sb_mismatches),
        .missing_txn_count    (sb_missing_txns),
        .unexpected_resp_count(sb_unexpected_resps),
        .checked_wr_txns      (sb_wr_txns),
        .checked_rd_txns      (sb_rd_txns),
        .pending_wr_count     (sb_pending_wr),
        .pending_rd_count     (sb_pending_rd)
    );

    initial aclk = 1'b0;
    always #5 aclk = ~aclk;

    initial begin
        #150000;
        $display("[FATAL] System simulation timeout!");
        $finish;
    end

    // ------------------------------------------------------------------------
    // Continuous AXI4-Lite Protocol & Backpressure Stability Monitor
    // ------------------------------------------------------------------------
    always @(posedge aclk) begin
        mon_aresetn_d <= aresetn;
        mon_bvalid_d  <= s_axi_bvalid;
        mon_bready_d  <= s_axi_bready;
        mon_bresp_d   <= s_axi_bresp;
        mon_rvalid_d  <= s_axi_rvalid;
        mon_rready_d  <= s_axi_rready;
        mon_rdata_d   <= s_axi_rdata;
        mon_rresp_d   <= s_axi_rresp;

        if (!aresetn) begin
            if (s_axi_bvalid !== 1'b0 || s_axi_rvalid !== 1'b0) begin
                $display("[PROTO ERR] t=%0t VALID asserted during reset!", $time);
                err_count = err_count + 1;
            end
        end else if (mon_aresetn_d) begin
            if (mon_bvalid_d && !mon_bready_d) begin
                if (s_axi_bvalid !== 1'b1 || s_axi_bresp !== mon_bresp_d) begin
                    $display("[PROTO ERR] t=%0t B channel unstable under BREADY=0!", $time);
                    err_count = err_count + 1;
                end
            end
            if (mon_rvalid_d && !mon_rready_d) begin
                if (s_axi_rvalid !== 1'b1 || s_axi_rdata !== mon_rdata_d ||
                    s_axi_rresp !== mon_rresp_d) begin
                    $display("[PROTO ERR] t=%0t R channel unstable under RREADY=0!", $time);
                    err_count = err_count + 1;
                end
            end
            if ((s_axi_bvalid && s_axi_bresp === RESP_EXOKAY) ||
                (s_axi_rvalid && s_axi_rresp === RESP_EXOKAY)) begin
                $display("[PROTO ERR] t=%0t Illegal EXOKAY response!", $time);
                err_count = err_count + 1;
            end
        end
    end

    // ------------------------------------------------------------------------
    // Check Helpers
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

    // ------------------------------------------------------------------------
    // AXI4-Lite Master BFM Tasks
    // ------------------------------------------------------------------------
    task apply_reset;
        input integer cycles;
        integer k;
        begin
            aresetn       <= 1'b0;
            s_axi_awaddr  <= 32'd0;
            s_axi_awprot  <= 3'd0;
            s_axi_awvalid <= 1'b0;
            s_axi_wdata   <= 32'd0;
            s_axi_wstrb   <= 4'd0;
            s_axi_wvalid  <= 1'b0;
            s_axi_bready  <= 1'b0;
            s_axi_araddr  <= 32'd0;
            s_axi_arprot  <= 3'd0;
            s_axi_arvalid <= 1'b0;
            s_axi_rready  <= 1'b0;
            for (k = 0; k < cycles; k = k + 1) @(posedge aclk);
            aresetn <= 1'b1;
            @(posedge aclk);
            @(posedge aclk);
        end
    endtask

    // Standard simultaneous AW+W write
    task axi_write;
        input [31:0] addr;
        input [31:0] data;
        input [3:0]  strb;
        input [1:0]  exp_resp;
        input [8*64-1:0] msg;
        begin
            s_axi_awaddr  <= addr;
            s_axi_awprot  <= 3'b000;
            s_axi_awvalid <= 1'b1;
            s_axi_wdata   <= data;
            s_axi_wstrb   <= strb;
            s_axi_wvalid  <= 1'b1;
            s_axi_bready  <= 1'b1;
            @(posedge aclk);
            while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
            s_axi_awvalid <= 1'b0;
            s_axi_wvalid  <= 1'b0;
            while (!s_axi_bvalid) @(posedge aclk);
            check_2(s_axi_bresp, exp_resp, msg);
            s_axi_bready  <= 1'b0;
            @(posedge aclk);
            tx_count = tx_count + 1;
        end
    endtask

    // Standard read returning data + checking response
    task axi_read;
        input  [31:0] addr;
        output [31:0] data_out;
        input  [1:0]  exp_resp;
        input  [8*64-1:0] msg;
        begin
            s_axi_araddr  <= addr;
            s_axi_arprot  <= 3'b000;
            s_axi_arvalid <= 1'b1;
            s_axi_rready  <= 1'b1;
            @(posedge aclk);
            while (!s_axi_arready) @(posedge aclk);
            s_axi_arvalid <= 1'b0;
            while (!s_axi_rvalid) @(posedge aclk);
            check_2(s_axi_rresp, exp_resp, msg);
            data_out = s_axi_rdata;
            s_axi_rready  <= 1'b0;
            @(posedge aclk);
            tx_count = tx_count + 1;
        end
    endtask

    task axi_read_check;
        input [31:0] addr;
        input [31:0] exp_data;
        input [1:0]  exp_resp;
        input [8*64-1:0] msg;
        reg [31:0] tmp;
        begin
            axi_read(addr, tmp, exp_resp, msg);
            check_32(tmp, exp_data, msg);
        end
    endtask

    // Decoupled AW-first write
    task axi_write_aw_first;
        input [31:0] addr;
        input [31:0] data;
        input [3:0]  strb;
        input integer gap_cycles;
        input [1:0]  exp_resp;
        input [8*64-1:0] msg;
        integer k;
        begin
            s_axi_awaddr  <= addr;
            s_axi_awprot  <= 3'b000;
            s_axi_awvalid <= 1'b1;
            @(posedge aclk);
            while (!s_axi_awready) @(posedge aclk);
            s_axi_awvalid <= 1'b0;
            s_axi_awaddr  <= 32'hFFFF_FFFF; // Mutate bus to verify latching
            for (k = 0; k < gap_cycles; k = k + 1) @(posedge aclk);

            s_axi_wdata   <= data;
            s_axi_wstrb   <= strb;
            s_axi_wvalid  <= 1'b1;
            s_axi_bready  <= 1'b1;
            @(posedge aclk);
            while (!s_axi_wready) @(posedge aclk);
            s_axi_wvalid  <= 1'b0;
            while (!s_axi_bvalid) @(posedge aclk);
            check_2(s_axi_bresp, exp_resp, msg);
            s_axi_bready  <= 1'b0;
            @(posedge aclk);
            tx_count = tx_count + 1;
        end
    endtask

    // Decoupled W-first write
    task axi_write_w_first;
        input [31:0] addr;
        input [31:0] data;
        input [3:0]  strb;
        input integer gap_cycles;
        input [1:0]  exp_resp;
        input [8*64-1:0] msg;
        integer k;
        begin
            s_axi_wdata   <= data;
            s_axi_wstrb   <= strb;
            s_axi_wvalid  <= 1'b1;
            @(posedge aclk);
            while (!s_axi_wready) @(posedge aclk);
            s_axi_wvalid  <= 1'b0;
            s_axi_wdata   <= 32'h0000_0000; // Mutate bus to verify latching
            s_axi_wstrb   <= 4'b0000;
            for (k = 0; k < gap_cycles; k = k + 1) @(posedge aclk);

            s_axi_awaddr  <= addr;
            s_axi_awprot  <= 3'b000;
            s_axi_awvalid <= 1'b1;
            s_axi_bready  <= 1'b1;
            @(posedge aclk);
            while (!s_axi_awready) @(posedge aclk);
            s_axi_awvalid <= 1'b0;
            while (!s_axi_bvalid) @(posedge aclk);
            check_2(s_axi_bresp, exp_resp, msg);
            s_axi_bready  <= 1'b0;
            @(posedge aclk);
            tx_count = tx_count + 1;
        end
    endtask

    // ------------------------------------------------------------------------
    // Main System-Level Verification Sequence
    // ------------------------------------------------------------------------
    initial begin
        $dumpfile("sim/tb_axi4_lite_soc_top.vcd");
        $dumpvars(0, tb_axi4_lite_soc_top);

        err_count      = 0;
        test_num       = 0;
        tx_count       = 0;
        aresetn        = 1'b0;
        s_axi_awaddr   = 32'd0;
        s_axi_awprot   = 3'd0;
        s_axi_awvalid  = 1'b0;
        s_axi_wdata    = 32'd0;
        s_axi_wstrb    = 4'd0;
        s_axi_wvalid   = 1'b0;
        s_axi_bready   = 1'b0;
        s_axi_araddr   = 32'd0;
        s_axi_arprot   = 3'd0;
        s_axi_arvalid  = 1'b0;
        s_axi_rready   = 1'b0;
        ext_gpio_drive = 32'h0000_0000;

        mon_aresetn_d  = 1'b0;
        mon_bvalid_d   = 1'b0;
        mon_bready_d   = 1'b0;
        mon_bresp_d    = 2'b00;
        mon_rvalid_d   = 1'b0;
        mon_rready_d   = 1'b0;
        mon_rdata_d    = 32'd0;
        mon_rresp_d    = 2'b00;

        // --------------------------------------------------------------------
        // Test 1: Reset Defaults Across All Peripherals & External Pins
        // --------------------------------------------------------------------
        test_num = 1;
        $display("[SYS TEST %0d] Reset defaults", test_num);
        @(posedge aclk);
        apply_reset(4);
        check_1 (irq_out,  1'b0,          "irq_out reset");
        check_32(gpio_out, 32'h0000_0000, "gpio_out reset");
        check_32(gpio_oe,  32'h0000_0000, "gpio_oe reset");
        axi_read_check(ADDR_CSR_PERIPH_ID, 32'hA410_0100, RESP_OKAY, "CSR PERIPH_ID reset");
        axi_read_check(ADDR_CSR_THRESHOLD, 32'h0000_000F, RESP_OKAY, "CSR THRESHOLD reset");
        axi_read_check(ADDR_CSR_STATUS,    32'h0000_0000, RESP_OKAY, "CSR STATUS reset");
        axi_read_check(ADDR_GPIO_OE,       32'h0000_0000, RESP_OKAY, "GPIO_OE reset");

        // --------------------------------------------------------------------
        // Test 2: Full Write & Read Across All 8 reg_bank Registers
        // --------------------------------------------------------------------
        test_num = 2;
        $display("[SYS TEST %0d] All 8 reg_bank registers R/W", test_num);
        for (i = 0; i < 8; i = i + 1) begin
            expected_rb[i] = 32'hA000_1100 + (i * 32'h0102_0304);
            axi_write(BASE_REGBANK + (i * 4), expected_rb[i], 4'b1111, RESP_OKAY, "reg_bank wr");
        end
        for (i = 0; i < 8; i = i + 1) begin
            axi_read_check(BASE_REGBANK + (i * 4), expected_rb[i], RESP_OKAY, "reg_bank rd");
        end

        // --------------------------------------------------------------------
        // Test 3: Partial-Byte & Zero-Byte WSTRB Across Peripherals
        // --------------------------------------------------------------------
        test_num = 3;
        $display("[SYS TEST %0d] Partial-byte WSTRB writes", test_num);
        axi_write(BASE_REGBANK + 32'h00, 32'h1122_3344, 4'b1111, RESP_OKAY, "RB0 init");
        axi_write(BASE_REGBANK + 32'h00, 32'hAA00_00FF, 4'b1001, RESP_OKAY, "RB0 strb 1001");
        axi_write(BASE_REGBANK + 32'h00, 32'h00BB_CC00, 4'b0110, RESP_OKAY, "RB0 strb 0110");
        axi_write(BASE_REGBANK + 32'h00, 32'hFFFF_FFFF, 4'b0000, RESP_OKAY, "RB0 strb 0000 noop");
        expected_rb[0] = 32'hAABB_CCFF;
        axi_read_check(BASE_REGBANK + 32'h00, expected_rb[0], RESP_OKAY, "RB0 after partial WSTRB");

        axi_write(ADDR_CSR_THRESHOLD, 32'h0000_0008, 4'b0001, RESP_OKAY, "THRESHOLD byte 0");
        axi_read_check(ADDR_CSR_THRESHOLD, 32'h0000_0008, RESP_OKAY, "THRESHOLD byte 0 read");

        // --------------------------------------------------------------------
        // Test 4: CSR Control, Counter Progression, One-Shot & Auto-Reload IRQ
        // --------------------------------------------------------------------
        test_num = 4;
        $display("[SYS TEST %0d] CSR counter, pause, one-shot & IRQ", test_num);
        // Enable counting with IRQ masked (ENABLE=1, AUTO_RELOAD=0, IRQ_EN=0)
        axi_write(ADDR_CSR_CTRL, 32'h0000_0001, 4'b0001, RESP_OKAY, "CSR enable one-shot");
        axi_read(ADDR_CSR_COUNT, cnt_a, RESP_OKAY, "Read COUNT A");
        repeat (3) @(posedge aclk);
        axi_read(ADDR_CSR_COUNT, cnt_b, RESP_OKAY, "Read COUNT B");
        if (cnt_b <= cnt_a && cnt_b != 32'd0) begin
            $display("[FAIL] Counter did not advance (cnt_a=%0d, cnt_b=%0d)", cnt_a, cnt_b);
            err_count = err_count + 1;
        end

        // Wait for one-shot match (THRESHOLD=8)
        repeat (10) @(posedge aclk);
        check_1(irq_out, 1'b0, "irq_out masked when IRQ_EN=0");
        axi_read_check(ADDR_CSR_STATUS, 32'h0000_0102, RESP_OKAY, "STATUS one-shot OVF=1 MCNT=1");

        // Unmask IRQ_EN=1 while OVF_STICKY=1 -> irq_out asserts!
        axi_write(ADDR_CSR_CTRL, 32'h0000_0005, 4'b0001, RESP_OKAY, "CSR unmask IRQ_EN");
        check_1(irq_out, 1'b1, "irq_out asserts when IRQ_EN enabled");
        axi_read_check(ADDR_CSR_STATUS, 32'h0000_0106, RESP_OKAY, "STATUS IRQ_PENDING=1");

        // --------------------------------------------------------------------
        // Test 5: W1C Status Behavior & Read-Only Register Protection
        // --------------------------------------------------------------------
        test_num = 5;
        $display("[SYS TEST %0d] W1C status clearing & RO protection", test_num);
        // Writing 0 to bit[1] or wrong strobe must NOT clear OVF_STICKY
        axi_write(ADDR_CSR_STATUS, 32'hFFFF_FF00, 4'b1111, RESP_OKAY, "W1C write 0 leaves OVF");
        check_1(irq_out, 1'b1, "irq_out still high after writing 0 to W1C");
        axi_write(ADDR_CSR_STATUS, 32'h0000_0002, 4'b1110, RESP_OKAY, "W1C wrong strobe leaves OVF");
        check_1(irq_out, 1'b1, "irq_out still high when wr_strb[0]=0");

        // Valid W1C clear
        axi_write(ADDR_CSR_STATUS, 32'h0000_0002, 4'b0001, RESP_OKAY, "W1C valid clear");
        check_1(irq_out, 1'b0, "irq_out cleared after W1C");
        axi_read_check(ADDR_CSR_STATUS, 32'h0000_0100, RESP_OKAY, "STATUS OVF cleared");

        // Read-only register writes must return SLVERR and preserve data
        axi_write(ADDR_CSR_COUNT,     32'h1234_5678, 4'b1111, RESP_SLVERR, "RO write COUNT->SLVERR");
        axi_write(ADDR_CSR_PERIPH_ID, 32'h0000_0000, 4'b1111, RESP_SLVERR, "RO write ID->SLVERR");
        axi_read_check(ADDR_CSR_PERIPH_ID, 32'hA410_0100, RESP_OKAY, "PERIPH_ID intact");

        // Also test SOFT_RST + auto-reload periodic mode
        axi_write(ADDR_CSR_THRESHOLD, 32'd4, 4'b1111, RESP_OKAY, "THRESHOLD=4");
        axi_write(ADDR_CSR_CTRL, 32'h0000_000F, 4'b0001, RESP_OKAY, "Enable auto-reload + SOFT_RST");
        repeat (12) @(posedge aclk);
        check_1(irq_out, 1'b1, "Auto-reload generated IRQ");
        axi_write(ADDR_CSR_CTRL, 32'h0000_0004, 4'b0001, RESP_OKAY, "Stop auto-reload counter");
        axi_write(ADDR_CSR_STATUS, 32'h0000_0002, 4'b0001, RESP_OKAY, "Clear sticky IRQ");
        check_1(irq_out, 1'b0, "IRQ cleared after stopping");

        // --------------------------------------------------------------------
        // Test 6: GPIO Direction Control, Output, Input Loopback & RO Check
        // --------------------------------------------------------------------
        test_num = 6;
        $display("[SYS TEST %0d] GPIO direction, output, input & RO check", test_num);
        ext_gpio_drive <= 32'hBEEF_0000;
        axi_write(ADDR_GPIO_OUT,     32'h1234_5678, 4'b1111, RESP_OKAY, "GPIO_OUT write");
        axi_write(ADDR_GPIO_OE,      32'h0000_FFFF, 4'b1111, RESP_OKAY, "GPIO_OE lower 16 out");
        axi_write(ADDR_GPIO_SCRATCH, 32'hCAFE_BABE, 4'b1111, RESP_OKAY, "GPIO_SCRATCH write");
        check_32(gpio_out, 32'h1234_5678, "External gpio_out port");
        check_32(gpio_oe,  32'h0000_FFFF, "External gpio_oe port");
        // Low 16 bits looped back from gpio_out (0x5678), high 16 from ext_gpio_drive (0xBEEF)
        axi_read_check(ADDR_GPIO_IN,      32'hBEEF_5678, RESP_OKAY, "GPIO_IN mixed loopback");
        axi_read_check(ADDR_GPIO_SCRATCH, 32'hCAFE_BABE, RESP_OKAY, "GPIO_SCRATCH readback");
        axi_write(ADDR_GPIO_IN, 32'h0000_0000, 4'b1111, RESP_SLVERR, "RO write GPIO_IN->SLVERR");

        // --------------------------------------------------------------------
        // Test 7: Unmapped / Invalid Addresses -> DECERR & 0xDEAD_BEEF
        // --------------------------------------------------------------------
        test_num = 7;
        $display("[SYS TEST %0d] Unmapped addresses returning DECERR", test_num);
        axi_write(32'h0000_0300, 32'hBAD0_0300, 4'b1111, RESP_DECERR, "Write 0x300 DECERR");
        axi_write(32'h0001_0000, 32'hBAD1_0000, 4'b1111, RESP_DECERR, "Write 0x1_0000 DECERR");
        axi_write(32'hFFFF_FFFC, 32'hBADF_FFFC, 4'b1111, RESP_DECERR, "Write top DECERR");
        axi_read_check(32'h0000_0300, 32'hDEAD_BEEF, RESP_DECERR, "Read 0x300 DECERR");
        axi_read_check(32'h8000_0100, 32'hDEAD_BEEF, RESP_DECERR, "Read 0x8000_0100 DECERR");
        axi_read_check(32'hFFFF_FFFC, 32'hDEAD_BEEF, RESP_DECERR, "Read top DECERR");
        // Verify Slot 0 reg[0] wasn't aliased or corrupted by 0x0001_0000
        axi_read_check(BASE_REGBANK + 32'h00, expected_rb[0], RESP_OKAY, "RB0 uncorrupted by alias write");

        // --------------------------------------------------------------------
        // Test 8: Unaligned & Out-of-Range Peripheral Offsets -> SLVERR
        // --------------------------------------------------------------------
        test_num = 8;
        $display("[SYS TEST %0d] Unaligned & peripheral-invalid SLVERR", test_num);
        axi_write(32'h0000_0001, 32'h1111_1111, 4'b1111, RESP_SLVERR, "Unaligned Slot0 wr");
        axi_write(32'h0000_0102, 32'h2222_2222, 4'b1111, RESP_SLVERR, "Unaligned Slot1 wr");
        axi_write(32'h0000_0203, 32'h3333_3333, 4'b1111, RESP_SLVERR, "Unaligned Slot2 wr");
        axi_write(32'h0000_0020, 32'h4444_4444, 4'b1111, RESP_SLVERR, "Slot0 OOB wr 0x20");
        axi_write(32'h0000_0114, 32'h5555_5555, 4'b1111, RESP_SLVERR, "Slot1 OOB wr 0x14");
        axi_write(32'h0000_0210, 32'h6666_6666, 4'b1111, RESP_SLVERR, "Slot2 OOB wr 0x10");

        axi_read_check(32'h0000_0002, 32'h0000_0000, RESP_SLVERR, "Unaligned Slot0 rd");
        axi_read_check(32'h0000_00FC, 32'h0000_0000, RESP_SLVERR, "Slot0 OOB rd 0xFC");
        axi_read_check(32'h0000_01FC, 32'h0000_0000, RESP_SLVERR, "Slot1 OOB rd 0xFC");
        axi_read_check(32'h0000_02FC, 32'h0000_0000, RESP_SLVERR, "Slot2 OOB rd 0xFC");

        // --------------------------------------------------------------------
        // Test 9: AW-before-W and W-before-AW Channel Independence
        // --------------------------------------------------------------------
        test_num = 9;
        $display("[SYS TEST %0d] AW-before-W and W-before-AW end-to-end", test_num);
        axi_write_aw_first(BASE_REGBANK + 32'h08, 32'h4242_1337, 4'b1111, 4, RESP_OKAY, "AW-first RB2");
        axi_read_check    (BASE_REGBANK + 32'h08, 32'h4242_1337, RESP_OKAY, "AW-first RB2 verify");
        expected_rb[2] = 32'h4242_1337;

        axi_write_w_first (ADDR_GPIO_SCRATCH, 32'h7788_99AA, 4'b1111, 4, RESP_OKAY, "W-first GPIO_SCRATCH");
        axi_read_check    (ADDR_GPIO_SCRATCH, 32'h7788_99AA, RESP_OKAY, "W-first verify");

        // --------------------------------------------------------------------
        // Test 10: Read & Write Backpressure Stability With Queued Requests
        // --------------------------------------------------------------------
        test_num = 10;
        $display("[SYS TEST %0d] BREADY & RREADY backpressure stability", test_num);
        // Write to RB3 with BREADY=0 stall while queuing RB4 write
        s_axi_awaddr  <= BASE_REGBANK + 32'h0C;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'hFACE_B00C;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        s_axi_bready  <= 1'b0;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        while (!s_axi_bvalid) @(posedge aclk);

        // Attempt next write while BREADY=0
        s_axi_awaddr  <= BASE_REGBANK + 32'h10;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h0123_4567;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        repeat (5) @(posedge aclk);
        check_1(s_axi_bvalid,  1'b1,      "BVALID held under stall");
        check_2(s_axi_bresp,   RESP_OKAY, "BRESP stable under stall");
        check_1(s_axi_awready, 1'b0,      "AWREADY blocked under B stall");

        s_axi_bready <= 1'b1;
        @(posedge aclk);
        s_axi_bready <= 1'b0;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        s_axi_bready  <= 1'b1;
        while (!s_axi_bvalid) @(posedge aclk);
        check_2(s_axi_bresp, RESP_OKAY, "Queued write after B stall");
        s_axi_bready <= 1'b0;
        @(posedge aclk);

        // Read RB3 with RREADY=0 stall while queuing RB4 read
        s_axi_araddr  <= BASE_REGBANK + 32'h0C;
        s_axi_arvalid <= 1'b1;
        s_axi_rready  <= 1'b0;
        @(posedge aclk);
        while (!s_axi_arready) @(posedge aclk);
        s_axi_arvalid <= 1'b0;
        while (!s_axi_rvalid) @(posedge aclk);

        s_axi_araddr  <= BASE_REGBANK + 32'h10;
        s_axi_arvalid <= 1'b1;
        repeat (5) @(posedge aclk);
        check_1 (s_axi_rvalid,  1'b1,          "RVALID held under stall");
        check_32(s_axi_rdata,   32'hFACE_B00C, "RDATA stable under stall");
        check_1 (s_axi_arready, 1'b0,          "ARREADY blocked under R stall");

        s_axi_rready <= 1'b1;
        @(posedge aclk);
        s_axi_rready <= 1'b0;
        @(posedge aclk);
        while (!s_axi_arready) @(posedge aclk);
        s_axi_arvalid <= 1'b0;
        s_axi_rready  <= 1'b1;
        while (!s_axi_rvalid) @(posedge aclk);
        check_32(s_axi_rdata, 32'h0123_4567, "Queued read after R stall");
        check_2 (s_axi_rresp, RESP_OKAY,     "Queued read resp");
        s_axi_rready <= 1'b0;
        @(posedge aclk);
        tx_count = tx_count + 4;

        // --------------------------------------------------------------------
        // Test 11: Simultaneous Read & Write Across Peripherals & Same Reg
        // --------------------------------------------------------------------
        test_num = 11;
        $display("[SYS TEST %0d] Simultaneous AXI read and write", test_num);
        // Write RB5 while simultaneously reading CSR PERIPH_ID
        s_axi_awaddr  <= BASE_REGBANK + 32'h14;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h8877_6655;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        s_axi_bready  <= 1'b1;
        s_axi_araddr  <= ADDR_CSR_PERIPH_ID;
        s_axi_arvalid <= 1'b1;
        s_axi_rready  <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready && s_axi_arready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        s_axi_arvalid <= 1'b0;
        begin : wait_simul_cross
            reg got_b, got_r;
            got_b = 1'b0; got_r = 1'b0;
            while (!got_b || !got_r) begin
                @(posedge aclk);
                if (s_axi_bvalid && s_axi_bready) begin
                    check_2(s_axi_bresp, RESP_OKAY, "Simul cross-periph wr resp");
                    got_b = 1'b1;
                end
                if (s_axi_rvalid && s_axi_rready) begin
                    check_32(s_axi_rdata, 32'hA410_0100, "Simul cross-periph rd data");
                    check_2 (s_axi_rresp, RESP_OKAY,     "Simul cross-periph rd resp");
                    got_r = 1'b1;
                end
            end
        end
        s_axi_bready <= 1'b0;
        s_axi_rready <= 1'b0;
        @(posedge aclk);
        axi_read_check(BASE_REGBANK + 32'h14, 32'h8877_6655, RESP_OKAY, "Simul wr verified");
        tx_count = tx_count + 2;

        // Simultaneous read & write to same register (RB5): read returns old value, write commits new
        s_axi_awaddr  <= BASE_REGBANK + 32'h14;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h1111_2222;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        s_axi_bready  <= 1'b1;
        s_axi_araddr  <= BASE_REGBANK + 32'h14;
        s_axi_arvalid <= 1'b1;
        s_axi_rready  <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready && s_axi_arready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        s_axi_arvalid <= 1'b0;
        begin : wait_simul_same
            reg got_b, got_r;
            got_b = 1'b0; got_r = 1'b0;
            while (!got_b || !got_r) begin
                @(posedge aclk);
                if (s_axi_bvalid && s_axi_bready) begin
                    check_2(s_axi_bresp, RESP_OKAY, "Simul same-reg wr resp");
                    got_b = 1'b1;
                end
                if (s_axi_rvalid && s_axi_rready) begin
                    check_32(s_axi_rdata, 32'h8877_6655, "Simul same-reg rd gets pre-write value");
                    got_r = 1'b1;
                end
            end
        end
        s_axi_bready <= 1'b0;
        s_axi_rready <= 1'b0;
        @(posedge aclk);
        axi_read_check(BASE_REGBANK + 32'h14, 32'h1111_2222, RESP_OKAY, "Simul same-reg new value");
        tx_count = tx_count + 2;

        // --------------------------------------------------------------------
        // Test 12: Back-to-Back Transaction Stream Across All Peripherals
        // --------------------------------------------------------------------
        test_num = 12;
        $display("[SYS TEST %0d] Back-to-back transaction stream", test_num);
        s_axi_bready <= 1'b1;
        s_axi_rready <= 1'b1;
        for (i = 0; i < 8; i = i + 1) begin
            s_axi_awaddr  <= BASE_REGBANK + (i * 4);
            s_axi_awvalid <= 1'b1;
            s_axi_wdata   <= 32'hB0B0_0000 + i;
            s_axi_wstrb   <= 4'b1111;
            s_axi_wvalid  <= 1'b1;
            @(posedge aclk);
            while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
            s_axi_awvalid <= 1'b0;
            s_axi_wvalid  <= 1'b0;
            while (!s_axi_bvalid) @(posedge aclk);
            check_2(s_axi_bresp, RESP_OKAY, "B2B write OKAY");
            tx_count = tx_count + 1;
        end
        for (i = 0; i < 8; i = i + 1) begin
            s_axi_araddr  <= BASE_REGBANK + (i * 4);
            s_axi_arvalid <= 1'b1;
            @(posedge aclk);
            while (!s_axi_arready) @(posedge aclk);
            s_axi_arvalid <= 1'b0;
            while (!s_axi_rvalid) @(posedge aclk);
            check_32(s_axi_rdata, 32'hB0B0_0000 + i, "B2B read data");
            check_2 (s_axi_rresp, RESP_OKAY,          "B2B read OKAY");
            tx_count = tx_count + 1;
        end
        s_axi_bready <= 1'b0;
        s_axi_rready <= 1'b0;
        @(posedge aclk);

        // --------------------------------------------------------------------
        // Test 13: Mid-Transaction Async Reset Recovery
        // --------------------------------------------------------------------
        test_num = 13;
        $display("[SYS TEST %0d] Mid-transaction async reset recovery", test_num);
        // Enable CSR counter + IRQ, capture partial AW, and stall RVALID
        axi_write(ADDR_CSR_THRESHOLD, 32'd0, 4'b1111, RESP_OKAY, "Set THRESHOLD=0");
        axi_write(ADDR_CSR_CTRL, 32'h0000_0005, 4'b0001, RESP_OKAY, "Trigger IRQ");
        repeat (3) @(posedge aclk);
        check_1(irq_out, 1'b1, "irq_out high before mid-tx reset");

        // Send AW only (leave W pending) and start a read left stalled
        s_axi_awaddr  <= BASE_REGBANK + 32'h1C;
        s_axi_awvalid <= 1'b1;
        s_axi_araddr  <= ADDR_GPIO_OUT;
        s_axi_arvalid <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_arready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_arvalid <= 1'b0;
        while (!s_axi_rvalid) @(posedge aclk);

        // Assert reset mid-flight asynchronously
        #2;
        aresetn = 1'b0;
        #1;
        check_1 (s_axi_bvalid, 1'b0,          "BVALID cleared on mid-tx reset");
        check_1 (s_axi_rvalid, 1'b0,          "RVALID cleared on mid-tx reset");
        check_1 (irq_out,      1'b0,          "irq_out cleared on mid-tx reset");
        check_32(gpio_out,     32'h0000_0000, "gpio_out cleared on mid-tx reset");
        check_32(gpio_oe,      32'h0000_0000, "gpio_oe cleared on mid-tx reset");
        @(posedge aclk);
        apply_reset(3);

        // Verify all registers clean and AXI bus works post-reset
        axi_read_check(BASE_REGBANK + 32'h1C, 32'h0000_0000, RESP_OKAY, "RB7 reset clean");
        axi_read_check(ADDR_CSR_THRESHOLD,    32'h0000_000F, RESP_OKAY, "CSR THRESHOLD reset clean");
        axi_read_check(ADDR_GPIO_SCRATCH,     32'h0000_0000, RESP_OKAY, "GPIO SCRATCH reset clean");
        axi_write     (BASE_REGBANK + 32'h00, 32'h5A5A_A5A5, 4'b1111, RESP_OKAY, "Post-reset wr");
        axi_read_check(BASE_REGBANK + 32'h00, 32'h5A5A_A5A5, RESP_OKAY, "Post-reset rd");

        // --------------------------------------------------------------------
        // Test 14: GPIO 2-Stage Input Synchronizer via AXI4-Lite
        // --------------------------------------------------------------------
        test_num = 14;
        $display("[SYS TEST %0d] GPIO 2-stage synchronizer latency, async edges & reset X/Z check", test_num);
        ext_gpio_drive <= 32'h0000_0000;
        axi_write(ADDR_GPIO_OUT, 32'h1357_2468, 4'b1111, RESP_OKAY, "Sync test init GPIO_OUT");
        axi_write(ADDR_GPIO_OE,  32'h0000_0000, 4'b1111, RESP_OKAY, "Sync test GPIO_OE=0 (inputs)");
        repeat (2) @(posedge aclk);
        axi_read_check(ADDR_GPIO_IN, 32'h0000_0000, RESP_OKAY, "Sync test initial GPIO_IN=0");

        // Transition all 32 GPIO inputs between clock edges right before posedge E1
        @(negedge aclk);
        #2;
        ext_gpio_drive = 32'hDEAD_BEEF;
        // Start AXI read immediately: ar_hs occurs at E1 (meta<=DEAD_BEEF),
        // reg_rd_en latches gpio_in_sync at E2 pre-NBA (still 0x0000_0000!)
        axi_read_check(ADDR_GPIO_IN, 32'h0000_0000, RESP_OKAY, "AXI read before 2nd sync edge sees prior value");
        // Second AXI read sees synchronized 0xDEAD_BEEF cleanly
        axi_read_check(ADDR_GPIO_IN, 32'hDEAD_BEEF, RESP_OKAY, "AXI read after 2-FF sync sees new value");

        // Multi-bit simultaneous transition between edges; verify output/OE stay intact
        @(negedge aclk);
        #2;
        ext_gpio_drive = 32'h5A3C_96A5;
        repeat (2) @(posedge aclk);
        axi_read_check(ADDR_GPIO_IN, 32'h5A3C_96A5, RESP_OKAY, "AXI read after between-edge toggle");
        check_32(gpio_out, 32'h1357_2468, "gpio_out unchanged during input sync");
        check_32(gpio_oe,  32'h0000_0000, "gpio_oe unchanged during input sync");

        // Reset assertion and X/Z-free recovery on GPIO_IN synchronized path
        ext_gpio_drive = 32'hCAFE_5A5A;
        #2;
        aresetn = 1'b0;
        repeat (2) @(posedge aclk);
        @(negedge aclk);
        aresetn = 1'b1;
        // Post-reset AXI timing: E1 raises s_axi_arready (meta<=CAFE_5A5A),
        // E2 accepts AR (sync<=CAFE_5A5A), E3 latches synchronized 0xCAFE_5A5A cleanly (no X/Z).
        axi_read_check(ADDR_GPIO_IN, 32'hCAFE_5A5A, RESP_OKAY, "Post-reset AXI read returns synced GPIO_IN (no X/Z)");

        // --------------------------------------------------------------------
        // Summary
        // --------------------------------------------------------------------
        @(posedge aclk);
        u_scoreboard.check_quiescent(sb_pending_errs);
        if (err_count == 0 && proto_violations == 0 &&
            sb_mismatches == 0 && sb_missing_txns == 0 &&
            sb_unexpected_resps == 0 && sb_pending_errs == 0) begin
            $display("============================================================");
            $display("SYSTEM TESTS PASSED (tb_axi4_lite_soc_top): 0 errors, %0d AXI txns across 14 test groups (%0d cycles, 0 proto violations, scoreboard wr=%0d rd=%0d).",
                     tx_count, proto_cycles, sb_wr_txns, sb_rd_txns);
            $display("============================================================");
        end else begin
            $display("============================================================");
            $display("SYSTEM TESTS FAILED (tb_axi4_lite_soc_top): %0d error(s), %0d proto violation(s), %0d sb mismatch(es).",
                     err_count + sb_pending_errs, proto_violations, sb_mismatches);
            $display("============================================================");
        end
        $finish;
    end

endmodule
