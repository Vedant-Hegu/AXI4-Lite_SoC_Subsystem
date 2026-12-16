// ============================================================================
// Testbench   : tb_axi4_lite_slave_if
// Description : Self-checking testbench for axi4_lite_slave_if.
//               Tests reset, simultaneous AW+W, AW-before-W, W-before-AW,
//               BREADY/RREADY backpressure stability, internal wait states,
//               OKAY/SLVERR/DECERR/EXOKAY response handling, simultaneous
//               read+write concurrency, and mid-transaction reset recovery.
// ============================================================================

`timescale 1ns / 1ps

module tb_axi4_lite_slave_if;

    localparam ADDR_WIDTH = 32;
    localparam DATA_WIDTH = 32;
    localparam STRB_WIDTH = 4;

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_EXOKAY = 2'b01;
    localparam [1:0] RESP_SLVERR = 2'b10;
    localparam [1:0] RESP_DECERR = 2'b11;

    // Clock & Reset
    reg                   aclk;
    reg                   aresetn;

    // AXI4-Lite Master-Driven Signals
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

    // Internal Register Bus
    wire                  reg_wr_en;
    reg                   reg_wr_ready;
    wire [ADDR_WIDTH-1:0] reg_wr_addr;
    wire [DATA_WIDTH-1:0] reg_wr_data;
    wire [STRB_WIDTH-1:0] reg_wr_strb;
    wire [2:0]            reg_wr_prot;
    reg  [1:0]            reg_wr_resp;

    wire                  reg_rd_en;
    reg                   reg_rd_ready;
    wire [ADDR_WIDTH-1:0] reg_rd_addr;
    wire [2:0]            reg_rd_prot;
    reg  [DATA_WIDTH-1:0] reg_rd_data;
    reg  [1:0]            reg_rd_resp;

    // Mock Internal Peripheral Controls & Observation Registers
    integer               cfg_wr_wait_cycles;
    integer               cfg_rd_wait_cycles;
    reg  [1:0]            cfg_wr_resp;
    reg  [DATA_WIDTH-1:0] cfg_rd_data;
    reg  [1:0]            cfg_rd_resp;

    integer               wr_wait_cnt;
    integer               rd_wait_cnt;

    integer               obs_wr_count;
    reg  [ADDR_WIDTH-1:0] obs_wr_addr;
    reg  [DATA_WIDTH-1:0] obs_wr_data;
    reg  [STRB_WIDTH-1:0] obs_wr_strb;
    reg  [2:0]            obs_wr_prot;

    integer               obs_rd_count;
    reg  [ADDR_WIDTH-1:0] obs_rd_addr;
    reg  [2:0]            obs_rd_prot;

    // Test accounting
    integer     err_count;
    integer     test_num;
    wire [31:0] proto_violations;
    wire [31:0] proto_cycles;

    // Protocol monitor previous-cycle registers
    reg                   mon_aresetn_d;
    reg                   mon_bvalid_d;
    reg                   mon_bready_d;
    reg  [1:0]            mon_bresp_d;
    reg                   mon_rvalid_d;
    reg                   mon_rready_d;
    reg  [DATA_WIDTH-1:0] mon_rdata_d;
    reg  [1:0]            mon_rresp_d;
    reg                   mon_wr_en_d;
    reg                   mon_wr_ready_d;
    reg  [ADDR_WIDTH-1:0] mon_wr_addr_d;
    reg  [DATA_WIDTH-1:0] mon_wr_data_d;
    reg  [STRB_WIDTH-1:0] mon_wr_strb_d;
    reg  [2:0]            mon_wr_prot_d;
    reg                   mon_rd_en_d;
    reg                   mon_rd_ready_d;
    reg  [ADDR_WIDTH-1:0] mon_rd_addr_d;
    reg  [2:0]            mon_rd_prot_d;

    // ------------------------------------------------------------------------
    // DUT Instantiation
    // ------------------------------------------------------------------------
    axi4_lite_slave_if #(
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
        .reg_wr_en    (reg_wr_en),
        .reg_wr_ready (reg_wr_ready),
        .reg_wr_addr  (reg_wr_addr),
        .reg_wr_data  (reg_wr_data),
        .reg_wr_strb  (reg_wr_strb),
        .reg_wr_prot  (reg_wr_prot),
        .reg_wr_resp  (reg_wr_resp),
        .reg_rd_en    (reg_rd_en),
        .reg_rd_ready (reg_rd_ready),
        .reg_rd_addr  (reg_rd_addr),
        .reg_rd_prot  (reg_rd_prot),
        .reg_rd_data  (reg_rd_data),
        .reg_rd_resp  (reg_rd_resp)
    );

    axi4_lite_protocol_monitor #(
        .ADDR_WIDTH        (ADDR_WIDTH),
        .DATA_WIDTH        (DATA_WIDTH),
        .MAX_OUTSTANDING_WR(1),
        .MAX_OUTSTANDING_RD(1),
        .NAME              ("SLAVE_IF_MON")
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

    // ------------------------------------------------------------------------
    // Clock Generator (100 MHz / 10 ns period)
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
    // Mock Peripheral Behavior (supports configurable wait states)
    // ------------------------------------------------------------------------
    always @(*) begin
        reg_wr_ready = (reg_wr_en && (wr_wait_cnt >= cfg_wr_wait_cycles));
        reg_wr_resp  = cfg_wr_resp;
        reg_rd_ready = (reg_rd_en && (rd_wait_cnt >= cfg_rd_wait_cycles));
        reg_rd_data  = cfg_rd_data;
        reg_rd_resp  = cfg_rd_resp;
    end

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            wr_wait_cnt  <= 0;
            rd_wait_cnt  <= 0;
            obs_wr_count <= 0;
            obs_wr_addr  <= 32'd0;
            obs_wr_data  <= 32'd0;
            obs_wr_strb  <= 4'd0;
            obs_wr_prot  <= 3'd0;
            obs_rd_count <= 0;
            obs_rd_addr  <= 32'd0;
            obs_rd_prot  <= 3'd0;
        end else begin
            // Write side wait-state counter and transaction capture
            if (reg_wr_en) begin
                if (reg_wr_ready) begin
                    obs_wr_count <= obs_wr_count + 1;
                    obs_wr_addr  <= reg_wr_addr;
                    obs_wr_data  <= reg_wr_data;
                    obs_wr_strb  <= reg_wr_strb;
                    obs_wr_prot  <= reg_wr_prot;
                    wr_wait_cnt  <= 0;
                end else begin
                    wr_wait_cnt <= wr_wait_cnt + 1;
                end
            end else begin
                wr_wait_cnt <= 0;
            end

            // Read side wait-state counter and transaction capture
            if (reg_rd_en) begin
                if (reg_rd_ready) begin
                    obs_rd_count <= obs_rd_count + 1;
                    obs_rd_addr  <= reg_rd_addr;
                    obs_rd_prot  <= reg_rd_prot;
                    rd_wait_cnt  <= 0;
                end else begin
                    rd_wait_cnt <= rd_wait_cnt + 1;
                end
            end else begin
                rd_wait_cnt <= 0;
            end
        end
    end

    // ------------------------------------------------------------------------
    // Continuous AXI4-Lite & Internal Wait-State Stability Monitor
    // ------------------------------------------------------------------------
    always @(posedge aclk) begin
        mon_aresetn_d  <= aresetn;
        mon_bvalid_d   <= s_axi_bvalid;
        mon_bready_d   <= s_axi_bready;
        mon_bresp_d    <= s_axi_bresp;
        mon_rvalid_d   <= s_axi_rvalid;
        mon_rready_d   <= s_axi_rready;
        mon_rdata_d    <= s_axi_rdata;
        mon_rresp_d    <= s_axi_rresp;
        mon_wr_en_d    <= reg_wr_en;
        mon_wr_ready_d <= reg_wr_ready;
        mon_wr_addr_d  <= reg_wr_addr;
        mon_wr_data_d  <= reg_wr_data;
        mon_wr_strb_d  <= reg_wr_strb;
        mon_wr_prot_d  <= reg_wr_prot;
        mon_rd_en_d    <= reg_rd_en;
        mon_rd_ready_d <= reg_rd_ready;
        mon_rd_addr_d  <= reg_rd_addr;
        mon_rd_prot_d  <= reg_rd_prot;

        if (!aresetn) begin
            if (s_axi_bvalid !== 1'b0 || s_axi_rvalid !== 1'b0 ||
                reg_wr_en !== 1'b0 || reg_rd_en !== 1'b0) begin
                $display("[ERROR] t=%0t Reset active but valid/en asserted! bvalid=%b rvalid=%b wr_en=%b rd_en=%b",
                         $time, s_axi_bvalid, s_axi_rvalid, reg_wr_en, reg_rd_en);
                err_count = err_count + 1;
            end
        end else if (mon_aresetn_d) begin
            // Check internal write request & payload stability across wait states
            if (mon_wr_en_d && !mon_wr_ready_d) begin
                if (reg_wr_en !== 1'b1) begin
                    $display("[ERROR] t=%0t reg_wr_en dropped while reg_wr_ready=0!", $time);
                    err_count = err_count + 1;
                end
                if (reg_wr_addr !== mon_wr_addr_d || reg_wr_data !== mon_wr_data_d ||
                    reg_wr_strb !== mon_wr_strb_d || reg_wr_prot !== mon_wr_prot_d) begin
                    $display("[ERROR] t=%0t Internal write payload changed during wait state!", $time);
                    err_count = err_count + 1;
                end
                if (s_axi_bvalid !== 1'b0) begin
                    $display("[ERROR] t=%0t BVALID asserted before reg_wr_ready!", $time);
                    err_count = err_count + 1;
                end
            end

            // Check internal read request & address stability across wait states
            if (mon_rd_en_d && !mon_rd_ready_d) begin
                if (reg_rd_en !== 1'b1) begin
                    $display("[ERROR] t=%0t reg_rd_en dropped while reg_rd_ready=0!", $time);
                    err_count = err_count + 1;
                end
                if (reg_rd_addr !== mon_rd_addr_d || reg_rd_prot !== mon_rd_prot_d) begin
                    $display("[ERROR] t=%0t Internal read addr/prot changed during wait state!", $time);
                    err_count = err_count + 1;
                end
                if (s_axi_rvalid !== 1'b0) begin
                    $display("[ERROR] t=%0t RVALID asserted before reg_rd_ready!", $time);
                    err_count = err_count + 1;
                end
            end

            // Check B channel stability under backpressure
            if (mon_bvalid_d && !mon_bready_d) begin
                if (s_axi_bvalid !== 1'b1) begin
                    $display("[ERROR] t=%0t BVALID dropped while BREADY=0!", $time);
                    err_count = err_count + 1;
                end
                if (s_axi_bresp !== mon_bresp_d) begin
                    $display("[ERROR] t=%0t BRESP changed (%b -> %b) while BVALID=1 & BREADY=0!",
                             $time, mon_bresp_d, s_axi_bresp);
                    err_count = err_count + 1;
                end
            end

            // Check R channel stability under backpressure
            if (mon_rvalid_d && !mon_rready_d) begin
                if (s_axi_rvalid !== 1'b1) begin
                    $display("[ERROR] t=%0t RVALID dropped while RREADY=0!", $time);
                    err_count = err_count + 1;
                end
                if (s_axi_rdata !== mon_rdata_d) begin
                    $display("[ERROR] t=%0t RDATA changed (%h -> %h) while RVALID=1 & RREADY=0!",
                             $time, mon_rdata_d, s_axi_rdata);
                    err_count = err_count + 1;
                end
                if (s_axi_rresp !== mon_rresp_d) begin
                    $display("[ERROR] t=%0t RRESP changed (%b -> %b) while RVALID=1 & RREADY=0!",
                             $time, mon_rresp_d, s_axi_rresp);
                    err_count = err_count + 1;
                end
            end

            // EXOKAY is illegal in AXI4-Lite
            if (s_axi_bvalid && (s_axi_bresp === RESP_EXOKAY)) begin
                $display("[ERROR] t=%0t Illegal AXI4-Lite BRESP=EXOKAY!", $time);
                err_count = err_count + 1;
            end
            if (s_axi_rvalid && (s_axi_rresp === RESP_EXOKAY)) begin
                $display("[ERROR] t=%0t Illegal AXI4-Lite RRESP=EXOKAY!", $time);
                err_count = err_count + 1;
            end
        end
    end

    // ------------------------------------------------------------------------
    // Assertion Helper Tasks
    // ------------------------------------------------------------------------
    task check_eq_32;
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

    task check_eq_1;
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

    task check_eq_2;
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

    task check_eq_4;
        input [3:0] got;
        input [3:0] exp;
        input [8*64-1:0] msg;
        begin
            if (got !== exp) begin
                $display("[FAIL] t=%0t %0s | got=%b exp=%b", $time, msg, got, exp);
                err_count = err_count + 1;
            end
        end
    endtask

    // Task: Reset DUT cleanly
    task apply_reset;
        input integer cycles;
        integer i;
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
            for (i = 0; i < cycles; i = i + 1) @(posedge aclk);
            // Verify READY signals are low during reset
            check_eq_1(s_axi_awready, 1'b0, "AWREADY low during reset");
            check_eq_1(s_axi_wready,  1'b0, "WREADY low during reset");
            check_eq_1(s_axi_arready, 1'b0, "ARREADY low during reset");
            aresetn <= 1'b1;
            @(posedge aclk);
            @(posedge aclk);
            check_eq_1(s_axi_awready, 1'b1, "AWREADY high after reset");
            check_eq_1(s_axi_wready,  1'b1, "WREADY high after reset");
            check_eq_1(s_axi_arready, 1'b1, "ARREADY high after reset");
        end
    endtask

    // Task: Send AW channel only
    task send_aw;
        input [ADDR_WIDTH-1:0] addr;
        input [2:0]            prot;
        begin
            s_axi_awaddr  <= addr;
            s_axi_awprot  <= prot;
            s_axi_awvalid <= 1'b1;
            @(posedge aclk);
            while (!s_axi_awready) @(posedge aclk);
            s_axi_awvalid <= 1'b0;
        end
    endtask

    // Task: Send W channel only
    task send_w;
        input [DATA_WIDTH-1:0] data;
        input [STRB_WIDTH-1:0] strb;
        begin
            s_axi_wdata  <= data;
            s_axi_wstrb  <= strb;
            s_axi_wvalid <= 1'b1;
            @(posedge aclk);
            while (!s_axi_wready) @(posedge aclk);
            s_axi_wvalid <= 1'b0;
        end
    endtask

    // Task: Wait for BVALID with optional stall cycles and check BRESP
    task recv_b;
        input integer          stall_cycles;
        input [1:0]            exp_resp;
        integer k;
        begin
            s_axi_bready <= 1'b0;
            @(posedge aclk);
            while (!s_axi_bvalid) @(posedge aclk);
            for (k = 0; k < stall_cycles; k = k + 1) begin
                check_eq_1(s_axi_bvalid, 1'b1, "BVALID held during BREADY=0 stall");
                check_eq_2(s_axi_bresp, exp_resp, "BRESP stable during BREADY=0 stall");
                check_eq_1(s_axi_awready, 1'b0, "AWREADY blocked during BVALID");
                check_eq_1(s_axi_wready,  1'b0, "WREADY blocked during BVALID");
                @(posedge aclk);
            end
            s_axi_bready <= 1'b1;
            @(posedge aclk);
            check_eq_1(s_axi_bvalid, 1'b1, "BVALID valid on B handshake");
            check_eq_2(s_axi_bresp, exp_resp, "BRESP matches expected on B handshake");
            s_axi_bready <= 1'b0;
            @(posedge aclk);
        end
    endtask

    // Task: Perform complete read transaction with optional RREADY stall
    task axi_read_check;
        input [ADDR_WIDTH-1:0] addr;
        input [2:0]            prot;
        input integer          stall_cycles;
        input [DATA_WIDTH-1:0] exp_data;
        input [1:0]            exp_resp;
        input                  corrupt_mock_during_stall;
        integer k;
        begin
            s_axi_araddr  <= addr;
            s_axi_arprot  <= prot;
            s_axi_arvalid <= 1'b1;
            s_axi_rready  <= 1'b0;
            @(posedge aclk);
            while (!s_axi_arready) @(posedge aclk);
            s_axi_arvalid <= 1'b0;

            @(posedge aclk);
            while (!s_axi_rvalid) @(posedge aclk);

            if (corrupt_mock_during_stall) begin
                cfg_rd_data <= 32'hBAAD_F00D;
                cfg_rd_resp <= RESP_SLVERR;
            end

            for (k = 0; k < stall_cycles; k = k + 1) begin
                check_eq_1(s_axi_rvalid, 1'b1, "RVALID held during RREADY=0 stall");
                check_eq_32(s_axi_rdata, exp_data, "RDATA stable during RREADY=0 stall");
                check_eq_2(s_axi_rresp, exp_resp, "RRESP stable during RREADY=0 stall");
                check_eq_1(s_axi_arready, 1'b0, "ARREADY blocked during RVALID");
                @(posedge aclk);
            end

            s_axi_rready <= 1'b1;
            @(posedge aclk);
            check_eq_1(s_axi_rvalid, 1'b1, "RVALID valid on R handshake");
            check_eq_32(s_axi_rdata, exp_data, "RDATA matches expected on R handshake");
            check_eq_2(s_axi_rresp, exp_resp, "RRESP matches expected on R handshake");
            s_axi_rready <= 1'b0;
            @(posedge aclk);
        end
    endtask

    // ------------------------------------------------------------------------
    // Main Directed & Edge-Case Test Sequence
    // ------------------------------------------------------------------------
    integer prev_wr_cnt;
    integer prev_rd_cnt;
    integer c;

    initial begin
        $dumpfile("sim/tb_axi4_lite_slave_if.vcd");
        $dumpvars(0, tb_axi4_lite_slave_if);

        err_count          = 0;
        test_num           = 0;
        aresetn            = 1'b0;
        s_axi_awaddr       = 32'd0;
        s_axi_awprot       = 3'd0;
        s_axi_awvalid      = 1'b0;
        s_axi_wdata        = 32'd0;
        s_axi_wstrb        = 4'd0;
        s_axi_wvalid       = 1'b0;
        s_axi_bready       = 1'b0;
        s_axi_araddr       = 32'd0;
        s_axi_arprot       = 3'd0;
        s_axi_arvalid      = 1'b0;
        s_axi_rready       = 1'b0;
        cfg_wr_wait_cycles = 0;
        cfg_rd_wait_cycles = 0;
        cfg_wr_resp        = RESP_OKAY;
        cfg_rd_data        = 32'h0000_0000;
        cfg_rd_resp        = RESP_OKAY;

        mon_aresetn_d      = 1'b0;
        mon_bvalid_d       = 1'b0;
        mon_bready_d       = 1'b0;
        mon_bresp_d        = 2'b00;
        mon_rvalid_d       = 1'b0;
        mon_rready_d       = 1'b0;
        mon_rdata_d        = 32'd0;
        mon_rresp_d        = 2'b00;
        mon_wr_en_d        = 1'b0;
        mon_wr_ready_d     = 1'b0;
        mon_wr_addr_d      = 32'd0;
        mon_wr_data_d      = 32'd0;
        mon_wr_strb_d      = 4'd0;
        mon_wr_prot_d      = 3'd0;
        mon_rd_en_d        = 1'b0;
        mon_rd_ready_d     = 1'b0;
        mon_rd_addr_d      = 32'd0;
        mon_rd_prot_d      = 3'd0;

        // --------------------------------------------------------------------
        // Test 1: Reset Initialization
        // --------------------------------------------------------------------
        test_num = 1;
        $display("[TEST %0d] Reset initialization", test_num);
        @(posedge aclk);
        apply_reset(4);

        // --------------------------------------------------------------------
        // Test 2: Simultaneous AW + W Write
        // --------------------------------------------------------------------
        test_num = 2;
        $display("[TEST %0d] Simultaneous AW + W write", test_num);
        prev_wr_cnt   = obs_wr_count;
        cfg_wr_resp   <= RESP_OKAY;
        s_axi_awaddr  <= 32'h0000_0014;
        s_axi_awprot  <= 3'b010;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h1234_5678;
        s_axi_wstrb   <= 4'b1101;
        s_axi_wvalid  <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        recv_b(0, RESP_OKAY);
        check_eq_32(obs_wr_count, prev_wr_cnt + 1, "Simultaneous AW+W write count");
        check_eq_32(obs_wr_addr, 32'h0000_0014, "Simultaneous AW+W addr");
        check_eq_32(obs_wr_data, 32'h1234_5678, "Simultaneous AW+W data");
        check_eq_4 (obs_wr_strb, 4'b1101,       "Simultaneous AW+W strb");
        check_eq_32({29'd0, obs_wr_prot}, 32'd2, "Simultaneous AW+W prot");

        // --------------------------------------------------------------------
        // Test 3: AW before W (with multi-cycle delay & AWADDR bus change)
        // --------------------------------------------------------------------
        test_num = 3;
        $display("[TEST %0d] AW arrives before W", test_num);
        prev_wr_cnt = obs_wr_count;
        send_aw(32'h0000_0108, 3'b001);
        // Change AWADDR to junk while waiting for W; verify AWREADY=0, WREADY=1
        s_axi_awaddr <= 32'hFFFF_FFFF;
        for (c = 0; c < 3; c = c + 1) begin
            @(posedge aclk);
            check_eq_1(s_axi_awready, 1'b0, "AWREADY stays 0 while AW buffered");
            check_eq_1(s_axi_wready,  1'b1, "WREADY stays 1 waiting for W");
            check_eq_1(reg_wr_en,     1'b0, "reg_wr_en stays 0 before W arrives");
        end
        send_w(32'hA5A5_5A5A, 4'b0011);
        recv_b(0, RESP_OKAY);
        check_eq_32(obs_wr_count, prev_wr_cnt + 1, "AW-first write count");
        check_eq_32(obs_wr_addr, 32'h0000_0108, "AW-first preserved latched addr");
        check_eq_32(obs_wr_data, 32'hA5A5_5A5A, "AW-first data");
        check_eq_4 (obs_wr_strb, 4'b0011,       "AW-first strb");

        // --------------------------------------------------------------------
        // Test 4: W before AW (with multi-cycle delay & WDATA bus change)
        // --------------------------------------------------------------------
        test_num = 4;
        $display("[TEST %0d] W arrives before AW", test_num);
        prev_wr_cnt = obs_wr_count;
        send_w(32'hDEAD_C0DE, 4'b1010);
        // Change WDATA/WSTRB to junk while waiting for AW; verify WREADY=0, AWREADY=1
        s_axi_wdata <= 32'h0000_0000;
        s_axi_wstrb <= 4'b0000;
        for (c = 0; c < 3; c = c + 1) begin
            @(posedge aclk);
            check_eq_1(s_axi_wready,  1'b0, "WREADY stays 0 while W buffered");
            check_eq_1(s_axi_awready, 1'b1, "AWREADY stays 1 waiting for AW");
            check_eq_1(reg_wr_en,     1'b0, "reg_wr_en stays 0 before AW arrives");
        end
        send_aw(32'h0000_020C, 3'b100);
        recv_b(0, RESP_OKAY);
        check_eq_32(obs_wr_count, prev_wr_cnt + 1, "W-first write count");
        check_eq_32(obs_wr_addr, 32'h0000_020C, "W-first addr");
        check_eq_32(obs_wr_data, 32'hDEAD_C0DE, "W-first preserved latched data");
        check_eq_4 (obs_wr_strb, 4'b1010,       "W-first preserved latched strb");

        // --------------------------------------------------------------------
        // Test 5: BREADY Backpressure + Queued Next Write Stalled Safely
        // --------------------------------------------------------------------
        test_num = 5;
        $display("[TEST %0d] BREADY backpressure stability", test_num);
        cfg_wr_resp   <= RESP_SLVERR;
        s_axi_awaddr  <= 32'h0000_00FC;
        s_axi_awprot  <= 3'b000;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h1122_3344;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;

        // Wait until BVALID asserts, then assert a NEW write attempt while BREADY=0
        while (!s_axi_bvalid) @(posedge aclk);
        s_axi_awaddr  <= 32'h0000_0004;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h9988_7766;
        s_axi_wstrb   <= 4'b0110;
        s_axi_wvalid  <= 1'b1;
        cfg_wr_resp   <= RESP_OKAY; // Change mock resp while BVALID=1 to confirm BRESP latched

        for (c = 0; c < 5; c = c + 1) begin
            @(posedge aclk);
            check_eq_1(s_axi_bvalid,  1'b1,       "BVALID stays high during stall");
            check_eq_2(s_axi_bresp,   RESP_SLVERR,"BRESP remains SLVERR under stall");
            check_eq_1(s_axi_awready, 1'b0,       "AWREADY stays 0 during stall");
            check_eq_1(s_axi_wready,  1'b0,       "WREADY stays 0 during stall");
        end

        // Release BREADY and verify queued write now completes cleanly
        s_axi_bready <= 1'b1;
        @(posedge aclk);
        s_axi_bready <= 1'b0;
        // Wait for queued AW+W handshake
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        recv_b(0, RESP_OKAY);
        check_eq_32(obs_wr_addr, 32'h0000_0004, "Queued write addr after B stall");
        check_eq_32(obs_wr_data, 32'h9988_7766, "Queued write data after B stall");

        // --------------------------------------------------------------------
        // Test 6: Read Transaction + RREADY Backpressure Stability + Queued AR
        // --------------------------------------------------------------------
        test_num = 6;
        $display("[TEST %0d] Read + RREADY backpressure stability", test_num);
        prev_rd_cnt = obs_rd_count;
        cfg_rd_data <= 32'hCAFE_BABE;
        cfg_rd_resp <= RESP_OKAY;
        axi_read_check(32'h0000_0008, 3'b011, 5, 32'hCAFE_BABE, RESP_OKAY, 1'b1);
        check_eq_32(obs_rd_count, prev_rd_cnt + 1, "Read count incremented");
        check_eq_32(obs_rd_addr, 32'h0000_0008, "Read addr observed");
        check_eq_32({29'd0, obs_rd_prot}, 32'd3, "Read prot observed");

        // Also test queued ARVALID held during RREADY=0 backpressure
        cfg_rd_data   <= 32'h1122_AABB;
        cfg_rd_resp   <= RESP_OKAY;
        s_axi_araddr  <= 32'h0000_000C;
        s_axi_arprot  <= 3'b000;
        s_axi_arvalid <= 1'b1;
        s_axi_rready  <= 1'b0;
        @(posedge aclk);
        while (!s_axi_arready) @(posedge aclk);
        s_axi_arvalid <= 1'b0;
        while (!s_axi_rvalid) @(posedge aclk);

        // Present next ARVALID while RVALID=1 & RREADY=0
        s_axi_araddr  <= 32'h0000_0010;
        s_axi_arvalid <= 1'b1;
        for (c = 0; c < 3; c = c + 1) begin
            @(posedge aclk);
            check_eq_1(s_axi_rvalid,  1'b1,          "RVALID stays high under stall w/ queued AR");
            check_eq_32(s_axi_rdata,  32'h1122_AABB, "RDATA stable under stall w/ queued AR");
            check_eq_1(s_axi_arready, 1'b0,          "ARREADY stays 0 under R stall");
        end
        cfg_rd_data <= 32'h3344_CCDD;
        s_axi_rready <= 1'b1;
        @(posedge aclk);
        s_axi_rready <= 1'b0;
        @(posedge aclk);
        while (!s_axi_arready) @(posedge aclk);
        s_axi_arvalid <= 1'b0;
        @(posedge aclk);
        while (!s_axi_rvalid) @(posedge aclk);
        s_axi_rready <= 1'b1;
        @(posedge aclk);
        check_eq_32(s_axi_rdata, 32'h3344_CCDD, "Queued read RDATA after R stall");
        check_eq_32(obs_rd_addr, 32'h0000_0010, "Queued read ARADDR after R stall");
        s_axi_rready <= 1'b0;
        @(posedge aclk);

        // --------------------------------------------------------------------
        // Test 7: Internal Wait States (reg_wr_ready=0, reg_rd_ready=0)
        //   Explicitly checks that reg_wr_en/reg_rd_en stay HIGH and payloads
        //   stay stable across wait cycles, and that response/data are sampled
        //   only when reg_*_ready=1 and held stable through B/R backpressure.
        // --------------------------------------------------------------------
        test_num = 7;
        $display("[TEST %0d] Internal peripheral wait states", test_num);
        cfg_wr_wait_cycles <= 3;
        cfg_rd_wait_cycles <= 3;
        cfg_wr_resp        <= RESP_DECERR; // Dummy during early wait states
        cfg_rd_data        <= 32'hAAAA_5555;
        cfg_rd_resp        <= RESP_DECERR;

        s_axi_awaddr  <= 32'h0000_0010;
        s_axi_awprot  <= 3'b101;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h0F0F_F0F0;
        s_axi_wstrb   <= 4'b1011;
        s_axi_wvalid  <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;

        // Wait until reg_wr_en asserts and verify 3 wait cycles explicitly
        while (!reg_wr_en) @(posedge aclk);
        for (c = 0; c < 3; c = c + 1) begin
            check_eq_1 (reg_wr_en,    1'b1,          "reg_wr_en held HIGH during wait state");
            check_eq_1 (reg_wr_ready, 1'b0,          "reg_wr_ready=0 during wait state");
            check_eq_32(reg_wr_addr,  32'h0000_0010, "reg_wr_addr stable during wait state");
            check_eq_32(reg_wr_data,  32'h0F0F_F0F0, "reg_wr_data stable during wait state");
            check_eq_4 (reg_wr_strb,  4'b1011,       "reg_wr_strb stable during wait state");
            check_eq_32({29'd0, reg_wr_prot}, 32'd5, "reg_wr_prot stable during wait state");
            check_eq_1 (s_axi_bvalid, 1'b0,          "BVALID stays 0 during wait state");
            if (c == 1) cfg_wr_resp <= RESP_SLVERR; // Final response on acceptance cycle
            @(posedge aclk);
        end
        check_eq_1(reg_wr_en && reg_wr_ready, 1'b1, "Write accepted after wait states");
        // Corrupt mock response after acceptance while stalling BREADY
        cfg_wr_resp <= RESP_OKAY;
        recv_b(2, RESP_SLVERR);
        check_eq_32(obs_wr_addr, 32'h0000_0010, "Wait-state write addr");
        check_eq_32(obs_wr_data, 32'h0F0F_F0F0, "Wait-state write data");
        check_eq_4 (obs_wr_strb, 4'b1011,       "Wait-state write strb");

        // Read wait-state stability check
        s_axi_araddr  <= 32'h0000_0018;
        s_axi_arprot  <= 3'b110;
        s_axi_arvalid <= 1'b1;
        s_axi_rready  <= 1'b0;
        @(posedge aclk);
        while (!s_axi_arready) @(posedge aclk);
        s_axi_arvalid <= 1'b0;
        while (!reg_rd_en) @(posedge aclk);
        for (c = 0; c < 3; c = c + 1) begin
            check_eq_1 (reg_rd_en,    1'b1,          "reg_rd_en held HIGH during wait state");
            check_eq_1 (reg_rd_ready, 1'b0,          "reg_rd_ready=0 during wait state");
            check_eq_32(reg_rd_addr,  32'h0000_0018, "reg_rd_addr stable during wait state");
            check_eq_32({29'd0, reg_rd_prot}, 32'd6, "reg_rd_prot stable during wait state");
            check_eq_1 (s_axi_rvalid, 1'b0,          "RVALID stays 0 during wait state");
            if (c == 1) begin
                cfg_rd_data <= 32'h7654_3210;
                cfg_rd_resp <= RESP_OKAY;
            end
            @(posedge aclk);
        end
        check_eq_1(reg_rd_en && reg_rd_ready, 1'b1, "Read accepted after wait states");
        @(posedge aclk);
        while (!s_axi_rvalid) @(posedge aclk);
        cfg_rd_data <= 32'hDEAD_BEEF;
        cfg_rd_resp <= RESP_DECERR;
        for (c = 0; c < 2; c = c + 1) begin
            check_eq_1 (s_axi_rvalid, 1'b1,          "RVALID held during post-wait stall");
            check_eq_32(s_axi_rdata,  32'h7654_3210, "RDATA latched from ready cycle");
            check_eq_2 (s_axi_rresp,  RESP_OKAY,     "RRESP latched from ready cycle");
            @(posedge aclk);
        end
        s_axi_rready <= 1'b1;
        @(posedge aclk);
        s_axi_rready <= 1'b0;
        @(posedge aclk);
        check_eq_32(obs_rd_addr, 32'h0000_0018, "Wait-state read addr");
        cfg_wr_wait_cycles <= 0;
        cfg_rd_wait_cycles <= 0;

        // --------------------------------------------------------------------
        // Test 8: Error Responses (SLVERR, DECERR, and EXOKAY Sanitization)
        // --------------------------------------------------------------------
        test_num = 8;
        $display("[TEST %0d] Error responses & EXOKAY sanitization", test_num);
        cfg_wr_resp <= RESP_DECERR;
        send_aw(32'h0000_0300, 3'b000);
        send_w(32'h0000_0001, 4'b1111);
        recv_b(0, RESP_DECERR);

        cfg_wr_resp <= RESP_EXOKAY;
        send_aw(32'h0000_0304, 3'b000);
        send_w(32'h0000_0002, 4'b1111);
        recv_b(0, RESP_SLVERR); // Sanitized from EXOKAY

        cfg_rd_data <= 32'hDEAD_BEEF;
        cfg_rd_resp <= RESP_DECERR;
        axi_read_check(32'h0000_0300, 3'b000, 0, 32'hDEAD_BEEF, RESP_DECERR, 1'b0);

        cfg_rd_data <= 32'hBEEF_DEAD;
        cfg_rd_resp <= RESP_EXOKAY;
        axi_read_check(32'h0000_0304, 3'b000, 0, 32'hBEEF_DEAD, RESP_SLVERR, 1'b0);

        // --------------------------------------------------------------------
        // Test 9: Simultaneous Read & Write Concurrency
        // --------------------------------------------------------------------
        test_num = 9;
        $display("[TEST %0d] Simultaneous read and write concurrency", test_num);
        cfg_wr_resp <= RESP_OKAY;
        cfg_rd_data <= 32'h55AA_33CC;
        cfg_rd_resp <= RESP_OKAY;

        s_axi_awaddr  <= 32'h0000_0020;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h89AB_CDEF;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        s_axi_araddr  <= 32'h0000_0104;
        s_axi_arvalid <= 1'b1;
        s_axi_bready  <= 1'b1;
        s_axi_rready  <= 1'b1;

        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready && s_axi_arready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        s_axi_arvalid <= 1'b0;

        // Wait for both BVALID and RVALID handshakes
        begin : wait_both
            reg got_b;
            reg got_r;
            got_b = 1'b0;
            got_r = 1'b0;
            while (!got_b || !got_r) begin
                @(posedge aclk);
                if (s_axi_bvalid && s_axi_bready) begin
                    check_eq_2(s_axi_bresp, RESP_OKAY, "Concurrent write BRESP");
                    got_b = 1'b1;
                end
                if (s_axi_rvalid && s_axi_rready) begin
                    check_eq_32(s_axi_rdata, 32'h55AA_33CC, "Concurrent read RDATA");
                    check_eq_2(s_axi_rresp, RESP_OKAY, "Concurrent read RRESP");
                    got_r = 1'b1;
                end
            end
        end
        s_axi_bready <= 1'b0;
        s_axi_rready <= 1'b0;

        // --------------------------------------------------------------------
        // Test 10: Mid-Transaction Reset Recovery
        // --------------------------------------------------------------------
        test_num = 10;
        $display("[TEST %0d] Mid-transaction reset recovery", test_num);
        // Capture AW only (leave W missing) and stall a read RVALID
        send_aw(32'h0000_0040, 3'b000);
        s_axi_araddr  <= 32'h0000_0044;
        s_axi_arvalid <= 1'b1;
        @(posedge aclk);
        while (!s_axi_arready) @(posedge aclk);
        s_axi_arvalid <= 1'b0;
        while (!s_axi_rvalid) @(posedge aclk);

        // Assert reset mid-flight
        apply_reset(3);
        check_eq_1(s_axi_bvalid, 1'b0, "BVALID cleared on mid-tx reset");
        check_eq_1(s_axi_rvalid, 1'b0, "RVALID cleared on mid-tx reset");

        // Confirm normal operation after recovery
        cfg_wr_resp <= RESP_OKAY;
        cfg_rd_data <= 32'h1357_2468;
        cfg_rd_resp <= RESP_OKAY;
        send_w(32'h2468_1357, 4'b1111); // W alone MUST wait for new AW (old AW cleared!)
        @(posedge aclk);
        @(posedge aclk);
        check_eq_1(reg_wr_en, 1'b0, "Old AW was cleared by reset");
        send_aw(32'h0000_0000, 3'b000);
        recv_b(0, RESP_OKAY);
        check_eq_32(obs_wr_addr, 32'h0000_0000, "Post-reset write addr");
        check_eq_32(obs_wr_data, 32'h2468_1357, "Post-reset write data");
        axi_read_check(32'h0000_0000, 3'b000, 0, 32'h1357_2468, RESP_OKAY, 1'b0);

        // --------------------------------------------------------------------
        // Summary
        // --------------------------------------------------------------------
        @(posedge aclk);
        if (err_count == 0 && proto_violations == 0) begin
            $display("============================================================");
            $display("ALL TESTS PASSED (tb_axi4_lite_slave_if): 0 errors across 10 tests (%0d cycles, 0 proto violations).",
                     proto_cycles);
            $display("============================================================");
        end else begin
            $display("============================================================");
            $display("TESTS FAILED (tb_axi4_lite_slave_if): %0d error(s), %0d proto violation(s).",
                     err_count, proto_violations);
            $display("============================================================");
        end
        $finish;
    end

endmodule
