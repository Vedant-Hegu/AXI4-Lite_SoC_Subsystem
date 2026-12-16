// ============================================================================
// Verification Component : axi4_lite_coverage
// Description            : Passive Functional Coverage Tracker (Simulation Only)
//                          for the AXI4-Lite SoC Subsystem.
//                          Tracks channel ordering, concurrency, backpressure,
//                          all address regions, validity, AXI responses, WSTRB
//                          patterns, reset states, GPIO directions, and CSR
//                          counter/interrupt/W1C behaviors.
//
// Note: Functional coverage measures observed simulation scenarios only and
//       does NOT constitute formal verification.
// ============================================================================

`timescale 1ns / 1ps

module axi4_lite_coverage #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32,
    parameter STRB_WIDTH = (DATA_WIDTH / 8)
) (
    input  wire                  aclk,
    input  wire                  aresetn,

    input  wire [ADDR_WIDTH-1:0] s_axi_awaddr,
    input  wire                  s_axi_awvalid,
    input  wire                  s_axi_awready,

    input  wire [DATA_WIDTH-1:0] s_axi_wdata,
    input  wire [STRB_WIDTH-1:0] s_axi_wstrb,
    input  wire                  s_axi_wvalid,
    input  wire                  s_axi_wready,

    input  wire [1:0]            s_axi_bresp,
    input  wire                  s_axi_bvalid,
    input  wire                  s_axi_bready,

    input  wire [ADDR_WIDTH-1:0] s_axi_araddr,
    input  wire                  s_axi_arvalid,
    input  wire                  s_axi_arready,

    input  wire [DATA_WIDTH-1:0] s_axi_rdata,
    input  wire [1:0]            s_axi_rresp,
    input  wire                  s_axi_rvalid,
    input  wire                  s_axi_rready,

    input  wire [DATA_WIDTH-1:0] gpio_in,
    input  wire [DATA_WIDTH-1:0] gpio_out,
    input  wire [DATA_WIDTH-1:0] gpio_oe,
    input  wire                  irq_out
);

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;
    localparam [1:0] RESP_DECERR = 2'b11;

    // ------------------------------------------------------------------------
    // Coverage Bin Hit Counters
    // ------------------------------------------------------------------------
    // 1. Handshake Ordering & Concurrency
    integer cov_aw_before_w;
    integer cov_w_before_aw;
    integer cov_aw_w_simul;
    integer cov_rw_same_cycle_hs;
    integer cov_rw_active_overlap;

    // 2. Backpressure Stalls
    integer cov_bready_stall;
    integer cov_bready_long_stall;
    integer cov_rready_stall;
    integer cov_rready_long_stall;

    // 3. Peripheral Regions (Write & Read)
    integer cov_reg_bank_wr;
    integer cov_reg_bank_rd;
    integer cov_csr_wr;
    integer cov_csr_rd;
    integer cov_gpio_wr;
    integer cov_gpio_rd;
    integer cov_unmapped_wr;
    integer cov_unmapped_rd;

    // 4. Address Validity Categories
    integer cov_addr_valid_wr;
    integer cov_addr_valid_rd;
    integer cov_addr_unaligned_wr;
    integer cov_addr_unaligned_rd;
    integer cov_addr_periph_oob_wr;
    integer cov_addr_periph_oob_rd;
    integer cov_ro_write_attempt;

    // 5. Response Codes
    integer cov_bresp_okay;
    integer cov_bresp_slverr;
    integer cov_bresp_decerr;
    integer cov_rresp_okay;
    integer cov_rresp_slverr;
    integer cov_rresp_decerr;

    // 6. WSTRB Patterns
    integer cov_wstrb_full;
    integer cov_wstrb_zero;
    integer cov_wstrb_lane0;
    integer cov_wstrb_lane1;
    integer cov_wstrb_lane2;
    integer cov_wstrb_lane3;
    integer cov_wstrb_partial_multi;

    // 7. Reset Contexts
    integer cov_reset_idle;
    integer cov_reset_active_wr;
    integer cov_reset_active_rd;

    // 8. GPIO Modes & Dynamic Changes
    integer cov_gpio_all_in;
    integer cov_gpio_all_out;
    integer cov_gpio_mixed_dir;
    integer cov_gpio_dir_change;

    // 9. CSR Counter, Threshold, One-Shot, Auto-Reload, IRQ, W1C
    integer cov_csr_threshold_prog;
    integer cov_csr_oneshot_complete;
    integer cov_csr_autoreload_multi;
    integer cov_csr_irq_assert;
    integer cov_csr_irq_masked;
    integer cov_csr_w1c_clear;
    integer cov_csr_soft_rst;
    integer cov_csr_match_sat;

    // Tracking state
    reg                  aw_seen, w_seen, wr_inflight, rd_inflight;
    reg [ADDR_WIDTH-1:0] lat_wr_addr, lat_rd_addr;
    reg [DATA_WIDTH-1:0] lat_wr_data;
    reg [STRB_WIDTH-1:0] lat_wr_strb;
    reg [2:0]            shadow_ctrl_mode; // {irq_en, auto_reload, enable}
    reg                  aresetn_d;
    reg [DATA_WIDTH-1:0] prev_gpio_oe;
    reg                  prev_irq_out;
    integer              b_stall_streak, r_stall_streak;
    reg                  rst_sample_lock;

    wire aw_hs = s_axi_awvalid && s_axi_awready;
    wire w_hs  = s_axi_wvalid  && s_axi_wready;
    wire b_hs  = s_axi_bvalid  && s_axi_bready;
    wire ar_hs = s_axi_arvalid && s_axi_arready;
    wire r_hs  = s_axi_rvalid  && s_axi_rready;

    initial begin
        cov_aw_before_w          = 0;
        cov_w_before_aw          = 0;
        cov_aw_w_simul           = 0;
        cov_rw_same_cycle_hs     = 0;
        cov_rw_active_overlap    = 0;
        cov_bready_stall         = 0;
        cov_bready_long_stall    = 0;
        cov_rready_stall         = 0;
        cov_rready_long_stall    = 0;
        cov_reg_bank_wr          = 0;
        cov_reg_bank_rd          = 0;
        cov_csr_wr               = 0;
        cov_csr_rd               = 0;
        cov_gpio_wr              = 0;
        cov_gpio_rd              = 0;
        cov_unmapped_wr          = 0;
        cov_unmapped_rd          = 0;
        cov_addr_valid_wr        = 0;
        cov_addr_valid_rd        = 0;
        cov_addr_unaligned_wr    = 0;
        cov_addr_unaligned_rd    = 0;
        cov_addr_periph_oob_wr   = 0;
        cov_addr_periph_oob_rd   = 0;
        cov_ro_write_attempt     = 0;
        cov_bresp_okay           = 0;
        cov_bresp_slverr         = 0;
        cov_bresp_decerr         = 0;
        cov_rresp_okay           = 0;
        cov_rresp_slverr         = 0;
        cov_rresp_decerr         = 0;
        cov_wstrb_full           = 0;
        cov_wstrb_zero           = 0;
        cov_wstrb_lane0          = 0;
        cov_wstrb_lane1          = 0;
        cov_wstrb_lane2          = 0;
        cov_wstrb_lane3          = 0;
        cov_wstrb_partial_multi  = 0;
        cov_reset_idle           = 0;
        cov_reset_active_wr      = 0;
        cov_reset_active_rd      = 0;
        cov_gpio_all_in          = 0;
        cov_gpio_all_out         = 0;
        cov_gpio_mixed_dir       = 0;
        cov_gpio_dir_change      = 0;
        cov_csr_threshold_prog   = 0;
        cov_csr_oneshot_complete = 0;
        cov_csr_autoreload_multi = 0;
        cov_csr_irq_assert       = 0;
        cov_csr_irq_masked       = 0;
        cov_csr_w1c_clear        = 0;
        cov_csr_soft_rst         = 0;
        cov_csr_match_sat        = 0;

        aw_seen          = 1'b0;
        w_seen           = 1'b0;
        wr_inflight      = 1'b0;
        rd_inflight      = 1'b0;
        lat_wr_addr      = 32'd0;
        lat_rd_addr      = 32'd0;
        lat_wr_data      = 32'd0;
        lat_wr_strb      = 4'd0;
        shadow_ctrl_mode = 3'd0;
        aresetn_d        = 1'b0;
        prev_gpio_oe     = 32'd0;
        prev_irq_out     = 1'b0;
        b_stall_streak   = 0;
        r_stall_streak   = 0;
        rst_sample_lock  = 1'b0;
    end

    // Detect reset context on negedge aresetn immediately before state clears
    always @(negedge aresetn) begin
        if (!rst_sample_lock) begin
            rst_sample_lock = 1'b1;
            if (!wr_inflight && !rd_inflight && !s_axi_bvalid && !s_axi_rvalid) begin
                cov_reset_idle = cov_reset_idle + 1;
            end
            if (wr_inflight || aw_seen || w_seen || s_axi_bvalid) begin
                cov_reset_active_wr = cov_reset_active_wr + 1;
            end
            if (rd_inflight || s_axi_rvalid) begin
                cov_reset_active_rd = cov_reset_active_rd + 1;
            end
        end
    end

    always @(posedge aclk) begin
        if (!aresetn) begin
            aw_seen          <= 1'b0;
            w_seen           <= 1'b0;
            wr_inflight      <= 1'b0;
            rd_inflight      <= 1'b0;
            shadow_ctrl_mode <= 3'd0;
            b_stall_streak   <= 0;
            r_stall_streak   <= 0;
            prev_gpio_oe     <= 32'd0;
            prev_irq_out     <= 1'b0;
        end else begin
            rst_sample_lock <= 1'b0;

            // Clear flags first if response completes (safe even for pipelined slaves)
            if (b_hs) begin
                aw_seen     <= 1'b0;
                w_seen      <= 1'b0;
                wr_inflight <= 1'b0;
            end
            if (r_hs) begin
                rd_inflight <= 1'b0;
            end

            // Channel ordering & concurrency
            if (aw_hs) begin
                lat_wr_addr <= s_axi_awaddr;
                wr_inflight <= 1'b1;
                if (w_hs) begin
                    cov_aw_w_simul = cov_aw_w_simul + 1;
                end else if (w_seen) begin
                    cov_w_before_aw = cov_w_before_aw + 1;
                end
                aw_seen <= 1'b1;
            end
            if (w_hs) begin
                lat_wr_data <= s_axi_wdata;
                lat_wr_strb <= s_axi_wstrb;
                wr_inflight <= 1'b1;
                if (!aw_hs && aw_seen) begin
                    cov_aw_before_w = cov_aw_before_w + 1;
                end
                w_seen <= 1'b1;
            end
            if (ar_hs) begin
                lat_rd_addr <= s_axi_araddr;
                rd_inflight <= 1'b1;
            end

            if (ar_hs && (aw_hs || w_hs)) begin
                cov_rw_same_cycle_hs = cov_rw_same_cycle_hs + 1;
            end
            if ((wr_inflight || aw_hs || w_hs) && (rd_inflight || ar_hs)) begin
                cov_rw_active_overlap = cov_rw_active_overlap + 1;
            end

            // Backpressure tracking
            if (s_axi_bvalid && !s_axi_bready) begin
                cov_bready_stall = cov_bready_stall + 1;
                b_stall_streak = b_stall_streak + 1;
                if (b_stall_streak >= 10) cov_bready_long_stall = cov_bready_long_stall + 1;
            end else begin
                b_stall_streak = 0;
            end

            if (s_axi_rvalid && !s_axi_rready) begin
                cov_rready_stall = cov_rready_stall + 1;
                r_stall_streak = r_stall_streak + 1;
                if (r_stall_streak >= 10) cov_rready_long_stall = cov_rready_long_stall + 1;
            end else begin
                r_stall_streak = 0;
            end

            // Write completion coverage
            if (b_hs) begin
                // Response bins
                case (s_axi_bresp)
                    RESP_OKAY:   cov_bresp_okay   = cov_bresp_okay + 1;
                    RESP_SLVERR: cov_bresp_slverr = cov_bresp_slverr + 1;
                    RESP_DECERR: cov_bresp_decerr = cov_bresp_decerr + 1;
                endcase

                // WSTRB bins
                case (lat_wr_strb)
                    4'b1111: cov_wstrb_full  = cov_wstrb_full + 1;
                    4'b0000: cov_wstrb_zero  = cov_wstrb_zero + 1;
                    4'b0001: cov_wstrb_lane0 = cov_wstrb_lane0 + 1;
                    4'b0010: cov_wstrb_lane1 = cov_wstrb_lane1 + 1;
                    4'b0100: cov_wstrb_lane2 = cov_wstrb_lane2 + 1;
                    4'b1000: cov_wstrb_lane3 = cov_wstrb_lane3 + 1;
                    default: cov_wstrb_partial_multi = cov_wstrb_partial_multi + 1;
                endcase

                // Region & address validity bins
                if (lat_wr_addr[31:8] == 24'h000000) begin
                    cov_reg_bank_wr = cov_reg_bank_wr + 1;
                    if (lat_wr_addr[1:0] != 2'b00) cov_addr_unaligned_wr = cov_addr_unaligned_wr + 1;
                    else if (lat_wr_addr[7:0] > 8'h1C) cov_addr_periph_oob_wr = cov_addr_periph_oob_wr + 1;
                    else cov_addr_valid_wr = cov_addr_valid_wr + 1;
                end else if (lat_wr_addr[31:8] == 24'h000001) begin
                    cov_csr_wr = cov_csr_wr + 1;
                    if (lat_wr_addr[1:0] != 2'b00) cov_addr_unaligned_wr = cov_addr_unaligned_wr + 1;
                    else if (lat_wr_addr[7:0] > 8'h10) cov_addr_periph_oob_wr = cov_addr_periph_oob_wr + 1;
                    else if (lat_wr_addr[7:0] == 8'h0C || lat_wr_addr[7:0] == 8'h10) begin
                        cov_ro_write_attempt = cov_ro_write_attempt + 1;
                    end else begin
                        cov_addr_valid_wr = cov_addr_valid_wr + 1;
                        if (lat_wr_addr[7:0] == 8'h00 && lat_wr_strb[0]) begin
                            shadow_ctrl_mode <= lat_wr_data[2:0];
                            if (lat_wr_data[3]) cov_csr_soft_rst = cov_csr_soft_rst + 1;
                        end
                        if (lat_wr_addr[7:0] == 8'h08 && lat_wr_strb != 4'b0000) begin
                            cov_csr_threshold_prog = cov_csr_threshold_prog + 1;
                        end
                        if (lat_wr_addr[7:0] == 8'h04 && lat_wr_strb[0] && lat_wr_data[1]) begin
                            cov_csr_w1c_clear = cov_csr_w1c_clear + 1;
                        end
                    end
                end else if (lat_wr_addr[31:8] == 24'h000002) begin
                    cov_gpio_wr = cov_gpio_wr + 1;
                    if (lat_wr_addr[1:0] != 2'b00) cov_addr_unaligned_wr = cov_addr_unaligned_wr + 1;
                    else if (lat_wr_addr[7:0] > 8'h0C) cov_addr_periph_oob_wr = cov_addr_periph_oob_wr + 1;
                    else if (lat_wr_addr[7:0] == 8'h08) cov_ro_write_attempt = cov_ro_write_attempt + 1;
                    else cov_addr_valid_wr = cov_addr_valid_wr + 1;
                end else begin
                    cov_unmapped_wr = cov_unmapped_wr + 1;
                end
            end

            // Read completion coverage
            if (r_hs) begin
                case (s_axi_rresp)
                    RESP_OKAY:   cov_rresp_okay   = cov_rresp_okay + 1;
                    RESP_SLVERR: cov_rresp_slverr = cov_rresp_slverr + 1;
                    RESP_DECERR: cov_rresp_decerr = cov_rresp_decerr + 1;
                endcase

                if (lat_rd_addr[31:8] == 24'h000000) begin
                    cov_reg_bank_rd = cov_reg_bank_rd + 1;
                    if (lat_rd_addr[1:0] != 2'b00) cov_addr_unaligned_rd = cov_addr_unaligned_rd + 1;
                    else if (lat_rd_addr[7:0] > 8'h1C) cov_addr_periph_oob_rd = cov_addr_periph_oob_rd + 1;
                    else cov_addr_valid_rd = cov_addr_valid_rd + 1;
                end else if (lat_rd_addr[31:8] == 24'h000001) begin
                    cov_csr_rd = cov_csr_rd + 1;
                    if (lat_rd_addr[1:0] != 2'b00) cov_addr_unaligned_rd = cov_addr_unaligned_rd + 1;
                    else if (lat_rd_addr[7:0] > 8'h10) cov_addr_periph_oob_rd = cov_addr_periph_oob_rd + 1;
                    else begin
                        cov_addr_valid_rd = cov_addr_valid_rd + 1;
                        if (lat_rd_addr[7:0] == 8'h04) begin
                            if (s_axi_rdata[1] && !s_axi_rdata[2]) cov_csr_irq_masked = cov_csr_irq_masked + 1;
                            if (!s_axi_rdata[0] && s_axi_rdata[1] &&
                                shadow_ctrl_mode[0] && !shadow_ctrl_mode[1]) begin
                                cov_csr_oneshot_complete = cov_csr_oneshot_complete + 1;
                            end
                            if (s_axi_rdata[15:8] >= 8'd2) cov_csr_autoreload_multi = cov_csr_autoreload_multi + 1;
                            if (s_axi_rdata[15:8] == 8'hFF) cov_csr_match_sat = cov_csr_match_sat + 1;
                        end
                    end
                end else if (lat_rd_addr[31:8] == 24'h000002) begin
                    cov_gpio_rd = cov_gpio_rd + 1;
                    if (lat_rd_addr[1:0] != 2'b00) cov_addr_unaligned_rd = cov_addr_unaligned_rd + 1;
                    else if (lat_rd_addr[7:0] > 8'h0C) cov_addr_periph_oob_rd = cov_addr_periph_oob_rd + 1;
                    else cov_addr_valid_rd = cov_addr_valid_rd + 1;
                end else begin
                    cov_unmapped_rd = cov_unmapped_rd + 1;
                end
            end

            // GPIO direction / I/O coverage
            if (gpio_oe == 32'h0000_0000 && gpio_in != 32'h0000_0000) cov_gpio_all_in = cov_gpio_all_in + 1;
            if (gpio_oe == 32'hFFFF_FFFF && gpio_out != 32'h0000_0000) cov_gpio_all_out = cov_gpio_all_out + 1;
            if (gpio_oe != 32'h0000_0000 && gpio_oe != 32'hFFFF_FFFF) cov_gpio_mixed_dir = cov_gpio_mixed_dir + 1;
            if (aresetn_d && (gpio_oe != prev_gpio_oe)) cov_gpio_dir_change = cov_gpio_dir_change + 1;

            if (irq_out && !prev_irq_out) cov_csr_irq_assert = cov_csr_irq_assert + 1;

            prev_gpio_oe <= gpio_oe;
            prev_irq_out <= irq_out;
        end
        aresetn_d <= aresetn;
    end

    // ------------------------------------------------------------------------
    // Coverage Summary Report Task
    // ------------------------------------------------------------------------
    integer total_bins;
    integer hit_bins;

    task report_bin;
        input [8*32-1:0] bin_name;
        input integer    hits;
        begin
            total_bins = total_bins + 1;
            if (hits > 0) hit_bins = hit_bins + 1;
            $display("  %-32s : %6d %s", bin_name, hits, (hits > 0) ? "[HIT]" : "[MISS]");
        end
    endtask

    task print_coverage_report;
        output integer missed_bins;
        begin
            total_bins = 0;
            hit_bins   = 0;
            $display("================ FUNCTIONAL COVERAGE SUMMARY ================");
            $display("  (Simulation scenario coverage only; not formal verification)");
            report_bin("aw_before_w",          cov_aw_before_w);
            report_bin("w_before_aw",          cov_w_before_aw);
            report_bin("aw_w_simultaneous",    cov_aw_w_simul);
            report_bin("rw_same_cycle_hs",     cov_rw_same_cycle_hs);
            report_bin("rw_active_overlap",    cov_rw_active_overlap);
            report_bin("bready_stall",         cov_bready_stall);
            report_bin("bready_long_stall",    cov_bready_long_stall);
            report_bin("rready_stall",         cov_rready_stall);
            report_bin("rready_long_stall",    cov_rready_long_stall);
            report_bin("reg_bank_wr",          cov_reg_bank_wr);
            report_bin("reg_bank_rd",          cov_reg_bank_rd);
            report_bin("csr_wr",               cov_csr_wr);
            report_bin("csr_rd",               cov_csr_rd);
            report_bin("gpio_wr",              cov_gpio_wr);
            report_bin("gpio_rd",              cov_gpio_rd);
            report_bin("unmapped_wr",          cov_unmapped_wr);
            report_bin("unmapped_rd",          cov_unmapped_rd);
            report_bin("addr_valid_wr",        cov_addr_valid_wr);
            report_bin("addr_valid_rd",        cov_addr_valid_rd);
            report_bin("addr_unaligned_wr",    cov_addr_unaligned_wr);
            report_bin("addr_unaligned_rd",    cov_addr_unaligned_rd);
            report_bin("addr_periph_oob_wr",   cov_addr_periph_oob_wr);
            report_bin("addr_periph_oob_rd",   cov_addr_periph_oob_rd);
            report_bin("ro_write_attempt",     cov_ro_write_attempt);
            report_bin("bresp_okay",           cov_bresp_okay);
            report_bin("bresp_slverr",         cov_bresp_slverr);
            report_bin("bresp_decerr",         cov_bresp_decerr);
            report_bin("rresp_okay",           cov_rresp_okay);
            report_bin("rresp_slverr",         cov_rresp_slverr);
            report_bin("rresp_decerr",         cov_rresp_decerr);
            report_bin("wstrb_full_1111",      cov_wstrb_full);
            report_bin("wstrb_zero_0000",      cov_wstrb_zero);
            report_bin("wstrb_lane0_0001",     cov_wstrb_lane0);
            report_bin("wstrb_lane1_0010",     cov_wstrb_lane1);
            report_bin("wstrb_lane2_0100",     cov_wstrb_lane2);
            report_bin("wstrb_lane3_1000",     cov_wstrb_lane3);
            report_bin("wstrb_partial_multi",  cov_wstrb_partial_multi);
            report_bin("reset_idle",           cov_reset_idle);
            report_bin("reset_active_wr",      cov_reset_active_wr);
            report_bin("reset_active_rd",      cov_reset_active_rd);
            report_bin("gpio_all_in",          cov_gpio_all_in);
            report_bin("gpio_all_out",         cov_gpio_all_out);
            report_bin("gpio_mixed_dir",       cov_gpio_mixed_dir);
            report_bin("gpio_dir_change",      cov_gpio_dir_change);
            report_bin("csr_threshold_prog",   cov_csr_threshold_prog);
            report_bin("csr_oneshot_complete", cov_csr_oneshot_complete);
            report_bin("csr_autoreload_multi", cov_csr_autoreload_multi);
            report_bin("csr_irq_assert",       cov_csr_irq_assert);
            report_bin("csr_irq_masked",       cov_csr_irq_masked);
            report_bin("csr_w1c_clear",        cov_csr_w1c_clear);
            report_bin("csr_soft_rst",         cov_csr_soft_rst);
            report_bin("csr_match_sat_0xFF",   cov_csr_match_sat);
            missed_bins = total_bins - hit_bins;
            $display("-------------------------------------------------------------");
            $display("Coverage Bins Hit: %0d / %0d (%0d missed)", hit_bins, total_bins, missed_bins);
            $display("=============================================================");
        end
    endtask

endmodule
