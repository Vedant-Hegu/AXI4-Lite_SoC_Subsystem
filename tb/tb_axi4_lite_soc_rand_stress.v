// ============================================================================
// Testbench   : tb_axi4_lite_soc_rand_stress
// Description : Advanced Randomized, Negative, and Stress Verification Suite
//               for axi4_lite_soc_top.
//
// Integrates:
//   - DUT                        : axi4_lite_soc_top
//   - Reusable Protocol Monitor  : axi4_lite_protocol_monitor
//   - Functional Coverage Tracker: axi4_lite_coverage
//   - Golden Reference Model     : axi4_lite_soc_ref_model
//
// Phases:
//   - Phase A: Deterministic pseudo-random concurrent read/write traffic
//              (600 random writes + 600 random reads = 1200 random txns)
//              using reproducible SEED (default 32'h20261215, +SEED= override).
//   - Phase B: Directed negative & stress tests (25-cycle response stalls,
//              20-cycle AW/W skew, consecutive zero-gap burst, boundary/alias
//              sweep, counter 0xFF saturation & repeated W1C, dynamic GPIO
//              direction transitions, and reset during every active phase).
// ============================================================================

`timescale 1ns / 1ps

module tb_axi4_lite_soc_rand_stress;

    localparam ADDR_WIDTH = 32;
    localparam DATA_WIDTH = 32;
    localparam STRB_WIDTH = 4;

    localparam integer NUM_RAND_WR = 600;
    localparam integer NUM_RAND_RD = 600;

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

    wire [31:0] proto_violations;
    wire [31:0] proto_cycles;
    wire [31:0] ref_mismatches;
    wire [31:0] ref_missing_txns;
    wire [31:0] ref_unexpected_resps;
    wire [31:0] ref_wr_txns;
    wire [31:0] ref_rd_txns;
    wire [31:0] ref_pending_wr;
    wire [31:0] ref_pending_rd;
    integer     sb_pending_errs;

    integer initial_seed;
    integer seed;
    integer err_count;
    integer missed_cov_bins;
    integer rand_wr_done;
    integer rand_rd_done;
    reg     rand_enable;

    // ------------------------------------------------------------------------
    // DUT + Verification Components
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
        .NAME              ("SOC_RAND_MON")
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

    axi4_lite_soc_ref_model #(
        .ADDR_WIDTH          (ADDR_WIDTH),
        .DATA_WIDTH          (DATA_WIDTH),
        .QUEUE_DEPTH         (16),
        .RESP_TIMEOUT_CYCLES (256),
        .CHECK_PINS          (1)
    ) u_ref_model (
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
        .mismatch_count       (ref_mismatches),
        .missing_txn_count    (ref_missing_txns),
        .unexpected_resp_count(ref_unexpected_resps),
        .checked_wr_txns      (ref_wr_txns),
        .checked_rd_txns      (ref_rd_txns),
        .pending_wr_count     (ref_pending_wr),
        .pending_rd_count     (ref_pending_rd)
    );

    initial aclk = 1'b0;
    always #5 aclk = ~aclk;

    initial begin
        #1000000;
        $display("[FATAL] Simulation timeout!");
        $finish;
    end

    // ------------------------------------------------------------------------
    // Deterministic Pseudo-Random Generators
    // ------------------------------------------------------------------------
    function [31:0] rand_u32;
        input dummy;
        begin
            rand_u32 = $random(seed);
        end
    endfunction

    function integer rand_range;
        input integer lo;
        input integer hi;
        reg [31:0] raw;
        begin
            raw = $random(seed);
            rand_range = lo + (raw % (hi - lo + 1));
        end
    endfunction

    function [31:0] gen_rand_addr;
        input is_write;
        integer bucket;
        integer sub;
        begin
            bucket = rand_range(0, 99);
            if (bucket < 35) begin
                // Slot 0: reg_bank
                sub = rand_range(0, 9);
                if (sub < 8)      gen_rand_addr = 32'h0000_0000 + (sub * 4);
                else if (sub == 8) gen_rand_addr = 32'h0000_0000 + rand_range(1, 3); // unaligned
                else               gen_rand_addr = 32'h0000_0020 + (rand_range(0, 15) * 4); // OOB
            end else if (bucket < 62) begin
                // Slot 1: ctrl_status_regs
                sub = rand_range(0, 9);
                if (sub < 5)      gen_rand_addr = 32'h0000_0100 + (sub * 4);
                else if (sub < 8) gen_rand_addr = 32'h0000_0100 + (rand_range(0, 2) * 4); // valid RW/W1C
                else if (sub == 8) gen_rand_addr = 32'h0000_0100 + rand_range(1, 3); // unaligned
                else               gen_rand_addr = 32'h0000_0114 + (rand_range(0, 15) * 4); // OOB
            end else if (bucket < 86) begin
                // Slot 2: gpio_periph
                sub = rand_range(0, 7);
                if (sub < 4)      gen_rand_addr = 32'h0000_0200 + (sub * 4);
                else if (sub < 6) gen_rand_addr = 32'h0000_0200 + (rand_range(0, 3) * 4);
                else if (sub == 6) gen_rand_addr = 32'h0000_0200 + rand_range(1, 3); // unaligned
                else               gen_rand_addr = 32'h0000_0210 + (rand_range(0, 15) * 4); // OOB
            end else begin
                // Unmapped regions and upper-bit aliases
                sub = rand_range(0, 4);
                case (sub)
                    0: gen_rand_addr = 32'h0000_0300;
                    1: gen_rand_addr = 32'h0000_0400 + (rand_range(0, 15) * 4);
                    2: gen_rand_addr = 32'h0001_0000 + (rand_range(0, 7) * 4);
                    3: gen_rand_addr = 32'h8000_0100 + (rand_range(0, 4) * 4);
                    default: gen_rand_addr = 32'hFFFF_FFFC;
                endcase
            end
        end
    endfunction

    function [3:0] gen_rand_strb;
        input dummy;
        integer p;
        begin
            p = rand_range(0, 9);
            case (p)
                0, 1, 2: gen_rand_strb = 4'b1111;
                3:       gen_rand_strb = 4'b0000;
                4:       gen_rand_strb = 4'b0001;
                5:       gen_rand_strb = 4'b0010;
                6:       gen_rand_strb = 4'b0100;
                7:       gen_rand_strb = 4'b1000;
                8:       gen_rand_strb = 4'b0011;
                default: gen_rand_strb = 4'b1010;
            endcase
        end
    endfunction

    function [31:0] gen_rand_wdata;
        input [31:0] addr;
        integer mode;
        begin
            if (addr == 32'h0000_0108) begin
                // Keep random THRESHOLD values small often so counter overflows occur!
                mode = rand_range(0, 3);
                if (mode < 3) gen_rand_wdata = rand_range(0, 12);
                else          gen_rand_wdata = rand_u32(1'b0);
            end else if (addr == 32'h0000_0100) begin
                gen_rand_wdata = {28'd0, rand_range(0, 15) & 4'hF};
            end else if (addr == 32'h0000_0204) begin
                mode = rand_range(0, 4);
                case (mode)
                    0: gen_rand_wdata = 32'h0000_0000;
                    1: gen_rand_wdata = 32'hFFFF_FFFF;
                    default: gen_rand_wdata = rand_u32(1'b0);
                endcase
            end else begin
                mode = rand_range(0, 9);
                case (mode)
                    0: gen_rand_wdata = 32'h0000_0000;
                    1: gen_rand_wdata = 32'hFFFF_FFFF;
                    default: gen_rand_wdata = rand_u32(1'b0);
                endcase
            end
        end
    endfunction

    // ------------------------------------------------------------------------
    // Concurrent Randomized Master State Machines (Write & Read)
    // ------------------------------------------------------------------------
    reg        wr_busy, wr_aw_done, wr_w_done;
    integer    wr_aw_wait, wr_w_wait, wr_b_wait;
    reg [31:0] wr_cur_addr, wr_cur_data;
    reg [3:0]  wr_cur_strb;

    reg        rd_busy, rd_ar_done;
    integer    rd_ar_wait, rd_r_wait;
    reg [31:0] rd_cur_addr;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            wr_busy       <= 1'b0;
            wr_aw_done    <= 1'b0;
            wr_w_done     <= 1'b0;
            wr_aw_wait    <= 0;
            wr_w_wait     <= 0;
            wr_b_wait     <= 0;
            s_axi_awaddr  <= 32'd0;
            s_axi_awprot  <= 3'd0;
            s_axi_awvalid <= 1'b0;
            s_axi_wdata   <= 32'd0;
            s_axi_wstrb   <= 4'd0;
            s_axi_wvalid  <= 1'b0;
            s_axi_bready  <= 1'b0;

            rd_busy       <= 1'b0;
            rd_ar_done    <= 1'b0;
            rd_ar_wait    <= 0;
            rd_r_wait     <= 0;
            s_axi_araddr  <= 32'd0;
            s_axi_arprot  <= 3'd0;
            s_axi_arvalid <= 1'b0;
            s_axi_rready  <= 1'b0;
        end else if (rand_enable) begin
            // Random external GPIO pin stimulus
            if (rand_range(0, 7) == 0) begin
                ext_gpio_drive <= rand_u32(1'b0);
            end

            // ----- Write Master Channel -----
            if (!wr_busy) begin
                if (rand_wr_done < NUM_RAND_WR) begin
                    wr_cur_addr = gen_rand_addr(1'b1);
                    wr_cur_data = gen_rand_wdata(wr_cur_addr);
                    wr_cur_strb = gen_rand_strb(1'b0);
                    // Pick AW/W skew: 1/3 simultaneous, 1/3 AW-first, 1/3 W-first
                    case (rand_range(0, 2))
                        0: begin wr_aw_wait = 0; wr_w_wait = 0; end
                        1: begin wr_aw_wait = 0; wr_w_wait = rand_range(1, 5); end
                        default: begin wr_aw_wait = rand_range(1, 5); wr_w_wait = 0; end
                    endcase
                    // Occasional long B stall (10..12 cycles)
                    if (rand_range(0, 19) == 0) wr_b_wait = rand_range(10, 12);
                    else                        wr_b_wait = rand_range(0, 4);

                    wr_busy    <= 1'b1;
                    wr_aw_done <= 1'b0;
                    wr_w_done  <= 1'b0;

                    if (wr_aw_wait == 0) begin
                        s_axi_awaddr  <= wr_cur_addr;
                        s_axi_awprot  <= rand_range(0, 7);
                        s_axi_awvalid <= 1'b1;
                    end
                    if (wr_w_wait == 0) begin
                        s_axi_wdata   <= wr_cur_data;
                        s_axi_wstrb   <= wr_cur_strb;
                        s_axi_wvalid  <= 1'b1;
                    end
                    s_axi_bready <= (wr_b_wait == 0);
                end
            end else begin
                if (!wr_aw_done) begin
                    if (s_axi_awvalid && s_axi_awready) begin
                        s_axi_awvalid <= 1'b0;
                        wr_aw_done    <= 1'b1;
                    end else if (!s_axi_awvalid) begin
                        if (wr_aw_wait <= 1) begin
                            s_axi_awaddr  <= wr_cur_addr;
                            s_axi_awprot  <= rand_range(0, 7);
                            s_axi_awvalid <= 1'b1;
                        end else begin
                            wr_aw_wait <= wr_aw_wait - 1;
                        end
                    end
                end

                if (!wr_w_done) begin
                    if (s_axi_wvalid && s_axi_wready) begin
                        s_axi_wvalid <= 1'b0;
                        wr_w_done    <= 1'b1;
                    end else if (!s_axi_wvalid) begin
                        if (wr_w_wait <= 1) begin
                            s_axi_wdata  <= wr_cur_data;
                            s_axi_wstrb  <= wr_cur_strb;
                            s_axi_wvalid <= 1'b1;
                        end else begin
                            wr_w_wait <= wr_w_wait - 1;
                        end
                    end
                end

                if (s_axi_bvalid) begin
                    if (s_axi_bready) begin
                        s_axi_bready <= 1'b0;
                        wr_busy      <= 1'b0;
                        rand_wr_done <= rand_wr_done + 1;
                    end else begin
                        if (wr_b_wait <= 1) s_axi_bready <= 1'b1;
                        else                wr_b_wait    <= wr_b_wait - 1;
                    end
                end
            end

            // ----- Read Master Channel -----
            if (!rd_busy) begin
                if (rand_rd_done < NUM_RAND_RD) begin
                    rd_cur_addr = gen_rand_addr(1'b0);
                    rd_ar_wait  = rand_range(0, 2);
                    if (rand_range(0, 19) == 0) rd_r_wait = rand_range(10, 12);
                    else                        rd_r_wait = rand_range(0, 4);

                    rd_busy    <= 1'b1;
                    rd_ar_done <= 1'b0;
                    if (rd_ar_wait == 0) begin
                        s_axi_araddr  <= rd_cur_addr;
                        s_axi_arprot  <= rand_range(0, 7);
                        s_axi_arvalid <= 1'b1;
                    end
                    s_axi_rready <= (rd_r_wait == 0);
                end
            end else begin
                if (!rd_ar_done) begin
                    if (s_axi_arvalid && s_axi_arready) begin
                        s_axi_arvalid <= 1'b0;
                        rd_ar_done    <= 1'b1;
                    end else if (!s_axi_arvalid) begin
                        if (rd_ar_wait <= 1) begin
                            s_axi_araddr  <= rd_cur_addr;
                            s_axi_arprot  <= rand_range(0, 7);
                            s_axi_arvalid <= 1'b1;
                        end else begin
                            rd_ar_wait <= rd_ar_wait - 1;
                        end
                    end
                end

                if (s_axi_rvalid) begin
                    if (s_axi_rready) begin
                        s_axi_rready <= 1'b0;
                        rd_busy      <= 1'b0;
                        rand_rd_done <= rand_rd_done + 1;
                    end else begin
                        if (rd_r_wait <= 1) s_axi_rready <= 1'b1;
                        else                rd_r_wait    <= rd_r_wait - 1;
                    end
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // Directed Negative & Stress Tasks (used in Phase B)
    // ------------------------------------------------------------------------
    task directed_reset;
        input integer cycles;
        integer k;
        begin
            aresetn       <= 1'b0;
            s_axi_awvalid <= 1'b0;
            s_axi_wvalid  <= 1'b0;
            s_axi_bready  <= 1'b0;
            s_axi_arvalid <= 1'b0;
            s_axi_rready  <= 1'b0;
            for (k = 0; k < cycles; k = k + 1) @(posedge aclk);
            aresetn <= 1'b1;
            @(posedge aclk);
            @(posedge aclk);
        end
    endtask

    task directed_write;
        input [31:0] addr;
        input [31:0] data;
        input [3:0]  strb;
        input [1:0]  exp_resp;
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
            if (s_axi_bresp !== exp_resp) begin
                $display("[STRESS FAIL] wr addr=0x%08h bresp=%b exp=%b", addr, s_axi_bresp, exp_resp);
                err_count = err_count + 1;
            end
            s_axi_bready <= 1'b0;
            @(posedge aclk);
        end
    endtask

    task directed_read;
        input  [31:0] addr;
        output [31:0] rdata_out;
        input  [1:0]  exp_resp;
        begin
            s_axi_araddr  <= addr;
            s_axi_arprot  <= 3'b000;
            s_axi_arvalid <= 1'b1;
            s_axi_rready  <= 1'b1;
            @(posedge aclk);
            while (!s_axi_arready) @(posedge aclk);
            s_axi_arvalid <= 1'b0;
            while (!s_axi_rvalid) @(posedge aclk);
            if (s_axi_rresp !== exp_resp) begin
                $display("[STRESS FAIL] rd addr=0x%08h rresp=%b exp=%b", addr, s_axi_rresp, exp_resp);
                err_count = err_count + 1;
            end
            rdata_out = s_axi_rdata;
            s_axi_rready <= 1'b0;
            @(posedge aclk);
        end
    endtask

    // ------------------------------------------------------------------------
    // Main Verification Flow
    // ------------------------------------------------------------------------
    reg [31:0] rtmp;
    integer    k;

    initial begin
        $dumpfile("sim/tb_axi4_lite_soc_rand_stress.vcd");
        $dumpvars(0, tb_axi4_lite_soc_rand_stress);

        initial_seed = 32'h2026_1215;
        if ($value$plusargs("SEED=%d", initial_seed)) begin
            $display("[INFO] Overriding SEED from plusarg: %0d", initial_seed);
        end
        seed = initial_seed;
        $display("[INFO] Running Randomized & Stress Suite with SEED=0x%08h (%0d)", initial_seed, initial_seed);

        err_count      = 0;
        rand_wr_done   = 0;
        rand_rd_done   = 0;
        rand_enable    = 1'b0;
        aresetn        = 1'b0;
        ext_gpio_drive = 32'hA5A5_5A5A;

        s_axi_awaddr   = 32'd0; s_axi_awprot = 3'd0; s_axi_awvalid = 1'b0;
        s_axi_wdata    = 32'd0; s_axi_wstrb  = 4'd0; s_axi_wvalid  = 1'b0;
        s_axi_bready   = 1'b0;
        s_axi_araddr   = 32'd0; s_axi_arprot = 3'd0; s_axi_arvalid = 1'b0;
        s_axi_rready   = 1'b0;

        // Initial reset (also hits reset_idle coverage)
        repeat (5) @(posedge aclk);
        aresetn <= 1'b1;
        @(posedge aclk);
        @(posedge aclk);

        // --------------------------------------------------------------------
        // Phase A: Pseudo-Random Concurrent AXI Traffic (1200 Transactions)
        // --------------------------------------------------------------------
        $display("[PHASE A] Launching %0d random writes + %0d random reads concurrently...",
                 NUM_RAND_WR, NUM_RAND_RD);
        rand_enable <= 1'b1;
        while ((rand_wr_done < NUM_RAND_WR) || (rand_rd_done < NUM_RAND_RD) || wr_busy || rd_busy) begin
            @(posedge aclk);
        end
        rand_enable <= 1'b0;
        @(posedge aclk);
        $display("[PHASE A] Completed %0d random writes + %0d random reads (ref mismatches=%0d, proto violations=%0d)",
                 rand_wr_done, rand_rd_done, ref_mismatches, proto_violations);

        // --------------------------------------------------------------------
        // Phase B: Directed Negative & Stress Tests
        // --------------------------------------------------------------------
        $display("[PHASE B] Running negative & stress suite...");

        // Stress 1: 25-cycle response backpressure with queued requests
        s_axi_awaddr  <= 32'h0000_0000;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h1111_2222;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        s_axi_bready  <= 1'b0;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        while (!s_axi_bvalid) @(posedge aclk);
        // Queue next write while stalling BREADY for 25 cycles
        s_axi_awaddr  <= 32'h0000_0004;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h3333_4444;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        repeat (25) @(posedge aclk);
        s_axi_bready <= 1'b1;
        @(posedge aclk);
        s_axi_bready <= 1'b0;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        s_axi_bready  <= 1'b1;
        while (!s_axi_bvalid) @(posedge aclk);
        s_axi_bready <= 1'b0;
        @(posedge aclk);

        // 25-cycle RREADY stall with queued AR
        s_axi_araddr  <= 32'h0000_0000;
        s_axi_arvalid <= 1'b1;
        s_axi_rready  <= 1'b0;
        @(posedge aclk);
        while (!s_axi_arready) @(posedge aclk);
        s_axi_arvalid <= 1'b0;
        while (!s_axi_rvalid) @(posedge aclk);
        s_axi_araddr  <= 32'h0000_0004;
        s_axi_arvalid <= 1'b1;
        repeat (25) @(posedge aclk);
        s_axi_rready <= 1'b1;
        @(posedge aclk);
        s_axi_rready <= 1'b0;
        @(posedge aclk);
        while (!s_axi_arready) @(posedge aclk);
        s_axi_arvalid <= 1'b0;
        s_axi_rready  <= 1'b1;
        while (!s_axi_rvalid) @(posedge aclk);
        s_axi_rready <= 1'b0;
        @(posedge aclk);

        // Stress 2: 20-cycle AW/W separation while reads fire continuously
        s_axi_awaddr  <= 32'h0000_0008;
        s_axi_awvalid <= 1'b1;
        @(posedge aclk);
        while (!s_axi_awready) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        for (k = 0; k < 4; k = k + 1) begin
            directed_read(32'h0000_0110, rtmp, RESP_OKAY); // Reads while AW sits buffered!
        end
        s_axi_wdata  <= 32'h5566_7788;
        s_axi_wstrb  <= 4'b1111;
        s_axi_wvalid <= 1'b1;
        s_axi_bready <= 1'b1;
        @(posedge aclk);
        while (!s_axi_wready) @(posedge aclk);
        s_axi_wvalid <= 1'b0;
        while (!s_axi_bvalid) @(posedge aclk);
        s_axi_bready <= 1'b0;
        @(posedge aclk);

        // W 20 cycles before AW while reading concurrently
        s_axi_wdata  <= 32'h99AA_BBCC;
        s_axi_wstrb  <= 4'b1111;
        s_axi_wvalid <= 1'b1;
        @(posedge aclk);
        while (!s_axi_wready) @(posedge aclk);
        s_axi_wvalid <= 1'b0;
        for (k = 0; k < 4; k = k + 1) begin
            directed_read(32'h0000_0008, rtmp, RESP_OKAY);
        end
        s_axi_awaddr  <= 32'h0000_000C;
        s_axi_awvalid <= 1'b1;
        s_axi_bready  <= 1'b1;
        @(posedge aclk);
        while (!s_axi_awready) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        while (!s_axi_bvalid) @(posedge aclk);
        s_axi_bready <= 1'b0;
        @(posedge aclk);

        // Stress 3: Consecutive 32 writes + 32 reads across all 3 peripherals
        s_axi_bready <= 1'b1;
        s_axi_rready <= 1'b1;
        for (k = 0; k < 32; k = k + 1) begin
            s_axi_awaddr  <= 32'h0000_0000 + ((k % 8) * 4);
            s_axi_awvalid <= 1'b1;
            s_axi_wdata   <= 32'hC000_0000 + k;
            s_axi_wstrb   <= 4'b1111;
            s_axi_wvalid  <= 1'b1;
            @(posedge aclk);
            while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
            s_axi_awvalid <= 1'b0;
            s_axi_wvalid  <= 1'b0;
            while (!s_axi_bvalid) @(posedge aclk);
        end
        for (k = 0; k < 32; k = k + 1) begin
            s_axi_araddr  <= 32'h0000_0000 + ((k % 8) * 4);
            s_axi_arvalid <= 1'b1;
            @(posedge aclk);
            while (!s_axi_arready) @(posedge aclk);
            s_axi_arvalid <= 1'b0;
            while (!s_axi_rvalid) @(posedge aclk);
        end
        s_axi_bready <= 1'b0;
        s_axi_rready <= 1'b0;
        @(posedge aclk);

        // Stress 4: Boundary, unaligned, and alias sweep
        directed_write(32'h0000_00FF, 32'hDEAD_00FF, 4'b1111, RESP_SLVERR);
        directed_write(32'h0000_01FF, 32'hDEAD_01FF, 4'b1111, RESP_SLVERR);
        directed_write(32'h0000_02FF, 32'hDEAD_02FF, 4'b1111, RESP_SLVERR);
        directed_write(32'h0000_0300, 32'hDEAD_0300, 4'b1111, RESP_DECERR);
        directed_read (32'h0000_02FF, rtmp, RESP_SLVERR);
        directed_read (32'h0000_0300, rtmp, RESP_DECERR);

        // Stress 5: Counter 0xFF saturation, repeated W1C, masked IRQ, one-shot
        directed_write(32'h0000_0108, 32'd0,         4'b1111, RESP_OKAY); // THRESHOLD=0
        directed_write(32'h0000_0100, 32'h0000_000F, 4'b0001, RESP_OKAY); // EN+AR+IRQ+SOFT_RST
        repeat (270) @(posedge aclk);
        directed_write(32'h0000_0100, 32'h0000_0004, 4'b0001, RESP_OKAY); // Stop counter
        directed_read (32'h0000_0104, rtmp, RESP_OKAY); // Observe MATCH_COUNT=0xFF
        if (rtmp[15:8] !== 8'hFF) begin
            $display("[STRESS FAIL] MATCH_COUNT expected 0xFF, got 0x%02h", rtmp[15:8]);
            err_count = err_count + 1;
        end
        // Repeated W1C operations
        directed_write(32'h0000_0104, 32'h0000_0002, 4'b0001, RESP_OKAY);
        directed_write(32'h0000_0104, 32'h0000_0002, 4'b0001, RESP_OKAY);
        directed_write(32'h0000_0104, 32'h0000_0002, 4'b0001, RESP_OKAY);
        // One-shot with IRQ masked -> unmask -> W1C
        directed_write(32'h0000_0108, 32'd2,         4'b1111, RESP_OKAY);
        directed_write(32'h0000_0100, 32'h0000_0001, 4'b0001, RESP_OKAY); // EN=1, AR=0, IRQ_EN=0
        repeat (6) @(posedge aclk);
        directed_read (32'h0000_0104, rtmp, RESP_OKAY); // RUNNING=0, OVF=1, IRQ=0
        directed_write(32'h0000_0100, 32'h0000_0004, 4'b0001, RESP_OKAY); // Unmask IRQ_EN
        directed_write(32'h0000_0104, 32'h0000_0002, 4'b0001, RESP_OKAY); // W1C

        // Stress 6: Dynamic GPIO direction transitions during operation
        ext_gpio_drive <= 32'h1234_5678;
        directed_write(32'h0000_0200, 32'hCAFE_BABE, 4'b1111, RESP_OKAY);
        directed_write(32'h0000_0204, 32'h0000_0000, 4'b1111, RESP_OKAY); // All input
        directed_read (32'h0000_0208, rtmp, RESP_OKAY);
        directed_write(32'h0000_0204, 32'h0000_FFFF, 4'b1111, RESP_OKAY); // Mixed low out
        directed_read (32'h0000_0208, rtmp, RESP_OKAY);
        directed_write(32'h0000_0204, 32'hFFFF_0000, 4'b1111, RESP_OKAY); // Mixed high out
        directed_read (32'h0000_0208, rtmp, RESP_OKAY);
        directed_write(32'h0000_0204, 32'hFFFF_FFFF, 4'b1111, RESP_OKAY); // All output
        directed_read (32'h0000_0208, rtmp, RESP_OKAY);

        // Stress 7: Reset during every outstanding transaction phase
        // 7a: Reset while AW pending (waiting for W) + R stalled
        s_axi_awaddr  <= 32'h0000_0010;
        s_axi_awvalid <= 1'b1;
        s_axi_araddr  <= 32'h0000_0200;
        s_axi_arvalid <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_arready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_arvalid <= 1'b0;
        while (!s_axi_rvalid) @(posedge aclk);
        directed_reset(3);

        // 7b: Reset while W pending (waiting for AW) + B stalled
        s_axi_wdata   <= 32'hABCD_EF01;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        @(posedge aclk);
        while (!s_axi_wready) @(posedge aclk);
        s_axi_wvalid  <= 1'b0;
        directed_reset(3);

        // 7c: Reset while BVALID=1 & BREADY=0
        s_axi_awaddr  <= 32'h0000_0014;
        s_axi_awvalid <= 1'b1;
        s_axi_wdata   <= 32'h55AA_55AA;
        s_axi_wstrb   <= 4'b1111;
        s_axi_wvalid  <= 1'b1;
        @(posedge aclk);
        while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
        s_axi_awvalid <= 1'b0;
        s_axi_wvalid  <= 1'b0;
        while (!s_axi_bvalid) @(posedge aclk);
        directed_reset(3);

        // 7d: Reset while bus is completely idle
        directed_write(32'h0000_0000, 32'hDEAD_1234, 4'b1111, RESP_OKAY);
        repeat (3) @(posedge aclk);
        directed_reset(3);

        // Post-reset sanity transaction checked by Reference Model
        directed_write(32'h0000_0000, 32'h1357_2468, 4'b1111, RESP_OKAY);
        directed_read (32'h0000_0000, rtmp, RESP_OKAY);
        if (rtmp !== 32'h1357_2468) begin
            $display("[STRESS FAIL] Post-reset sanity read got 0x%08h", rtmp);
            err_count = err_count + 1;
        end

        // --------------------------------------------------------------------
        // Final Reports
        // --------------------------------------------------------------------
        @(posedge aclk);
        u_ref_model.check_quiescent(sb_pending_errs);
        u_cov.print_coverage_report(missed_cov_bins);

        $display("==================== VERIFICATION SUMMARY ====================");
        $display("  Seed                   : 0x%08h (%0d)", initial_seed, initial_seed);
        $display("  Total Clock Cycles     : %0d", proto_cycles);
        $display("  Checked Write Txns     : %0d (random=%0d)", ref_wr_txns, rand_wr_done);
        $display("  Checked Read Txns      : %0d (random=%0d)", ref_rd_txns, rand_rd_done);
        $display("  Protocol Violations    : %0d", proto_violations);
        $display("  Scoreboard Mismatches  : %0d (missing=%0d, unexpected=%0d)",
                 ref_mismatches, ref_missing_txns, ref_unexpected_resps);
        $display("  Missed Coverage Bins   : %0d", missed_cov_bins);
        $display("  Directed Stress Errors : %0d", err_count + sb_pending_errs);

        if (proto_violations == 0 && ref_mismatches == 0 &&
            ref_missing_txns == 0 && ref_unexpected_resps == 0 &&
            missed_cov_bins == 0 && err_count == 0 && sb_pending_errs == 0) begin
            $display("STATUS: ALL RANDOMIZED & STRESS TESTS PASSED (0 errors).");
            $display("==============================================================");
        end else begin
            $display("STATUS: VERIFICATION FAILED!");
            $display("==============================================================");
        end
        $finish;
    end

endmodule
