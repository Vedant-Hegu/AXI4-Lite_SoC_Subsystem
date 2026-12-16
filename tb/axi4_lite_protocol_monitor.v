// ============================================================================
// Verification Component : axi4_lite_protocol_monitor
// Description            : Reusable Verilog-2001 AXI4-Lite Protocol Monitor.
//                          Passively observes all 5 AXI4-Lite channels and
//                          reports exact clock cycle, simulation time, and
//                          offending signal on any protocol violation.
//
// Checked Rules:
//   1. VALID signals remain asserted until READY handshake completes.
//   2. Channel payloads (AWADDR/PROT, WDATA/WSTRB, BRESP, ARADDR/PROT,
//      RDATA/RRESP) remain unchanged while VALID=1 and READY=0.
//   3. BVALID/BRESP and RVALID/RDATA/RRESP remain stable under backpressure.
//   4. No duplicate transaction acceptance (> MAX_OUTSTANDING) or response
//      without a prior accepted request (EXOKAY 2'b01 also rejected).
//   5. Correct reset behavior (VALID=0 during reset; immediate async drop on
//      BVALID/RVALID).
//   6. No unexpected X/Z values on control or active payload lines after reset.
// ============================================================================

`timescale 1ns / 1ps

module axi4_lite_protocol_monitor #(
    parameter ADDR_WIDTH         = 32,
    parameter DATA_WIDTH         = 32,
    parameter STRB_WIDTH         = (DATA_WIDTH / 8),
    parameter MAX_OUTSTANDING_WR = 1,
    parameter MAX_OUTSTANDING_RD = 1,
    parameter [8*32-1:0] NAME    = "AXI4L_MON"
) (
    input  wire                    aclk,
    input  wire                    aresetn,

    input  wire [ADDR_WIDTH-1:0]   s_axi_awaddr,
    input  wire [2:0]              s_axi_awprot,
    input  wire                    s_axi_awvalid,
    input  wire                    s_axi_awready,

    input  wire [DATA_WIDTH-1:0]   s_axi_wdata,
    input  wire [STRB_WIDTH-1:0]   s_axi_wstrb,
    input  wire                    s_axi_wvalid,
    input  wire                    s_axi_wready,

    input  wire [1:0]              s_axi_bresp,
    input  wire                    s_axi_bvalid,
    input  wire                    s_axi_bready,

    input  wire [ADDR_WIDTH-1:0]   s_axi_araddr,
    input  wire [2:0]              s_axi_arprot,
    input  wire                    s_axi_arvalid,
    input  wire                    s_axi_arready,

    input  wire [DATA_WIDTH-1:0]   s_axi_rdata,
    input  wire [1:0]              s_axi_rresp,
    input  wire                    s_axi_rvalid,
    input  wire                    s_axi_rready,

    output reg  [31:0]             violation_count,
    output reg  [31:0]             cycle_count
);

    localparam [1:0] RESP_EXOKAY = 2'b01;

    // History registers
    reg                    aresetn_d;
    reg                    awvalid_d, awready_d;
    reg [ADDR_WIDTH-1:0]   awaddr_d;
    reg [2:0]              awprot_d;

    reg                    wvalid_d, wready_d;
    reg [DATA_WIDTH-1:0]   wdata_d;
    reg [STRB_WIDTH-1:0]   wstrb_d;

    reg                    bvalid_d, bready_d;
    reg [1:0]              bresp_d;

    reg                    arvalid_d, arready_d;
    reg [ADDR_WIDTH-1:0]   araddr_d;
    reg [2:0]              arprot_d;

    reg                    rvalid_d, rready_d;
    reg [DATA_WIDTH-1:0]   rdata_d;
    reg [1:0]              rresp_d;

    // Outstanding transaction counters
    integer aw_accept_cnt;
    integer w_accept_cnt;
    integer b_comp_cnt;
    integer ar_accept_cnt;
    integer r_comp_cnt;

    wire aw_hs = (s_axi_awvalid === 1'b1) && (s_axi_awready === 1'b1);
    wire w_hs  = (s_axi_wvalid  === 1'b1) && (s_axi_wready  === 1'b1);
    wire b_hs  = (s_axi_bvalid  === 1'b1) && (s_axi_bready  === 1'b1);
    wire ar_hs = (s_axi_arvalid === 1'b1) && (s_axi_arready === 1'b1);
    wire r_hs  = (s_axi_rvalid  === 1'b1) && (s_axi_rready  === 1'b1);

    initial begin
        violation_count = 0;
        cycle_count     = 0;
        aresetn_d       = 1'b0;
        awvalid_d       = 1'b0; awready_d = 1'b0; awaddr_d = 0; awprot_d = 0;
        wvalid_d        = 1'b0; wready_d  = 1'b0; wdata_d  = 0; wstrb_d  = 0;
        bvalid_d        = 1'b0; bready_d  = 1'b0; bresp_d  = 0;
        arvalid_d       = 1'b0; arready_d = 1'b0; araddr_d = 0; arprot_d = 0;
        rvalid_d        = 1'b0; rready_d  = 1'b0; rdata_d  = 0; rresp_d  = 0;
        aw_accept_cnt   = 0;
        w_accept_cnt    = 0;
        b_comp_cnt      = 0;
        ar_accept_cnt   = 0;
        r_comp_cnt      = 0;
    end

    task report_violation;
        input [8*24-1:0] sig_name;
        input [8*64-1:0] detail;
        begin
            $display("[PROTO VIOLATION][%0s] cycle=%0d t=%0t signal=%0s : %0s",
                     NAME, cycle_count, $time, sig_name, detail);
            violation_count = violation_count + 1;
        end
    endtask

    // Check asynchronous reset clearing on slave VALID outputs
    always @(negedge aresetn) begin
        #1;
        if (aresetn === 1'b0) begin
            if (s_axi_bvalid !== 1'b0) begin
                report_violation("s_axi_bvalid", "BVALID failed to clear asynchronously on negedge aresetn");
            end
            if (s_axi_rvalid !== 1'b0) begin
                report_violation("s_axi_rvalid", "RVALID failed to clear asynchronously on negedge aresetn");
            end
        end
    end

    // Main cycle-by-cycle synchronous monitor
    always @(posedge aclk) begin
        cycle_count = cycle_count + 1;

        if (aresetn === 1'b0) begin
            // Rule 5: Reset behavior at clock edges while reset is held
            if (s_axi_awvalid !== 1'b0) report_violation("s_axi_awvalid", "AWVALID must be 0 during reset");
            if (s_axi_wvalid  !== 1'b0) report_violation("s_axi_wvalid",  "WVALID must be 0 during reset");
            if (s_axi_bvalid  !== 1'b0) report_violation("s_axi_bvalid",  "BVALID must be 0 during reset");
            if (s_axi_arvalid !== 1'b0) report_violation("s_axi_arvalid", "ARVALID must be 0 during reset");
            if (s_axi_rvalid  !== 1'b0) report_violation("s_axi_rvalid",  "RVALID must be 0 during reset");

            aw_accept_cnt = 0;
            w_accept_cnt  = 0;
            b_comp_cnt    = 0;
            ar_accept_cnt = 0;
            r_comp_cnt    = 0;
        end else if (aresetn === 1'b1) begin
            // Rule 6: No unexpected X/Z on control signals
            if (^s_axi_awvalid === 1'bx) report_violation("s_axi_awvalid", "X/Z detected after reset");
            if (^s_axi_awready === 1'bx) report_violation("s_axi_awready", "X/Z detected after reset");
            if (^s_axi_wvalid  === 1'bx) report_violation("s_axi_wvalid",  "X/Z detected after reset");
            if (^s_axi_wready  === 1'bx) report_violation("s_axi_wready",  "X/Z detected after reset");
            if (^s_axi_bvalid  === 1'bx) report_violation("s_axi_bvalid",  "X/Z detected after reset");
            if (^s_axi_bready  === 1'bx) report_violation("s_axi_bready",  "X/Z detected after reset");
            if (^s_axi_arvalid === 1'bx) report_violation("s_axi_arvalid", "X/Z detected after reset");
            if (^s_axi_arready === 1'bx) report_violation("s_axi_arready", "X/Z detected after reset");
            if (^s_axi_rvalid  === 1'bx) report_violation("s_axi_rvalid",  "X/Z detected after reset");
            if (^s_axi_rready  === 1'bx) report_violation("s_axi_rready",  "X/Z detected after reset");

            // Rule 6: No X/Z on active payloads
            if (s_axi_awvalid === 1'b1) begin
                if (^s_axi_awaddr === 1'bx) report_violation("s_axi_awaddr", "X/Z when AWVALID=1");
                if (^s_axi_awprot === 1'bx) report_violation("s_axi_awprot", "X/Z when AWVALID=1");
            end
            if (s_axi_wvalid === 1'b1) begin
                if (^s_axi_wdata === 1'bx) report_violation("s_axi_wdata", "X/Z when WVALID=1");
                if (^s_axi_wstrb === 1'bx) report_violation("s_axi_wstrb", "X/Z when WVALID=1");
            end
            if (s_axi_bvalid === 1'b1) begin
                if (^s_axi_bresp === 1'bx) report_violation("s_axi_bresp", "X/Z when BVALID=1");
                if (s_axi_bresp === RESP_EXOKAY) report_violation("s_axi_bresp", "Illegal EXOKAY in AXI4-Lite");
            end
            if (s_axi_arvalid === 1'b1) begin
                if (^s_axi_araddr === 1'bx) report_violation("s_axi_araddr", "X/Z when ARVALID=1");
                if (^s_axi_arprot === 1'bx) report_violation("s_axi_arprot", "X/Z when ARVALID=1");
            end
            if (s_axi_rvalid === 1'b1) begin
                if (^s_axi_rdata === 1'bx) report_violation("s_axi_rdata", "X/Z when RVALID=1");
                if (^s_axi_rresp === 1'bx) report_violation("s_axi_rresp", "X/Z when RVALID=1");
                if (s_axi_rresp === RESP_EXOKAY) report_violation("s_axi_rresp", "Illegal EXOKAY in AXI4-Lite");
            end

            // Rules 1, 2, 3: VALID retention and payload stability while READY=0
            if (aresetn_d === 1'b1) begin
                if (awvalid_d && !awready_d) begin
                    if (s_axi_awvalid !== 1'b1) report_violation("s_axi_awvalid", "AWVALID deasserted before AWREADY");
                    if (s_axi_awaddr  !== awaddr_d) report_violation("s_axi_awaddr", "AWADDR changed while AWVALID=1 & AWREADY=0");
                    if (s_axi_awprot  !== awprot_d) report_violation("s_axi_awprot", "AWPROT changed while AWVALID=1 & AWREADY=0");
                end
                if (wvalid_d && !wready_d) begin
                    if (s_axi_wvalid !== 1'b1) report_violation("s_axi_wvalid", "WVALID deasserted before WREADY");
                    if (s_axi_wdata  !== wdata_d) report_violation("s_axi_wdata", "WDATA changed while WVALID=1 & WREADY=0");
                    if (s_axi_wstrb  !== wstrb_d) report_violation("s_axi_wstrb", "WSTRB changed while WVALID=1 & WREADY=0");
                end
                if (bvalid_d && !bready_d) begin
                    if (s_axi_bvalid !== 1'b1) report_violation("s_axi_bvalid", "BVALID dropped under BREADY=0 backpressure");
                    if (s_axi_bresp  !== bresp_d) report_violation("s_axi_bresp", "BRESP changed under BREADY=0 backpressure");
                end
                if (arvalid_d && !arready_d) begin
                    if (s_axi_arvalid !== 1'b1) report_violation("s_axi_arvalid", "ARVALID deasserted before ARREADY");
                    if (s_axi_araddr  !== araddr_d) report_violation("s_axi_araddr", "ARADDR changed while ARVALID=1 & ARREADY=0");
                    if (s_axi_arprot  !== arprot_d) report_violation("s_axi_arprot", "ARPROT changed while ARVALID=1 & ARREADY=0");
                end
                if (rvalid_d && !rready_d) begin
                    if (s_axi_rvalid !== 1'b1) report_violation("s_axi_rvalid", "RVALID dropped under RREADY=0 backpressure");
                    if (s_axi_rdata  !== rdata_d) report_violation("s_axi_rdata", "RDATA changed under RREADY=0 backpressure");
                    if (s_axi_rresp  !== rresp_d) report_violation("s_axi_rresp", "RRESP changed under RREADY=0 backpressure");
                end
            end

            // Rule 4: No duplicate acceptance or phantom/duplicate response
            if (aw_hs) begin
                if ((MAX_OUTSTANDING_WR > 0) &&
                    (((aw_accept_cnt - b_comp_cnt) - (b_hs ? 1 : 0)) >= MAX_OUTSTANDING_WR)) begin
                    report_violation("s_axi_awready", "Duplicate AW acceptance exceeding MAX_OUTSTANDING_WR");
                end
                aw_accept_cnt = aw_accept_cnt + 1;
            end
            if (w_hs) begin
                if ((MAX_OUTSTANDING_WR > 0) &&
                    (((w_accept_cnt - b_comp_cnt) - (b_hs ? 1 : 0)) >= MAX_OUTSTANDING_WR)) begin
                    report_violation("s_axi_wready", "Duplicate W acceptance exceeding MAX_OUTSTANDING_WR");
                end
                w_accept_cnt = w_accept_cnt + 1;
            end
            if (b_hs) begin
                if ((b_comp_cnt >= aw_accept_cnt) || (b_comp_cnt >= w_accept_cnt)) begin
                    report_violation("s_axi_bvalid", "Duplicate or unrequested B response completed");
                end
                b_comp_cnt = b_comp_cnt + 1;
            end

            if (ar_hs) begin
                if ((MAX_OUTSTANDING_RD > 0) &&
                    (((ar_accept_cnt - r_comp_cnt) - (r_hs ? 1 : 0)) >= MAX_OUTSTANDING_RD)) begin
                    report_violation("s_axi_arready", "Duplicate AR acceptance exceeding MAX_OUTSTANDING_RD");
                end
                ar_accept_cnt = ar_accept_cnt + 1;
            end
            if (r_hs) begin
                if (r_comp_cnt >= ar_accept_cnt) begin
                    report_violation("s_axi_rvalid", "Duplicate or unrequested R response completed");
                end
                r_comp_cnt = r_comp_cnt + 1;
            end
        end else begin
            report_violation("aresetn", "aresetn is X/Z");
        end

        // Update previous-cycle history
        aresetn_d <= aresetn;
        awvalid_d <= s_axi_awvalid; awready_d <= s_axi_awready;
        awaddr_d  <= s_axi_awaddr;  awprot_d  <= s_axi_awprot;
        wvalid_d  <= s_axi_wvalid;  wready_d  <= s_axi_wready;
        wdata_d   <= s_axi_wdata;   wstrb_d   <= s_axi_wstrb;
        bvalid_d  <= s_axi_bvalid;  bready_d  <= s_axi_bready;
        bresp_d   <= s_axi_bresp;
        arvalid_d <= s_axi_arvalid; arready_d <= s_axi_arready;
        araddr_d  <= s_axi_araddr;  arprot_d  <= s_axi_arprot;
        rvalid_d  <= s_axi_rvalid;  rready_d  <= s_axi_rready;
        rdata_d   <= s_axi_rdata;   rresp_d   <= s_axi_rresp;
    end

endmodule
