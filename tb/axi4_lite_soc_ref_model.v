// ============================================================================
// Verification Component : axi4_lite_soc_ref_model
// Description            : Independent Transaction-Level AXI4-Lite Scoreboard
//                          and Golden Memory-Mapped Reference Model.
//                          Observes ONLY external subsystem boundary pins
//                          (aclk, aresetn, s_axi_*, gpio_in, gpio_out,
//                          gpio_oe, irq_out).
//
// Architectural Independence:
//   - Does NOT mirror axi4_lite_slave_if's FSM or internal cycle timing.
//   - Never prescribes exact BVALID/RVALID assertion latency; tracks accepted
//     AW, W, and AR transactions through independent FIFO queues (DEPTH=16).
//   - Supports 0-wait pipelined, 1-wait registered, and N-wait-state slaves,
//     arbitrary AW-first / W-first / simultaneous arrival, queued back-to-back
//     beats, and concurrent read/write execution.
//
// Error Detection:
//   - Incorrect BRESP, RRESP, RDATA, gpio_out, gpio_oe, or irq_out.
//   - Unexpected or duplicate B / R completions (response with empty queue).
//   - Missing / stalled transactions via response watchdog timeout and
//     end-of-test check_quiescent verification task.
//   - Clean queue flush & architectural state reset on negedge aresetn, even
//     while AW, W, B, or AR transactions are outstanding.
// ============================================================================

`timescale 1ns / 1ps

module axi4_lite_soc_ref_model #(
    parameter ADDR_WIDTH          = 32,
    parameter DATA_WIDTH          = 32,
    parameter STRB_WIDTH          = (DATA_WIDTH / 8),
    parameter QUEUE_DEPTH         = 16,
    parameter PTR_WIDTH           = 4,
    parameter RESP_TIMEOUT_CYCLES = 256,
    parameter CHECK_PINS          = 1,
    parameter QUIET_ON_ERROR      = 0
) (
    input  wire                  aclk,
    input  wire                  aresetn,

    input  wire [ADDR_WIDTH-1:0] s_axi_awaddr,
    input  wire [2:0]            s_axi_awprot,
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
    input  wire [2:0]            s_axi_arprot,
    input  wire                  s_axi_arvalid,
    input  wire                  s_axi_arready,

    input  wire [DATA_WIDTH-1:0] s_axi_rdata,
    input  wire [1:0]            s_axi_rresp,
    input  wire                  s_axi_rvalid,
    input  wire                  s_axi_rready,

    input  wire [DATA_WIDTH-1:0] gpio_in,
    input  wire [DATA_WIDTH-1:0] gpio_out,
    input  wire [DATA_WIDTH-1:0] gpio_oe,
    input  wire                  irq_out,

    output reg  [31:0]           mismatch_count,
    output reg  [31:0]           missing_txn_count,
    output reg  [31:0]           unexpected_resp_count,
    output reg  [31:0]           checked_wr_txns,
    output reg  [31:0]           checked_rd_txns,
    output reg  [31:0]           pending_wr_count,
    output reg  [31:0]           pending_rd_count
);

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;
    localparam [1:0] RESP_DECERR = 2'b11;

    localparam [31:0] PERIPH_ID_VAL = 32'hA410_0100;
    localparam [31:0] THRESHOLD_RST = 32'h0000_000F;
    localparam [31:0] FAULT_DATA    = 32'hDEAD_BEEF;

    // ------------------------------------------------------------------------
    // Independent AXI4-Lite Transaction Queues
    // ------------------------------------------------------------------------
    // Unpaired AW channel FIFO
    reg [ADDR_WIDTH-1:0] aw_q_addr [0:QUEUE_DEPTH-1];
    reg [PTR_WIDTH-1:0]  aw_head, aw_tail;
    reg [4:0]            aw_cnt;

    // Unpaired W channel FIFO
    reg [DATA_WIDTH-1:0] w_q_data [0:QUEUE_DEPTH-1];
    reg [STRB_WIDTH-1:0] w_q_strb [0:QUEUE_DEPTH-1];
    reg [PTR_WIDTH-1:0]  w_head, w_tail;
    reg [4:0]            w_cnt;

    // Paired Write Transactions awaiting B response completion
    reg [ADDR_WIDTH-1:0] wr_pend_addr [0:QUEUE_DEPTH-1];
    reg [DATA_WIDTH-1:0] wr_pend_data [0:QUEUE_DEPTH-1];
    reg [STRB_WIDTH-1:0] wr_pend_strb [0:QUEUE_DEPTH-1];
    reg [1:0]            wr_pend_resp [0:QUEUE_DEPTH-1];
    reg                  wr_pend_comm [0:QUEUE_DEPTH-1];
    reg [31:0]           wr_pend_age  [0:QUEUE_DEPTH-1];
    reg                  wr_pend_to   [0:QUEUE_DEPTH-1];
    reg [PTR_WIDTH-1:0]  wr_pend_head, wr_pend_tail;
    reg [4:0]            wr_pend_cnt;

    // Accepted Read Transactions awaiting R response completion
    reg [ADDR_WIDTH-1:0] rd_pend_addr [0:QUEUE_DEPTH-1];
    reg [DATA_WIDTH-1:0] rd_pend_data [0:QUEUE_DEPTH-1];
    reg [1:0]            rd_pend_resp [0:QUEUE_DEPTH-1];
    reg                  rd_pend_capt [0:QUEUE_DEPTH-1];
    reg [31:0]           rd_pend_age  [0:QUEUE_DEPTH-1];
    reg                  rd_pend_to   [0:QUEUE_DEPTH-1];
    reg [PTR_WIDTH-1:0]  rd_pend_head, rd_pend_tail;
    reg [4:0]            rd_pend_cnt;

    // ------------------------------------------------------------------------
    // Reference Architectural Register State & Previous-Edge Snapshots
    // ------------------------------------------------------------------------
    reg [31:0] ref_rb0, ref_rb1, ref_rb2, ref_rb3;
    reg [31:0] ref_rb4, ref_rb5, ref_rb6, ref_rb7;

    reg        ref_ctrl_en,      snap_ctrl_en;
    reg        ref_ctrl_ar,      snap_ctrl_ar;
    reg        ref_ctrl_irq,     snap_ctrl_irq;
    reg        ref_ovf,          snap_ovf;
    reg        ref_oneshot_done, snap_oneshot_done;
    reg [7:0]  ref_mcnt,         snap_mcnt;
    reg [31:0] ref_thresh,       snap_thresh;
    reg [31:0] ref_count,        snap_count;

    reg [31:0] ref_gpio_out;
    reg [31:0] ref_gpio_oe;
    reg [31:0] ref_gpio_in_meta;
    reg [31:0] ref_gpio_in_sync;
    reg [31:0] prev_gpio_in_sync;
    reg [31:0] ref_scratch;

    integer q_i;
    integer ref_cycle;

    // External handshake detectors
    wire aw_hs = (s_axi_awvalid === 1'b1) && (s_axi_awready === 1'b1);
    wire w_hs  = (s_axi_wvalid  === 1'b1) && (s_axi_wready  === 1'b1);
    wire b_hs  = (s_axi_bvalid  === 1'b1) && (s_axi_bready  === 1'b1);
    wire ar_hs = (s_axi_arvalid === 1'b1) && (s_axi_arready === 1'b1);
    wire r_hs  = (s_axi_rvalid  === 1'b1) && (s_axi_rready  === 1'b1);

    // ------------------------------------------------------------------------
    // Scalar Head & Pairing Signals (Avoids @* array sensitivity warnings)
    // ------------------------------------------------------------------------
    wire [ADDR_WIDTH-1:0] aw_head_addr = aw_q_addr[aw_head];
    wire [DATA_WIDTH-1:0] w_head_data  = w_q_data[w_head];
    wire [STRB_WIDTH-1:0] w_head_strb  = w_q_strb[w_head];

    wire                  wr_pair_fire = ((aw_cnt > 5'd0) || aw_hs) &&
                                         ((w_cnt  > 5'd0) || w_hs);
    wire [ADDR_WIDTH-1:0] pair_wr_addr = (aw_cnt > 5'd0) ? aw_head_addr : s_axi_awaddr;
    wire [DATA_WIDTH-1:0] pair_wr_data = (w_cnt  > 5'd0) ? w_head_data  : s_axi_wdata;
    wire [STRB_WIDTH-1:0] pair_wr_strb = (w_cnt  > 5'd0) ? w_head_strb  : s_axi_wstrb;

    wire [ADDR_WIDTH-1:0] wr_head_addr = wr_pend_addr[wr_pend_head];
    wire [DATA_WIDTH-1:0] wr_head_data = wr_pend_data[wr_pend_head];
    wire [STRB_WIDTH-1:0] wr_head_strb = wr_pend_strb[wr_pend_head];
    wire [1:0]            wr_head_resp = wr_pend_resp[wr_pend_head];
    wire                  wr_head_comm = wr_pend_comm[wr_pend_head];
    wire [31:0]           wr_head_age  = wr_pend_age[wr_pend_head];
    wire                  wr_head_to   = wr_pend_to[wr_pend_head];

    wire [ADDR_WIDTH-1:0] rd_head_addr = rd_pend_addr[rd_pend_head];
    wire [DATA_WIDTH-1:0] rd_head_data = rd_pend_data[rd_pend_head];
    wire [1:0]            rd_head_resp = rd_pend_resp[rd_pend_head];
    wire                  rd_head_capt = rd_pend_capt[rd_pend_head];
    wire [31:0]           rd_head_age  = rd_pend_age[rd_pend_head];
    wire                  rd_head_to   = rd_pend_to[rd_pend_head];

    // Write commits at most once per pending entry when BVALID presents it
    wire commit_wr_now = (wr_pend_cnt > 5'd0) && (s_axi_bvalid === 1'b1) && !wr_head_comm;
    // Read data/resp captured at most once per pending entry when RVALID presents it
    wire capt_rd_now   = (rd_pend_cnt > 5'd0) && (s_axi_rvalid === 1'b1) && !rd_head_capt;

    // ------------------------------------------------------------------------
    // Pure Memory-Map Write Response Predictor Function
    // ------------------------------------------------------------------------
    function [1:0] predict_wr_resp;
        input [ADDR_WIDTH-1:0] addr;
        begin
            predict_wr_resp = RESP_DECERR;
            if (addr[31:8] == 24'h000000) begin
                if ((addr[1:0] == 2'b00) && (addr[7:2] < 6'd8))
                    predict_wr_resp = RESP_OKAY;
                else
                    predict_wr_resp = RESP_SLVERR;
            end else if (addr[31:8] == 24'h000001) begin
                if ((addr[1:0] == 2'b00) &&
                    (addr[7:0] == 8'h00 || addr[7:0] == 8'h04 || addr[7:0] == 8'h08))
                    predict_wr_resp = RESP_OKAY;
                else
                    predict_wr_resp = RESP_SLVERR;
            end else if (addr[31:8] == 24'h000002) begin
                if ((addr[1:0] == 2'b00) &&
                    (addr[7:0] == 8'h00 || addr[7:0] == 8'h04 || addr[7:0] == 8'h0C))
                    predict_wr_resp = RESP_OKAY;
                else
                    predict_wr_resp = RESP_SLVERR;
            end else begin
                predict_wr_resp = RESP_DECERR;
            end
        end
    endfunction

    function [31:0] apply_wstrb;
        input [31:0] old_val;
        input [31:0] new_val;
        input [3:0]  strb;
        begin
            apply_wstrb[ 7: 0] = strb[0] ? new_val[ 7: 0] : old_val[ 7: 0];
            apply_wstrb[15: 8] = strb[1] ? new_val[15: 8] : old_val[15: 8];
            apply_wstrb[23:16] = strb[2] ? new_val[23:16] : old_val[23:16];
            apply_wstrb[31:24] = strb[3] ? new_val[31:24] : old_val[31:24];
        end
    endfunction

    // ------------------------------------------------------------------------
    // Combinational Next-State for CSR & Read Sampling at Edge E_{k-1}
    // ------------------------------------------------------------------------
    wire wr_head_ok        = (wr_head_resp == RESP_OKAY);
    wire wr_commit_ctrl    = commit_wr_now && wr_head_ok && (wr_head_addr == 32'h0000_0100) && wr_head_strb[0];
    wire wr_commit_stat    = commit_wr_now && wr_head_ok && (wr_head_addr == 32'h0000_0104) && wr_head_strb[0];
    wire wr_commit_thresh  = commit_wr_now && wr_head_ok && (wr_head_addr == 32'h0000_0108);
    wire wr_commit_gpio_o  = commit_wr_now && wr_head_ok && (wr_head_addr == 32'h0000_0200);
    wire wr_commit_gpio_oe = commit_wr_now && wr_head_ok && (wr_head_addr == 32'h0000_0204);

    wire w_soft_rst        = wr_commit_ctrl && wr_head_data[3];
    wire w_w1c_clear       = wr_commit_stat && wr_head_data[1];

    // State prior to E_{k-1} (used both for CSR commit rebase and read snapshot)
    wire snap_counter_active = snap_ctrl_en && !snap_oneshot_done;
    wire snap_irq_pending    = snap_ovf && snap_ctrl_irq;
    wire snap_match_event    = snap_counter_active && !w_soft_rst && (snap_count >= snap_thresh);

    // Post-E_{k-1} state after folding any commit_wr_now (authoritative present state)
    reg        post_ctrl_en, post_ctrl_ar, post_ctrl_irq;
    reg        post_ovf, post_oneshot_done;
    reg [7:0]  post_mcnt;
    reg [31:0] post_thresh, post_count;

    always @(*) begin
        if (commit_wr_now) begin
            post_ctrl_en  = wr_commit_ctrl ? wr_head_data[0] : snap_ctrl_en;
            post_ctrl_ar  = wr_commit_ctrl ? wr_head_data[1] : snap_ctrl_ar;
            post_ctrl_irq = wr_commit_ctrl ? wr_head_data[2] : snap_ctrl_irq;
            post_thresh   = wr_commit_thresh ? apply_wstrb(snap_thresh, wr_head_data, wr_head_strb)
                                             : snap_thresh;

            if (snap_match_event)       post_ovf = 1'b1;
            else if (w_w1c_clear)       post_ovf = 1'b0;
            else                        post_ovf = snap_ovf;

            if (snap_match_event && (snap_mcnt != 8'hFF))
                post_mcnt = snap_mcnt + 8'h01;
            else
                post_mcnt = snap_mcnt;

            if (w_soft_rst || !snap_ctrl_en || (wr_commit_ctrl && (!wr_head_data[0] || wr_head_data[1])))
                post_oneshot_done = 1'b0;
            else if (snap_match_event && !snap_ctrl_ar)
                post_oneshot_done = 1'b1;
            else
                post_oneshot_done = snap_oneshot_done;

            if (w_soft_rst)               post_count = 32'd0;
            else if (snap_counter_active) post_count = snap_match_event ? 32'd0 : (snap_count + 32'd1);
            else                          post_count = snap_count;
        end else begin
            post_ctrl_en      = ref_ctrl_en;
            post_ctrl_ar      = ref_ctrl_ar;
            post_ctrl_irq     = ref_ctrl_irq;
            post_ovf          = ref_ovf;
            post_oneshot_done = ref_oneshot_done;
            post_mcnt         = ref_mcnt;
            post_thresh       = ref_thresh;
            post_count        = ref_count;
        end
    end

    wire        post_counter_active = post_ctrl_en && !post_oneshot_done;
    wire        post_irq_pending    = post_ovf && post_ctrl_irq;
    wire        post_match_event    = post_counter_active && (post_count >= post_thresh);

    wire [31:0] exp_gpio_out_now = wr_commit_gpio_o
                                   ? apply_wstrb(ref_gpio_out, wr_head_data, wr_head_strb)
                                   : ref_gpio_out;
    wire [31:0] exp_gpio_oe_now  = wr_commit_gpio_oe
                                   ? apply_wstrb(ref_gpio_oe, wr_head_data, wr_head_strb)
                                   : ref_gpio_oe;

    // ------------------------------------------------------------------------
    // Combinational Read Predictor (Pre-Write Snapshot at E_{k-1} When RVALID Asserts)
    // ------------------------------------------------------------------------
    reg [31:0] rd_data_pred;
    reg [1:0]  rd_resp_pred;

    always @(*) begin
        rd_data_pred = 32'h0000_0000;
        rd_resp_pred = RESP_DECERR;
        if (rd_head_addr[31:8] == 24'h000000) begin
            if ((rd_head_addr[1:0] == 2'b00) && (rd_head_addr[7:2] < 6'd8)) begin
                rd_resp_pred = RESP_OKAY;
                case (rd_head_addr[4:2])
                    3'd0: rd_data_pred = ref_rb0;
                    3'd1: rd_data_pred = ref_rb1;
                    3'd2: rd_data_pred = ref_rb2;
                    3'd3: rd_data_pred = ref_rb3;
                    3'd4: rd_data_pred = ref_rb4;
                    3'd5: rd_data_pred = ref_rb5;
                    3'd6: rd_data_pred = ref_rb6;
                    default: rd_data_pred = ref_rb7;
                endcase
            end else begin
                rd_resp_pred = RESP_SLVERR;
                rd_data_pred = 32'h0000_0000;
            end
        end else if (rd_head_addr[31:8] == 24'h000001) begin
            if (rd_head_addr[1:0] == 2'b00) begin
                case (rd_head_addr[7:0])
                    8'h00: begin
                        rd_resp_pred = RESP_OKAY;
                        rd_data_pred = {28'd0, 1'b0, snap_ctrl_irq, snap_ctrl_ar, snap_ctrl_en};
                    end
                    8'h04: begin
                        rd_resp_pred = RESP_OKAY;
                        rd_data_pred = {16'd0, snap_mcnt, 5'd0, snap_irq_pending, snap_ovf, snap_counter_active};
                    end
                    8'h08: begin rd_resp_pred = RESP_OKAY; rd_data_pred = snap_thresh; end
                    8'h0C: begin rd_resp_pred = RESP_OKAY; rd_data_pred = snap_count; end
                    8'h10: begin rd_resp_pred = RESP_OKAY; rd_data_pred = PERIPH_ID_VAL; end
                    default: begin rd_resp_pred = RESP_SLVERR; rd_data_pred = 32'h0000_0000; end
                endcase
            end else begin
                rd_resp_pred = RESP_SLVERR;
                rd_data_pred = 32'h0000_0000;
            end
        end else if (rd_head_addr[31:8] == 24'h000002) begin
            if (rd_head_addr[1:0] == 2'b00) begin
                case (rd_head_addr[7:0])
                    8'h00: begin rd_resp_pred = RESP_OKAY; rd_data_pred = ref_gpio_out; end
                    8'h04: begin rd_resp_pred = RESP_OKAY; rd_data_pred = ref_gpio_oe; end
                    8'h08: begin rd_resp_pred = RESP_OKAY; rd_data_pred = prev_gpio_in_sync; end
                    8'h0C: begin rd_resp_pred = RESP_OKAY; rd_data_pred = ref_scratch; end
                    default: begin rd_resp_pred = RESP_SLVERR; rd_data_pred = 32'h0000_0000; end
                endcase
            end else begin
                rd_resp_pred = RESP_SLVERR;
                rd_data_pred = 32'h0000_0000;
            end
        end else begin
            rd_resp_pred = RESP_DECERR;
            rd_data_pred = FAULT_DATA;
        end
    end

    wire [1:0]            exp_rresp_check = capt_rd_now ? rd_resp_pred : rd_head_resp;
    wire [DATA_WIDTH-1:0] exp_rdata_check = capt_rd_now ? rd_data_pred : rd_head_data;

    // ------------------------------------------------------------------------
    // Initialization & End-of-Test Quiescence Check Task
    // ------------------------------------------------------------------------
    initial begin
        mismatch_count        = 0;
        missing_txn_count     = 0;
        unexpected_resp_count = 0;
        checked_wr_txns       = 0;
        checked_rd_txns       = 0;
        pending_wr_count      = 0;
        pending_rd_count      = 0;
        ref_cycle             = 0;
    end

    task check_quiescent;
        output integer pending_errors;
        begin
            pending_errors = 0;
            if (aw_cnt != 5'd0) begin
                if (QUIET_ON_ERROR == 0)
                    $display("[SCOREBOARD ERROR][MISSING] t=%0t Unpaired AW channel transaction(s) left pending: count=%0d",
                             $time, aw_cnt);
                pending_errors    = pending_errors + 1;
                missing_txn_count = missing_txn_count + 1;
                mismatch_count    = mismatch_count + 1;
            end
            if (w_cnt != 5'd0) begin
                if (QUIET_ON_ERROR == 0)
                    $display("[SCOREBOARD ERROR][MISSING] t=%0t Unpaired W channel transaction(s) left pending: count=%0d",
                             $time, w_cnt);
                pending_errors    = pending_errors + 1;
                missing_txn_count = missing_txn_count + 1;
                mismatch_count    = mismatch_count + 1;
            end
            if (wr_pend_cnt != 5'd0) begin
                if (QUIET_ON_ERROR == 0)
                    $display("[SCOREBOARD ERROR][MISSING] t=%0t Paired write transaction(s) missing B response: count=%0d",
                             $time, wr_pend_cnt);
                pending_errors    = pending_errors + 1;
                missing_txn_count = missing_txn_count + 1;
                mismatch_count    = mismatch_count + 1;
            end
            if (rd_pend_cnt != 5'd0) begin
                if (QUIET_ON_ERROR == 0)
                    $display("[SCOREBOARD ERROR][MISSING] t=%0t Accepted read transaction(s) missing R response: count=%0d",
                             $time, rd_pend_cnt);
                pending_errors    = pending_errors + 1;
                missing_txn_count = missing_txn_count + 1;
                mismatch_count    = mismatch_count + 1;
            end
        end
    endtask

    // ------------------------------------------------------------------------
    // Scoreboard Sequential Engine & Checker
    // ------------------------------------------------------------------------
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            aw_head          <= {PTR_WIDTH{1'b0}};
            aw_tail          <= {PTR_WIDTH{1'b0}};
            aw_cnt           <= 5'd0;
            w_head           <= {PTR_WIDTH{1'b0}};
            w_tail           <= {PTR_WIDTH{1'b0}};
            w_cnt            <= 5'd0;
            wr_pend_head     <= {PTR_WIDTH{1'b0}};
            wr_pend_tail     <= {PTR_WIDTH{1'b0}};
            wr_pend_cnt      <= 5'd0;
            rd_pend_head     <= {PTR_WIDTH{1'b0}};
            rd_pend_tail     <= {PTR_WIDTH{1'b0}};
            rd_pend_cnt      <= 5'd0;
            pending_wr_count <= 32'd0;
            pending_rd_count <= 32'd0;

            for (q_i = 0; q_i < QUEUE_DEPTH; q_i = q_i + 1) begin
                aw_q_addr[q_i]    <= {ADDR_WIDTH{1'b0}};
                w_q_data[q_i]     <= {DATA_WIDTH{1'b0}};
                w_q_strb[q_i]     <= {STRB_WIDTH{1'b0}};
                wr_pend_addr[q_i] <= {ADDR_WIDTH{1'b0}};
                wr_pend_data[q_i] <= {DATA_WIDTH{1'b0}};
                wr_pend_strb[q_i] <= {STRB_WIDTH{1'b0}};
                wr_pend_resp[q_i] <= RESP_OKAY;
                wr_pend_comm[q_i] <= 1'b0;
                wr_pend_age[q_i]  <= 32'd0;
                wr_pend_to[q_i]   <= 1'b0;
                rd_pend_addr[q_i] <= {ADDR_WIDTH{1'b0}};
                rd_pend_data[q_i] <= {DATA_WIDTH{1'b0}};
                rd_pend_resp[q_i] <= RESP_OKAY;
                rd_pend_capt[q_i] <= 1'b0;
                rd_pend_age[q_i]  <= 32'd0;
                rd_pend_to[q_i]   <= 1'b0;
            end

            ref_rb0 <= 32'd0; ref_rb1 <= 32'd0; ref_rb2 <= 32'd0; ref_rb3 <= 32'd0;
            ref_rb4 <= 32'd0; ref_rb5 <= 32'd0; ref_rb6 <= 32'd0; ref_rb7 <= 32'd0;

            ref_ctrl_en       <= 1'b0; snap_ctrl_en      <= 1'b0;
            ref_ctrl_ar       <= 1'b0; snap_ctrl_ar      <= 1'b0;
            ref_ctrl_irq      <= 1'b0; snap_ctrl_irq     <= 1'b0;
            ref_ovf           <= 1'b0; snap_ovf          <= 1'b0;
            ref_oneshot_done  <= 1'b0; snap_oneshot_done <= 1'b0;
            ref_mcnt          <= 8'd0; snap_mcnt         <= 8'd0;
            ref_thresh        <= THRESHOLD_RST; snap_thresh <= THRESHOLD_RST;
            ref_count         <= 32'd0; snap_count       <= 32'd0;

            ref_gpio_out      <= 32'd0;
            ref_gpio_oe       <= 32'd0;
            ref_gpio_in_meta  <= 32'd0;
            ref_gpio_in_sync  <= 32'd0;
            prev_gpio_in_sync <= 32'd0;
            ref_scratch       <= 32'd0;
        end else begin
            ref_cycle = ref_cycle + 1;

            // ----------------------------------------------------------------
            // 1. Check Peripheral Boundary Pins (GPIO Outputs & IRQ)
            // ----------------------------------------------------------------
            if (CHECK_PINS != 0) begin
                if (gpio_out !== exp_gpio_out_now) begin
                    if (QUIET_ON_ERROR == 0)
                        $display("[REF MISMATCH] cycle=%0d t=%0t gpio_out got=0x%08h exp=0x%08h",
                                 ref_cycle, $time, gpio_out, exp_gpio_out_now);
                    mismatch_count = mismatch_count + 1;
                end
                if (gpio_oe !== exp_gpio_oe_now) begin
                    if (QUIET_ON_ERROR == 0)
                        $display("[REF MISMATCH] cycle=%0d t=%0t gpio_oe got=0x%08h exp=0x%08h",
                                 ref_cycle, $time, gpio_oe, exp_gpio_oe_now);
                    mismatch_count = mismatch_count + 1;
                end
                if (irq_out !== post_irq_pending) begin
                    if (QUIET_ON_ERROR == 0)
                        $display("[REF MISMATCH] cycle=%0d t=%0t irq_out got=%b exp=%b",
                                 ref_cycle, $time, irq_out, post_irq_pending);
                    mismatch_count = mismatch_count + 1;
                end
            end

            // ----------------------------------------------------------------
            // 2. Check Write Response Handshake (Unexpected / Duplicate / BRESP)
            // ----------------------------------------------------------------
            if (b_hs) begin
                if (wr_pend_cnt == 5'd0) begin
                    if (QUIET_ON_ERROR == 0)
                        $display("[REF MISMATCH][UNEXPECTED/DUP B] cycle=%0d t=%0t Unexpected or duplicate B response bresp=%b",
                                 ref_cycle, $time, s_axi_bresp);
                    unexpected_resp_count = unexpected_resp_count + 1;
                    mismatch_count        = mismatch_count + 1;
                end else begin
                    if (s_axi_bresp !== wr_head_resp) begin
                        if (QUIET_ON_ERROR == 0)
                            $display("[REF MISMATCH][BRESP] cycle=%0d t=%0t addr=0x%08h got=%b exp=%b",
                                     ref_cycle, $time, wr_head_addr, s_axi_bresp, wr_head_resp);
                        mismatch_count = mismatch_count + 1;
                    end
                    checked_wr_txns = checked_wr_txns + 1;
                end
            end

            // ----------------------------------------------------------------
            // 3. Check Read Response Handshake (Unexpected / Duplicate / RDATA+RRESP)
            // ----------------------------------------------------------------
            if (r_hs) begin
                if (rd_pend_cnt == 5'd0) begin
                    if (QUIET_ON_ERROR == 0)
                        $display("[REF MISMATCH][UNEXPECTED/DUP R] cycle=%0d t=%0t Unexpected or duplicate R response rresp=%b rdata=0x%08h",
                                 ref_cycle, $time, s_axi_rresp, s_axi_rdata);
                    unexpected_resp_count = unexpected_resp_count + 1;
                    mismatch_count        = mismatch_count + 1;
                end else begin
                    if (s_axi_rresp !== exp_rresp_check || s_axi_rdata !== exp_rdata_check) begin
                        if (QUIET_ON_ERROR == 0)
                            $display("[REF MISMATCH][RDATA/RRESP] cycle=%0d t=%0t addr=0x%08h got=(%b,0x%08h) exp=(%b,0x%08h)",
                                     ref_cycle, $time, rd_head_addr, s_axi_rresp, s_axi_rdata,
                                     exp_rresp_check, exp_rdata_check);
                        mismatch_count = mismatch_count + 1;
                    end
                    checked_rd_txns = checked_rd_txns + 1;
                end
            end

            // ----------------------------------------------------------------
            // 4. Advance Independent AW / W Channel Capture & Pairing Queues
            // ----------------------------------------------------------------
            if (wr_pair_fire) begin
                if (aw_cnt > 5'd0) begin
                    aw_head <= aw_head + 1'b1;
                    if (aw_hs) begin
                        aw_q_addr[aw_tail] <= s_axi_awaddr;
                        aw_tail            <= aw_tail + 1'b1;
                    end else begin
                        aw_cnt <= aw_cnt - 5'd1;
                    end
                end
                if (w_cnt > 5'd0) begin
                    w_head <= w_head + 1'b1;
                    if (w_hs) begin
                        w_q_data[w_tail] <= s_axi_wdata;
                        w_q_strb[w_tail] <= s_axi_wstrb;
                        w_tail           <= w_tail + 1'b1;
                    end else begin
                        w_cnt <= w_cnt - 5'd1;
                    end
                end
            end else begin
                if (aw_hs) begin
                    if (aw_cnt >= QUEUE_DEPTH) begin
                        $display("[REF MISMATCH] cycle=%0d t=%0t AW queue overflow!", ref_cycle, $time);
                        mismatch_count = mismatch_count + 1;
                    end else begin
                        aw_q_addr[aw_tail] <= s_axi_awaddr;
                        aw_tail            <= aw_tail + 1'b1;
                        aw_cnt             <= aw_cnt + 5'd1;
                    end
                end
                if (w_hs) begin
                    if (w_cnt >= QUEUE_DEPTH) begin
                        $display("[REF MISMATCH] cycle=%0d t=%0t W queue overflow!", ref_cycle, $time);
                        mismatch_count = mismatch_count + 1;
                    end else begin
                        w_q_data[w_tail] <= s_axi_wdata;
                        w_q_strb[w_tail] <= s_axi_wstrb;
                        w_tail           <= w_tail + 1'b1;
                        w_cnt            <= w_cnt + 5'd1;
                    end
                end
            end

            // ----------------------------------------------------------------
            // 5. Manage Pending Write Queue (Enqueue, Commit State, Age, Pop)
            // ----------------------------------------------------------------
            if (wr_pair_fire) begin
                if ((wr_pend_cnt >= QUEUE_DEPTH) && !(b_hs && (wr_pend_cnt > 5'd0))) begin
                    $display("[REF MISMATCH] cycle=%0d t=%0t Write pending queue overflow!", ref_cycle, $time);
                    mismatch_count = mismatch_count + 1;
                end else begin
                    wr_pend_addr[wr_pend_tail] <= pair_wr_addr;
                    wr_pend_data[wr_pend_tail] <= pair_wr_data;
                    wr_pend_strb[wr_pend_tail] <= pair_wr_strb;
                    wr_pend_resp[wr_pend_tail] <= predict_wr_resp(pair_wr_addr);
                    wr_pend_comm[wr_pend_tail] <= 1'b0;
                    wr_pend_age[wr_pend_tail]  <= 32'd0;
                    wr_pend_to[wr_pend_tail]   <= 1'b0;
                    wr_pend_tail               <= wr_pend_tail + 1'b1;
                end
            end

            if (b_hs && (wr_pend_cnt > 5'd0)) begin
                wr_pend_head <= wr_pend_head + 1'b1;
            end else if ((wr_pend_cnt > 5'd0) && (s_axi_bvalid === 1'b1) && !wr_head_comm) begin
                wr_pend_comm[wr_pend_head] <= 1'b1;
            end

            // Timeout watchdog while waiting for BVALID (ignores BREADY stalls)
            if ((wr_pend_cnt > 5'd0) && (!b_hs)) begin
                if (s_axi_bvalid === 1'b0) begin
                    wr_pend_age[wr_pend_head] <= wr_head_age + 32'd1;
                    if ((RESP_TIMEOUT_CYCLES > 0) && !wr_head_to &&
                        (wr_head_age + 32'd1 >= RESP_TIMEOUT_CYCLES)) begin
                        if (QUIET_ON_ERROR == 0)
                            $display("[REF MISMATCH][MISSING B] cycle=%0d t=%0t Write addr=0x%08h timed out waiting for BVALID (%0d cycles)",
                                     ref_cycle, $time, wr_head_addr, RESP_TIMEOUT_CYCLES);
                        missing_txn_count       = missing_txn_count + 1;
                        mismatch_count          = mismatch_count + 1;
                        wr_pend_to[wr_pend_head] <= 1'b1;
                    end
                end
            end

            // Update wr_pend_cnt & exposed count
            case ({wr_pair_fire, (b_hs && (wr_pend_cnt > 5'd0))})
                2'b10: begin
                    if (wr_pend_cnt < QUEUE_DEPTH) begin
                        wr_pend_cnt      <= wr_pend_cnt + 5'd1;
                        pending_wr_count <= wr_pend_cnt + 5'd1;
                    end
                end
                2'b01: begin
                    wr_pend_cnt      <= wr_pend_cnt - 5'd1;
                    pending_wr_count <= wr_pend_cnt - 5'd1;
                end
                default: begin
                    pending_wr_count <= wr_pend_cnt;
                end
            endcase

            // ----------------------------------------------------------------
            // 6. Manage Pending Read Queue (Enqueue, Snapshot Capture, Age, Pop)
            // ----------------------------------------------------------------
            if (ar_hs) begin
                if ((rd_pend_cnt >= QUEUE_DEPTH) && !(r_hs && (rd_pend_cnt > 5'd0))) begin
                    $display("[REF MISMATCH] cycle=%0d t=%0t Read pending queue overflow!", ref_cycle, $time);
                    mismatch_count = mismatch_count + 1;
                end else begin
                    rd_pend_addr[rd_pend_tail] <= s_axi_araddr;
                    rd_pend_data[rd_pend_tail] <= 32'd0;
                    rd_pend_resp[rd_pend_tail] <= RESP_OKAY;
                    rd_pend_capt[rd_pend_tail] <= 1'b0;
                    rd_pend_age[rd_pend_tail]  <= 32'd0;
                    rd_pend_to[rd_pend_tail]   <= 1'b0;
                    rd_pend_tail               <= rd_pend_tail + 1'b1;
                end
            end

            if (r_hs && (rd_pend_cnt > 5'd0)) begin
                rd_pend_head <= rd_pend_head + 1'b1;
            end else if (capt_rd_now) begin
                rd_pend_capt[rd_pend_head] <= 1'b1;
                rd_pend_data[rd_pend_head] <= rd_data_pred;
                rd_pend_resp[rd_pend_head] <= rd_resp_pred;
            end

            if ((rd_pend_cnt > 5'd0) && !(r_hs && (rd_pend_cnt > 5'd0))) begin
                if (s_axi_rvalid === 1'b0) begin
                    rd_pend_age[rd_pend_head] <= rd_head_age + 32'd1;
                    if ((RESP_TIMEOUT_CYCLES > 0) && !rd_head_to &&
                        (rd_head_age + 32'd1 >= RESP_TIMEOUT_CYCLES)) begin
                        if (QUIET_ON_ERROR == 0)
                            $display("[REF MISMATCH][MISSING R] cycle=%0d t=%0t Read addr=0x%08h timed out waiting for RVALID (%0d cycles)",
                                     ref_cycle, $time, rd_head_addr, RESP_TIMEOUT_CYCLES);
                        missing_txn_count       = missing_txn_count + 1;
                        mismatch_count          = mismatch_count + 1;
                        rd_pend_to[rd_pend_head] <= 1'b1;
                    end
                end
            end

            case ({ar_hs, (r_hs && (rd_pend_cnt > 5'd0))})
                2'b10: begin
                    if (rd_pend_cnt < QUEUE_DEPTH) begin
                        rd_pend_cnt      <= rd_pend_cnt + 5'd1;
                        pending_rd_count <= rd_pend_cnt + 5'd1;
                    end
                end
                2'b01: begin
                    rd_pend_cnt      <= rd_pend_cnt - 5'd1;
                    pending_rd_count <= rd_pend_cnt - 5'd1;
                end
                default: begin
                    pending_rd_count <= rd_pend_cnt;
                end
            endcase

            // ----------------------------------------------------------------
            // 7. Commit Static Memory-Map Writes & Advance Hardware Peripherals
            // ----------------------------------------------------------------
            if (commit_wr_now && wr_head_ok) begin
                if (wr_head_addr[31:8] == 24'h000000) begin
                    case (wr_head_addr[4:2])
                        3'd0: ref_rb0 <= apply_wstrb(ref_rb0, wr_head_data, wr_head_strb);
                        3'd1: ref_rb1 <= apply_wstrb(ref_rb1, wr_head_data, wr_head_strb);
                        3'd2: ref_rb2 <= apply_wstrb(ref_rb2, wr_head_data, wr_head_strb);
                        3'd3: ref_rb3 <= apply_wstrb(ref_rb3, wr_head_data, wr_head_strb);
                        3'd4: ref_rb4 <= apply_wstrb(ref_rb4, wr_head_data, wr_head_strb);
                        3'd5: ref_rb5 <= apply_wstrb(ref_rb5, wr_head_data, wr_head_strb);
                        3'd6: ref_rb6 <= apply_wstrb(ref_rb6, wr_head_data, wr_head_strb);
                        default: ref_rb7 <= apply_wstrb(ref_rb7, wr_head_data, wr_head_strb);
                    endcase
                end else if (wr_head_addr == 32'h0000_0200) begin
                    ref_gpio_out <= apply_wstrb(ref_gpio_out, wr_head_data, wr_head_strb);
                end else if (wr_head_addr == 32'h0000_0204) begin
                    ref_gpio_oe  <= apply_wstrb(ref_gpio_oe, wr_head_data, wr_head_strb);
                end else if (wr_head_addr == 32'h0000_020C) begin
                    ref_scratch  <= apply_wstrb(ref_scratch, wr_head_data, wr_head_strb);
                end
            end

            // Preserve 2-stage GPIO input synchronizer mirror + 1-cycle read snapshot
            ref_gpio_in_meta  <= gpio_in;
            ref_gpio_in_sync  <= ref_gpio_in_meta;
            prev_gpio_in_sync <= ref_gpio_in_sync;

            // Save E_{k-1} post-commit CSR state as next cycle's snapshot
            snap_ctrl_en      <= post_ctrl_en;
            snap_ctrl_ar      <= post_ctrl_ar;
            snap_ctrl_irq     <= post_ctrl_irq;
            snap_ovf          <= post_ovf;
            snap_oneshot_done <= post_oneshot_done;
            snap_mcnt         <= post_mcnt;
            snap_thresh       <= post_thresh;
            snap_count        <= post_count;

            // Advance CSR registers across edge E_k
            ref_ctrl_en       <= post_ctrl_en;
            ref_ctrl_ar       <= post_ctrl_ar;
            ref_ctrl_irq      <= post_ctrl_irq;
            ref_thresh        <= post_thresh;

            if (post_match_event) begin
                ref_ovf <= 1'b1;
            end else begin
                ref_ovf <= post_ovf;
            end

            if (post_match_event && (post_mcnt != 8'hFF)) begin
                ref_mcnt <= post_mcnt + 8'h01;
            end else begin
                ref_mcnt <= post_mcnt;
            end

            if (!post_ctrl_en) begin
                ref_oneshot_done <= 1'b0;
            end else if (post_match_event && !post_ctrl_ar) begin
                ref_oneshot_done <= 1'b1;
            end else begin
                ref_oneshot_done <= post_oneshot_done;
            end

            if (post_counter_active) begin
                if (post_match_event) ref_count <= 32'd0;
                else                  ref_count <= post_count + 32'd1;
            end else begin
                ref_count <= post_count;
            end
        end
    end

endmodule
