// ============================================================================
// Testbench   : tb_axi4_lite_soc_wait
// Description : Integrated SoC Wait-State & Hung-Peripheral Verification Suite.
//               Drives axi4_lite_soc_wait_wrapper (unmodified production RTL
//               submodules + configurable simulation-only wait/hang injectors)
//               exclusively through AXI4-Lite and external GPIO/IRQ ports.
//
// Integrates:
//   - DUT Wrapper                : axi4_lite_soc_wait_wrapper
//   - Protocol Monitor           : axi4_lite_protocol_monitor
//   - Transaction Scoreboard     : axi4_lite_soc_ref_model (u_scoreboard)
//   - Timeout Watchdog Checker   : axi4_lite_soc_ref_model (u_sb_watchdog)
//   - Functional Coverage        : axi4_lite_coverage
//
// Tests Executed:
//   1. Delayed write responses across all 3 peripheral slots (+ WSTRB/SLVERR).
//   2. Delayed read responses across all 3 slots (+ poison rejection & 0-wait DECERR).
//   3. Independent AW-before-W, W-before-AW & queued beats under wait states.
//   4. Simultaneous read & write with asymmetric slot delays & same-addr R/W.
//   5. Combined peripheral wait states + BREADY / RREADY backpressure stalls.
//   6. Mid-wait async reset & post-reset recovery across all 3 peripherals.
//   7. Concurrent randomized traffic under asymmetric per-slot wait states.
//   8. Hung-peripheral timeout & missing-transaction diagnostics (check_quiescent).
// ============================================================================

`timescale 1ns / 1ps

module tb_axi4_lite_soc_wait;

    localparam ADDR_WIDTH = 32;
    localparam DATA_WIDTH = 32;
    localparam STRB_WIDTH = 4;

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;
    localparam [1:0] RESP_DECERR = 2'b11;

    reg                   aclk;
    reg                   aresetn;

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

    reg  [DATA_WIDTH-1:0] ext_gpio_drive;
    wire [DATA_WIDTH-1:0] gpio_in;
    wire [DATA_WIDTH-1:0] gpio_out;
    wire [DATA_WIDTH-1:0] gpio_oe;
    wire                  irq_out;

    assign gpio_in = (gpio_oe & gpio_out) | (~gpio_oe & ext_gpio_drive);

    // Wait-state configuration
    reg [7:0] cfg_wr_wait_0, cfg_wr_wait_1, cfg_wr_wait_2;
    reg [7:0] cfg_rd_wait_0, cfg_rd_wait_1, cfg_rd_wait_2;
    reg [2:0] cfg_wr_hang, cfg_rd_hang;

    // Internal bus visibility
    wire                  dbg_reg_wr_en, dbg_reg_wr_ready;
    wire [ADDR_WIDTH-1:0] dbg_reg_wr_addr;
    wire [DATA_WIDTH-1:0] dbg_reg_wr_data;
    wire [STRB_WIDTH-1:0] dbg_reg_wr_strb;
    wire                  dbg_reg_rd_en, dbg_reg_rd_ready;
    wire [ADDR_WIDTH-1:0] dbg_reg_rd_addr;

    wire [31:0] proto_violations, proto_cycles;
    wire [31:0] sb_mismatches, sb_missing, sb_unexp, sb_wr_txns, sb_rd_txns, sb_pend_wr, sb_pend_rd;
    wire [31:0] wd_mismatches, wd_missing, wd_unexp, wd_wr_txns, wd_rd_txns, wd_pend_wr, wd_pend_rd;

    integer err_count;
    integer test_num;
    integer sb_pend_errs;
    integer missed_cov_bins;
    integer seed;
    reg [31:0] rtmp;

    // ------------------------------------------------------------------------
    // DUT Wait-State Wrapper + Monitors + Scoreboards + Coverage
    // ------------------------------------------------------------------------
    axi4_lite_soc_wait_wrapper #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) dut (
        .aclk            (aclk),
        .aresetn         (aresetn),
        .s_axi_awaddr    (s_axi_awaddr),
        .s_axi_awprot    (s_axi_awprot),
        .s_axi_awvalid   (s_axi_awvalid),
        .s_axi_awready   (s_axi_awready),
        .s_axi_wdata     (s_axi_wdata),
        .s_axi_wstrb     (s_axi_wstrb),
        .s_axi_wvalid    (s_axi_wvalid),
        .s_axi_wready    (s_axi_wready),
        .s_axi_bresp     (s_axi_bresp),
        .s_axi_bvalid    (s_axi_bvalid),
        .s_axi_bready    (s_axi_bready),
        .s_axi_araddr    (s_axi_araddr),
        .s_axi_arprot    (s_axi_arprot),
        .s_axi_arvalid   (s_axi_arvalid),
        .s_axi_arready   (s_axi_arready),
        .s_axi_rdata     (s_axi_rdata),
        .s_axi_rresp     (s_axi_rresp),
        .s_axi_rvalid    (s_axi_rvalid),
        .s_axi_rready    (s_axi_rready),
        .gpio_in         (gpio_in),
        .gpio_out        (gpio_out),
        .gpio_oe         (gpio_oe),
        .irq_out         (irq_out),
        .cfg_wr_wait_0   (cfg_wr_wait_0),
        .cfg_wr_wait_1   (cfg_wr_wait_1),
        .cfg_wr_wait_2   (cfg_wr_wait_2),
        .cfg_rd_wait_0   (cfg_rd_wait_0),
        .cfg_rd_wait_1   (cfg_rd_wait_1),
        .cfg_rd_wait_2   (cfg_rd_wait_2),
        .cfg_wr_hang     (cfg_wr_hang),
        .cfg_rd_hang     (cfg_rd_hang),
        .dbg_reg_wr_en   (dbg_reg_wr_en),
        .dbg_reg_wr_ready(dbg_reg_wr_ready),
        .dbg_reg_wr_addr (dbg_reg_wr_addr),
        .dbg_reg_wr_data (dbg_reg_wr_data),
        .dbg_reg_wr_strb (dbg_reg_wr_strb),
        .dbg_reg_rd_en   (dbg_reg_rd_en),
        .dbg_reg_rd_ready(dbg_reg_rd_ready),
        .dbg_reg_rd_addr (dbg_reg_rd_addr)
    );

    axi4_lite_protocol_monitor #(
        .ADDR_WIDTH        (ADDR_WIDTH),
        .DATA_WIDTH        (DATA_WIDTH),
        .MAX_OUTSTANDING_WR(1),
        .MAX_OUTSTANDING_RD(1),
        .NAME              ("SOC_WAIT_MON")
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
        .CHECK_PINS          (1),
        .QUIET_ON_ERROR      (0)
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
        .missing_txn_count    (sb_missing),
        .unexpected_resp_count(sb_unexp),
        .checked_wr_txns      (sb_wr_txns),
        .checked_rd_txns      (sb_rd_txns),
        .pending_wr_count     (sb_pend_wr),
        .pending_rd_count     (sb_pend_rd)
    );

    // Parallel short-timeout scoreboard used specifically in Test 8 to verify
    // missing-transaction watchdog diagnostics on a hung peripheral.
    axi4_lite_soc_ref_model #(
        .ADDR_WIDTH          (ADDR_WIDTH),
        .DATA_WIDTH          (DATA_WIDTH),
        .QUEUE_DEPTH         (16),
        .RESP_TIMEOUT_CYCLES (16),
        .CHECK_PINS          (0),
        .QUIET_ON_ERROR      (1)
    ) u_sb_watchdog (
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
        .mismatch_count       (wd_mismatches),
        .missing_txn_count    (wd_missing),
        .unexpected_resp_count(wd_unexp),
        .checked_wr_txns      (wd_wr_txns),
        .checked_rd_txns      (wd_rd_txns),
        .pending_wr_count     (wd_pend_wr),
        .pending_rd_count     (wd_pend_rd)
    );

    axi4_lite_coverage #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) u_cov (
        .aclk         (aclk),
        .aresetn      (aresetn),
        .s_axi_awaddr (s_axi_awaddr),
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

    // ------------------------------------------------------------------------
    // Internal Wait-State Bus Hold Checker
    // ------------------------------------------------------------------------
    reg        prev_aresetn;
    reg        prev_wr_en, prev_wr_ready;
    reg [31:0] prev_wr_addr, prev_wr_data;
    reg [3:0]  prev_wr_strb;
    reg        prev_rd_en, prev_rd_ready;
    reg [31:0] prev_rd_addr;
    integer    observed_wr_wait_cycles;
    integer    observed_rd_wait_cycles;

    always @(posedge aclk) begin
        prev_aresetn  <= aresetn;
        prev_wr_en    <= dbg_reg_wr_en;
        prev_wr_ready <= dbg_reg_wr_ready;
        prev_wr_addr  <= dbg_reg_wr_addr;
        prev_wr_data  <= dbg_reg_wr_data;
        prev_wr_strb  <= dbg_reg_wr_strb;
        prev_rd_en    <= dbg_reg_rd_en;
        prev_rd_ready <= dbg_reg_rd_ready;
        prev_rd_addr  <= dbg_reg_rd_addr;

        if (aresetn && prev_aresetn) begin
            if (dbg_reg_wr_en && !dbg_reg_wr_ready)
                observed_wr_wait_cycles = observed_wr_wait_cycles + 1;
            if (dbg_reg_rd_en && !dbg_reg_rd_ready)
                observed_rd_wait_cycles = observed_rd_wait_cycles + 1;

            if (prev_wr_en && !prev_wr_ready) begin
                if (dbg_reg_wr_en !== 1'b1 || dbg_reg_wr_addr !== prev_wr_addr ||
                    dbg_reg_wr_data !== prev_wr_data || dbg_reg_wr_strb !== prev_wr_strb) begin
                    $display("[FAIL] t=%0t Internal write bus mutated during downstream wait!", $time);
                    err_count = err_count + 1;
                end
                if (s_axi_bvalid !== 1'b0) begin
                    $display("[FAIL] t=%0t BVALID asserted before reg_wr_ready!", $time);
                    err_count = err_count + 1;
                end
            end

            if (prev_rd_en && !prev_rd_ready) begin
                if (dbg_reg_rd_en !== 1'b1 || dbg_reg_rd_addr !== prev_rd_addr) begin
                    $display("[FAIL] t=%0t Internal read bus mutated during downstream wait!", $time);
                    err_count = err_count + 1;
                end
                if (s_axi_rvalid !== 1'b0) begin
                    $display("[FAIL] t=%0t RVALID asserted before reg_rd_ready!", $time);
                    err_count = err_count + 1;
                end
            end
        end
    end

    initial aclk = 1'b0;
    always #5 aclk = ~aclk;

    initial begin
        #600000;
        $display("[FATAL] tb_axi4_lite_soc_wait timeout!");
        $finish;
    end

    // ------------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------------
    function integer rand_range;
        input integer lo;
        input integer hi;
        reg [31:0] raw;
        begin
            raw = $random(seed);
            rand_range = lo + (raw % (hi - lo + 1));
        end
    endfunction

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

    task set_waits;
        input [7:0] w0, w1, w2;
        input [7:0] r0, r1, r2;
        begin
            cfg_wr_wait_0 <= w0; cfg_wr_wait_1 <= w1; cfg_wr_wait_2 <= w2;
            cfg_rd_wait_0 <= r0; cfg_rd_wait_1 <= r1; cfg_rd_wait_2 <= r2;
        end
    endtask

    task apply_reset;
        input integer cycles;
        begin
            aresetn       <= 1'b0;
            s_axi_awvalid <= 1'b0;
            s_axi_wvalid  <= 1'b0;
            s_axi_bready  <= 1'b0;
            s_axi_arvalid <= 1'b0;
            s_axi_rready  <= 1'b0;
            repeat (cycles) @(posedge aclk);
            aresetn       <= 1'b1;
            @(posedge aclk);
        end
    endtask

    task axi_write_wait_check;
        input [31:0] addr;
        input [31:0] data;
        input [3:0]  strb;
        input [1:0]  exp_resp;
        input integer bready_stall;
        input integer min_cycles;
        input [8*64-1:0] msg;
        integer cyc;
        begin
            cyc = 0;
            s_axi_awaddr  <= addr;
            s_axi_awprot  <= 3'b000;
            s_axi_awvalid <= 1'b1;
            s_axi_wdata   <= data;
            s_axi_wstrb   <= strb;
            s_axi_wvalid  <= 1'b1;
            s_axi_bready  <= (bready_stall == 0);
            @(posedge aclk);
            while (!(s_axi_awready && s_axi_wready)) begin
                cyc = cyc + 1;
                @(posedge aclk);
            end
            s_axi_awvalid <= 1'b0;
            s_axi_wvalid  <= 1'b0;
            while (!s_axi_bvalid) begin
                cyc = cyc + 1;
                @(posedge aclk);
            end
            if (cyc < min_cycles) begin
                $display("[FAIL] t=%0t %0s finished too fast (cyc=%0d < %0d)", $time, msg, cyc, min_cycles);
                err_count = err_count + 1;
            end
            if (bready_stall > 0) begin
                repeat (bready_stall) @(posedge aclk);
                s_axi_bready <= 1'b1;
                @(posedge aclk);
            end
            check_2(s_axi_bresp, exp_resp, msg);
            s_axi_bready <= 1'b0;
            @(posedge aclk);
        end
    endtask

    task axi_read_wait_check;
        input [31:0] addr;
        input [31:0] exp_data;
        input [1:0]  exp_resp;
        input integer rready_stall;
        input integer min_cycles;
        input [8*64-1:0] msg;
        integer cyc;
        begin
            cyc = 0;
            s_axi_araddr  <= addr;
            s_axi_arprot  <= 3'b000;
            s_axi_arvalid <= 1'b1;
            s_axi_rready  <= (rready_stall == 0);
            @(posedge aclk);
            while (!s_axi_arready) begin
                cyc = cyc + 1;
                @(posedge aclk);
            end
            s_axi_arvalid <= 1'b0;
            while (!s_axi_rvalid) begin
                cyc = cyc + 1;
                @(posedge aclk);
            end
            if (cyc < min_cycles) begin
                $display("[FAIL] t=%0t %0s finished too fast (cyc=%0d < %0d)", $time, msg, cyc, min_cycles);
                err_count = err_count + 1;
            end
            if (rready_stall > 0) begin
                repeat (rready_stall) @(posedge aclk);
                s_axi_rready <= 1'b1;
                @(posedge aclk);
            end
            check_2 (s_axi_rresp, exp_resp, msg);
            check_32(s_axi_rdata, exp_data, msg);
            s_axi_rready <= 1'b0;
            @(posedge aclk);
        end
    endtask

    // ------------------------------------------------------------------------
    // Main Verification Sequence
    // ------------------------------------------------------------------------
    integer k, w_done, r_done;
    reg [31:0] wd_prev_miss;

    initial begin
        $dumpfile("sim/tb_axi4_lite_soc_wait.vcd");
        $dumpvars(0, tb_axi4_lite_soc_wait);

        err_count               = 0;
        test_num                = 0;
        seed                    = 32'h1357_9ACE;
        observed_wr_wait_cycles = 0;
        observed_rd_wait_cycles = 0;

        aresetn        = 1'b0;
        s_axi_awaddr   = 32'd0; s_axi_awprot = 3'd0; s_axi_awvalid = 1'b0;
        s_axi_wdata    = 32'd0; s_axi_wstrb  = 4'd0; s_axi_wvalid  = 1'b0;
        s_axi_bready   = 1'b0;
        s_axi_araddr   = 32'd0; s_axi_arprot = 3'd0; s_axi_arvalid = 1'b0;
        s_axi_rready   = 1'b0;
        ext_gpio_drive = 32'h0000_0000;
        cfg_wr_wait_0  = 8'd0; cfg_wr_wait_1 = 8'd0; cfg_wr_wait_2 = 8'd0;
        cfg_rd_wait_0  = 8'd0; cfg_rd_wait_1 = 8'd0; cfg_rd_wait_2 = 8'd0;
        cfg_wr_hang    = 3'b000;
        cfg_rd_hang    = 3'b000;

        prev_aresetn = 1'b0;
        prev_wr_en   = 1'b0; prev_wr_ready = 1'b0; prev_wr_addr = 32'd0; prev_wr_data = 32'd0; prev_wr_strb = 4'd0;
        prev_rd_en   = 1'b0; prev_rd_ready = 1'b0; prev_rd_addr = 32'd0;

        apply_reset(4);

        // --------------------------------------------------------------------
        // Test 1: Delayed Write Responses Across All 3 Peripherals
        // --------------------------------------------------------------------
        test_num = 1;
        $display("[WAIT TEST %0d] Delayed write responses across reg_bank, CSR, GPIO", test_num);
        set_waits(8'd4, 8'd3, 8'd5, 8'd2, 8'd2, 8'd2);
        // Slot 0 reg_bank full + partial WSTRB + invalid SLVERR
        axi_write_wait_check(32'h0000_0000, 32'h1122_3344, 4'b1111, RESP_OKAY,   0, 4, "Slot0 write full");
        axi_write_wait_check(32'h0000_0000, 32'hAA00_BB00, 4'b1010, RESP_OKAY,   0, 4, "Slot0 write WSTRB");
        axi_write_wait_check(32'h0000_0020, 32'hBAD0_0020, 4'b1111, RESP_SLVERR, 0, 4, "Slot0 OOB SLVERR");
        // Slot 1 CSR THRESHOLD + one-shot IRQ + W1C (single commit guaranteed!)
        axi_write_wait_check(32'h0000_0108, 32'd2,         4'b1111, RESP_OKAY,   0, 3, "Slot1 THRESHOLD=2");
        axi_write_wait_check(32'h0000_0100, 32'h0000_000D, 4'b0001, RESP_OKAY,   0, 3, "Slot1 one-shot+SOFT_RST");
        repeat (5) @(posedge aclk);
        check_1(irq_out, 1'b1, "Delayed CSR one-shot fired IRQ");
        axi_write_wait_check(32'h0000_0104, 32'h0000_0002, 4'b0001, RESP_OKAY,   0, 3, "Slot1 W1C clear");
        check_1(irq_out, 1'b0, "Delayed CSR W1C cleared IRQ once");
        // Slot 2 GPIO_OUT, GPIO_OE, SCRATCH, and RO GPIO_IN SLVERR
        ext_gpio_drive <= 32'hBEEF_0000;
        axi_write_wait_check(32'h0000_0200, 32'hCAFE_5678, 4'b1111, RESP_OKAY,   0, 5, "Slot2 GPIO_OUT");
        axi_write_wait_check(32'h0000_0204, 32'h0000_FFFF, 4'b1111, RESP_OKAY,   0, 5, "Slot2 GPIO_OE");
        axi_write_wait_check(32'h0000_020C, 32'hA5A5_1234, 4'b1111, RESP_OKAY,   0, 5, "Slot2 SCRATCH");
        axi_write_wait_check(32'h0000_0208, 32'h0000_0000, 4'b1111, RESP_SLVERR, 0, 5, "Slot2 RO GPIO_IN");

        // --------------------------------------------------------------------
        // Test 2: Delayed Read Responses & Unmapped 0-Wait DECERR
        // --------------------------------------------------------------------
        test_num = 2;
        $display("[WAIT TEST %0d] Delayed read responses, poison rejection & 0-wait DECERR", test_num);
        set_waits(8'd2, 8'd2, 8'd2, 8'd4, 8'd3, 8'd5);
        axi_read_wait_check(32'h0000_0000, 32'hAA22_BB44, RESP_OKAY,   0, 4, "Slot0 read RB0");
        axi_read_wait_check(32'h0000_0110, 32'hA410_0100, RESP_OKAY,   0, 3, "Slot1 read PERIPH_ID");
        axi_read_wait_check(32'h0000_0208, 32'hBEEF_5678, RESP_OKAY,   0, 5, "Slot2 read GPIO_IN sync");
        axi_read_wait_check(32'h0000_020C, 32'hA5A5_1234, RESP_OKAY,   0, 5, "Slot2 read SCRATCH");
        axi_read_wait_check(32'h0000_0214, 32'h0000_0000, RESP_SLVERR, 0, 5, "Slot2 OOB read SLVERR");
        // Unmapped address MUST bypass peripheral wait injectors and finish immediately
        axi_read_wait_check(32'h0000_0300, 32'hDEAD_BEEF, RESP_DECERR, 0, 0, "Unmapped read DECERR bypass");

        // --------------------------------------------------------------------
        // Test 3: Independent AW & W Handshakes Under Downstream Backpressure
        // --------------------------------------------------------------------
        test_num = 3;
        $display("[WAIT TEST %0d] Independent AW/W skew & stalled next-write under wait states", test_num);
        set_waits(8'd5, 8'd4, 8'd4, 8'd3, 8'd3, 8'd3);

        // 3a: AW arrives 4 cycles before W; bus mutated right after AW handshake
        s_axi_awaddr  <= 32'h0000_0004;
        s_axi_awvalid <= 1'b1;
        @(posedge aclk);
        while (!s_axi_awready) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_awaddr  <= 32'hBAD0_BAD0;
        repeat (4) @(posedge aclk);
        s_axi_wdata   <= 32'h2468_ACE0;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        s_axi_bready  <= 1'b1;
        @(posedge aclk);
        while (!s_axi_wready) @(posedge aclk);
        s_axi_wvalid  <= 1'b0;
        s_axi_wdata   <= 32'hBAD0_BAD0;
        while (!s_axi_bvalid) @(posedge aclk);
        check_2(s_axi_bresp, RESP_OKAY, "AW-first under wait BRESP");
        s_axi_bready <= 1'b0;
        @(posedge aclk);

        // 3b: W arrives 4 cycles before AW, while stalled next write sits on AW/W inputs
        s_axi_wdata  <= 32'h1357_9BDF;
        s_axi_wstrb  <= 4'b0111;
        s_axi_wvalid <= 1'b1;
        @(posedge aclk);
        while (!s_axi_wready) @(posedge aclk);
        s_axi_wvalid <= 1'b0;
        repeat (4) @(posedge aclk);
        s_axi_awaddr  <= 32'h0000_0004;
        s_axi_awvalid <= 1'b1;
        s_axi_bready  <= 1'b1;
        @(posedge aclk);
        while (!s_axi_awready) @(posedge aclk);
        s_axi_awvalid <= 1'b0;

        // Immediately present a queued 2nd write while 1st is stalled inside 5-cycle wait!
        @(posedge aclk);
        s_axi_awaddr  <= 32'h0000_0008;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'hAAAA_BBBB;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        while (!s_axi_bvalid) @(posedge aclk); // Finishes 1st write; queued 2nd waits safely
        check_2(s_axi_bresp, RESP_OKAY, "W-first under wait BRESP");
        while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        while (!s_axi_bvalid) @(posedge aclk);
        check_2(s_axi_bresp, RESP_OKAY, "Queued 2nd write BRESP");
        s_axi_bready <= 1'b0;
        @(posedge aclk);

        axi_read_wait_check(32'h0000_0004, 32'h2457_9BDF, RESP_OKAY, 0, 3, "Verify AW/W-first WSTRB RB1");
        axi_read_wait_check(32'h0000_0008, 32'hAAAA_BBBB, RESP_OKAY, 0, 3, "Verify queued write RB2");

        // --------------------------------------------------------------------
        // Test 4: Simultaneous Read & Write With Asymmetric Wait States
        // --------------------------------------------------------------------
        test_num = 4;
        $display("[WAIT TEST %0d] Concurrent read & write with asymmetric slot delays", test_num);

        // 4a: Slow Slot 0 write (wait=7) + Fast Slot 2 read (wait=1) -> R completes BEFORE B!
        set_waits(8'd7, 8'd1, 8'd1, 8'd1, 8'd1, 8'd1);
        s_axi_awaddr  <= 32'h0000_000C;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h7788_99AA;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        s_axi_araddr  <= 32'h0000_020C;
        s_axi_arvalid <= 1'b1;
        s_axi_bready  <= 1'b1;
        s_axi_rready  <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready && s_axi_arready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        s_axi_arvalid <= 1'b0;
        begin : race_a
            reg got_b, got_r;
            got_b = 1'b0; got_r = 1'b0;
            while (!got_b || !got_r) begin
                @(posedge aclk);
                if (s_axi_rvalid && s_axi_rready) begin
                    if (got_b) begin
                        $display("[FAIL] t=%0t Fast R expected before slow B!", $time);
                        err_count = err_count + 1;
                    end
                    check_32(s_axi_rdata, 32'hA5A5_1234, "Race A RDATA");
                    got_r = 1'b1;
                end
                if (s_axi_bvalid && s_axi_bready) begin
                    got_b = 1'b1;
                end
            end
        end
        s_axi_bready <= 1'b0; s_axi_rready <= 1'b0;

        // 4b: Fast Slot 2 write (wait=1) + Slow Slot 0 read (wait=7) -> B completes BEFORE R!
        set_waits(8'd1, 8'd1, 8'd1, 8'd7, 8'd1, 8'd1);
        s_axi_awaddr  <= 32'h0000_020C;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h5566_7788;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        s_axi_araddr  <= 32'h0000_000C;
        s_axi_arvalid <= 1'b1;
        s_axi_bready  <= 1'b1;
        s_axi_rready  <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready && s_axi_arready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        s_axi_arvalid <= 1'b0;
        begin : race_b
            reg got_b, got_r;
            got_b = 1'b0; got_r = 1'b0;
            while (!got_b || !got_r) begin
                @(posedge aclk);
                if (s_axi_bvalid && s_axi_bready) begin
                    if (got_r) begin
                        $display("[FAIL] t=%0t Fast B expected before slow R!", $time);
                        err_count = err_count + 1;
                    end
                    got_b = 1'b1;
                end
                if (s_axi_rvalid && s_axi_rready) begin
                    check_32(s_axi_rdata, 32'h7788_99AA, "Race B RDATA");
                    got_r = 1'b1;
                end
            end
        end
        s_axi_bready <= 1'b0; s_axi_rready <= 1'b0;

        // 4c: Same-register simultaneous read+write with equal 4-cycle waits -> pre-write data!
        set_waits(8'd4, 8'd4, 8'd4, 8'd4, 8'd4, 8'd4);
        s_axi_awaddr  <= 32'h0000_000C;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'hDECA_FBAD;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        s_axi_araddr  <= 32'h0000_000C;
        s_axi_arvalid <= 1'b1;
        s_axi_bready  <= 1'b1;
        s_axi_rready  <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready && s_axi_arready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0; s_axi_wvalid <= 1'b0; s_axi_arvalid <= 1'b0;
        while (!s_axi_rvalid) @(posedge aclk);
        check_32(s_axi_rdata, 32'h7788_99AA, "Same-reg wait R/W pre-write value");
        @(posedge aclk);
        s_axi_bready <= 1'b0; s_axi_rready <= 1'b0;
        axi_read_wait_check(32'h0000_000C, 32'hDECA_FBAD, RESP_OKAY, 0, 4, "Post-simul new RB3");

        // --------------------------------------------------------------------
        // Test 5: Combined Downstream Wait States + BREADY / RREADY Stalls
        // --------------------------------------------------------------------
        test_num = 5;
        $display("[WAIT TEST %0d] Peripheral wait states + BREADY/RREADY stalls", test_num);
        set_waits(8'd4, 8'd5, 8'd6, 8'd5, 8'd4, 8'd6);
        axi_write_wait_check(32'h0000_0010, 32'hABCD_9876, 4'b1111, RESP_OKAY, 11, 4, "Wait4 + BREADY stall11");
        axi_read_wait_check (32'h0000_0010, 32'hABCD_9876, RESP_OKAY, 11, 5, "Wait5 + RREADY stall11");

        // --------------------------------------------------------------------
        // Test 6: Asynchronous Reset During Active Wait States & Stalled Responses
        // --------------------------------------------------------------------
        test_num = 6;
        $display("[WAIT TEST %0d] Async reset mid-wait-state & recovery", test_num);
        set_waits(8'd8, 8'd8, 8'd8, 8'd8, 8'd8, 8'd8);
        s_axi_awaddr  <= 32'h0000_0014;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'hDEAD_9999;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        s_axi_araddr  <= 32'h0000_0200;
        s_axi_arvalid <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready && s_axi_arready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0; s_axi_wvalid <= 1'b0; s_axi_arvalid <= 1'b0;
        // Let both sit inside downstream wait states (reg_wr_en=1, reg_rd_en=1, ready=0)
        repeat (3) @(posedge aclk);
        check_1(dbg_reg_wr_en, 1'b1, "WR inside wait before reset");
        check_1(dbg_reg_rd_en, 1'b1, "RD inside wait before reset");

        // Assert reset mid-wait asynchronously
        #2;
        aresetn = 1'b0;
        #1;
        check_1(dbg_reg_wr_en, 1'b0, "reg_wr_en cleared async");
        check_1(dbg_reg_rd_en, 1'b0, "reg_rd_en cleared async");
        check_1(s_axi_bvalid,  1'b0, "BVALID cleared async");
        check_1(s_axi_rvalid,  1'b0, "RVALID cleared async");
        apply_reset(3);

        // Recover with active waits across all 3 slots
        set_waits(8'd2, 8'd2, 8'd2, 8'd2, 8'd2, 8'd2);
        axi_read_wait_check (32'h0000_0014, 32'h0000_0000, RESP_OKAY, 0, 2, "Post-reset RB5 clean");
        axi_read_wait_check (32'h0000_0108, 32'h0000_000F, RESP_OKAY, 0, 2, "Post-reset CSR THRESHOLD");
        axi_write_wait_check(32'h0000_020C, 32'h55AA_33CC, 4'b1111, RESP_OKAY, 0, 2, "Post-reset GPIO SCRATCH wr");
        axi_read_wait_check (32'h0000_020C, 32'h55AA_33CC, RESP_OKAY, 0, 2, "Post-reset GPIO SCRATCH rd");

        // --------------------------------------------------------------------
        // Test 7: Concurrent Randomized Stress Under Asymmetric Wait States
        // --------------------------------------------------------------------
        test_num = 7;
        $display("[WAIT TEST %0d] Randomized concurrent R/W under wait states (120W + 120R)", test_num);
        set_waits(8'd3, 8'd2, 8'd4, 8'd2, 8'd4, 8'd1);
        for (k = 0; k < 120; k = k + 1) begin
            begin : rand_pair
                reg [31:0] wa, ra, wd;
                reg [3:0]  ws;
                integer b_stall, r_stall, skew_mode;
                integer wr_done_f, rd_done_f, aw_sent, w_sent, ar_sent;

                case (rand_range(0, 3))
                    0: wa = 32'h0000_0000 + (rand_range(0, 9) * 4); // reg_bank + OOB
                    1: wa = 32'h0000_0100 + (rand_range(0, 5) * 4); // CSR + RO
                    2: wa = 32'h0000_0200 + (rand_range(0, 4) * 4); // GPIO + RO
                    default: wa = 32'h0000_0300 + (rand_range(0, 3) * 4); // DECERR
                endcase
                case (rand_range(0, 3))
                    0: ra = 32'h0000_0000 + (rand_range(0, 9) * 4);
                    1: ra = 32'h0000_0100 + (rand_range(0, 5) * 4);
                    2: ra = 32'h0000_0200 + (rand_range(0, 4) * 4);
                    default: ra = 32'h0000_0300;
                endcase
                if (wa == 32'h0000_0108) wd = rand_range(0, 10);
                else if (wa == 32'h0000_0100) wd = rand_range(0, 15);
                else wd = $random(seed);

                case (rand_range(0, 5))
                    0: ws = 4'b1111;
                    1: ws = 4'b0001;
                    2: ws = 4'b0010;
                    3: ws = 4'b0100;
                    4: ws = 4'b1000;
                    default: ws = 4'b0000;
                endcase

                if ((k % 15) == 0) begin
                    ext_gpio_drive <= $random(seed);
                end

                skew_mode = k % 3; // 0=simul, 1=AW-first, 2=W-first
                b_stall   = (k % 10 == 0) ? 10 : rand_range(0, 3);
                r_stall   = (k % 12 == 0) ? 10 : rand_range(0, 3);

                wr_done_f = 0; rd_done_f = 0;
                aw_sent = 0; w_sent = 0; ar_sent = 0;

                s_axi_awaddr  <= wa; s_axi_awprot <= rand_range(0, 7);
                s_axi_wdata   <= wd; s_axi_wstrb  <= ws;
                s_axi_araddr  <= ra; s_axi_arprot <= rand_range(0, 7);
                s_axi_awvalid <= (skew_mode != 2);
                s_axi_wvalid  <= (skew_mode != 1);
                s_axi_arvalid <= 1'b1;
                s_axi_bready  <= (b_stall == 0);
                s_axi_rready  <= (r_stall == 0);

                while (!wr_done_f || !rd_done_f) begin
                    @(posedge aclk);
                    if (s_axi_awvalid && s_axi_awready) begin
                        s_axi_awvalid <= 1'b0;
                        aw_sent = 1;
                    end
                    if (s_axi_wvalid && s_axi_wready) begin
                        s_axi_wvalid <= 1'b0;
                        w_sent = 1;
                    end
                    if (skew_mode == 1 && aw_sent && !w_sent && !s_axi_wvalid)
                        s_axi_wvalid <= 1'b1;
                    if (skew_mode == 2 && w_sent && !aw_sent && !s_axi_awvalid)
                        s_axi_awvalid <= 1'b1;
                    if (s_axi_arvalid && s_axi_arready) begin
                        s_axi_arvalid <= 1'b0;
                        ar_sent = 1;
                    end

                    if (s_axi_bvalid) begin
                        if (b_stall > 0) begin
                            b_stall = b_stall - 1;
                            s_axi_bready <= (b_stall == 0);
                        end else if (s_axi_bready) begin
                            s_axi_bready <= 1'b0;
                            wr_done_f = 1;
                        end
                    end
                    if (s_axi_rvalid) begin
                        if (r_stall > 0) begin
                            r_stall = r_stall - 1;
                            s_axi_rready <= (r_stall == 0);
                        end else if (s_axi_rready) begin
                            s_axi_rready <= 1'b0;
                            rd_done_f = 1;
                        end
                    end
                end
                @(posedge aclk);
            end
        end

        // --------------------------------------------------------------------
        // Test 8: Hung-Peripheral Timeout & Missing-Transaction Diagnostics
        // --------------------------------------------------------------------
        test_num = 8;
        $display("[WAIT TEST %0d] Hung-peripheral timeout & missing-transaction diagnostics", test_num);
        // 8a: Hang Slot 0 write indefinitely -> watchdog (16 cycles) must fire!
        wd_prev_miss = wd_missing;
        cfg_wr_hang <= 3'b001;
        s_axi_awaddr <= 32'h0000_0000; s_axi_awvalid <= 1'b1;
        s_axi_wdata  <= 32'hDEAD_0001; s_axi_wstrb   <= 4'b1111; s_axi_wvalid <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0; s_axi_wvalid <= 1'b0;
        repeat (20) @(posedge aclk);
        if (wd_missing <= wd_prev_miss) begin
            $display("[FAIL] Watchdog did not catch hung Slot 0 write!");
            err_count = err_count + 1;
        end
        cfg_wr_hang <= 3'b000;
        apply_reset(3);

        // 8b: Hang Slot 2 read indefinitely -> watchdog + check_quiescent must fire!
        wd_prev_miss = wd_missing;
        cfg_rd_hang <= 3'b100;
        s_axi_araddr <= 32'h0000_020C; s_axi_arvalid <= 1'b1;
        @(posedge aclk);
        while (!s_axi_arready) @(posedge aclk);
        s_axi_arvalid <= 1'b0;
        repeat (20) @(posedge aclk);
        if (wd_missing <= wd_prev_miss) begin
            $display("[FAIL] Watchdog did not catch hung Slot 2 read!");
            err_count = err_count + 1;
        end
        u_sb_watchdog.check_quiescent(sb_pend_errs);
        if (sb_pend_errs == 0) begin
            $display("[FAIL] check_quiescent did not catch pending hung read!");
            err_count = err_count + 1;
        end
        cfg_rd_hang <= 3'b000;
        apply_reset(3);

        // Final clean post-hang verification + scoreboard quiescence check
        set_waits(8'd1, 8'd1, 8'd1, 8'd1, 8'd1, 8'd1);
        axi_write_wait_check(32'h0000_0000, 32'hFACE_B00C, 4'b1111, RESP_OKAY, 0, 1, "Post-hang RB0 wr");
        axi_read_wait_check (32'h0000_0000, 32'hFACE_B00C, RESP_OKAY, 0, 1, "Post-hang RB0 rd");

        @(posedge aclk);
        u_scoreboard.check_quiescent(sb_pend_errs);
        u_cov.print_coverage_report(missed_cov_bins);

        $display("  Observed Downstream Wait Cycles : wr_wait=%0d, rd_wait=%0d",
                 observed_wr_wait_cycles, observed_rd_wait_cycles);
        $display("  Main Scoreboard Summary         : wr=%0d, rd=%0d, mismatches=%0d, missing=%0d, unexp=%0d",
                 sb_wr_txns, sb_rd_txns, sb_mismatches, sb_missing, sb_unexp);
        $display("  Watchdog Diagnostic Catches     : missing_catches=%0d", wd_missing);

        if (err_count == 0 && proto_violations == 0 &&
            sb_mismatches == 0 && sb_missing == 0 && sb_unexp == 0 &&
            sb_pend_errs == 0 &&
            observed_wr_wait_cycles > 0 && observed_rd_wait_cycles > 0) begin
            $display("============================================================");
            $display("WAIT TESTS PASSED (tb_axi4_lite_soc_wait): 0 errors across 8 tests (%0d cycles, wr=%0d rd=%0d).",
                     proto_cycles, sb_wr_txns, sb_rd_txns);
            $display("============================================================");
        end else begin
            $display("============================================================");
            $display("WAIT TESTS FAILED (tb_axi4_lite_soc_wait): err=%0d proto=%0d sb=%0d/%0d/%0d pend=%0d.",
                     err_count, proto_violations, sb_mismatches, sb_missing, sb_unexp, sb_pend_errs);
            $display("============================================================");
        end
        $finish;
    end

endmodule
