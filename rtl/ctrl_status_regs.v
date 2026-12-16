// ============================================================================
// Module      : ctrl_status_regs
// Description : Control and Status Register (CSR) Peripheral with Hardware
//               Counter and Interrupt Generation.
//               Intended for SoC Slot 1 (local byte offsets 0x00 .. 0xFF).
//
// Register Map (32-bit word-aligned offsets):
//   0x00 CTRL      (RW)      : [0] ENABLE, [1] AUTO_RELOAD, [2] IRQ_EN,
//                              [3] SOFT_RST (self-clearing, reads 0),
//                              [31:4] reserved (reads 0)
//   0x04 STATUS    (RO/W1C)  : [0] RUNNING (RO), [1] OVF_STICKY (W1C),
//                              [2] IRQ_PENDING (RO), [15:8] MATCH_COUNT (RO,
//                              saturating), others reserved (read 0)
//   0x08 THRESHOLD (RW)      : 32-bit match threshold (reset 32'h0000_000F)
//   0x0C COUNT     (RO)      : Live 32-bit hardware up-counter (write->SLVERR)
//   0x10 PERIPH_ID (RO)      : Constant ID 32'hA410_0100 (write->SLVERR)
//
// Key Design Properties:
//   - Byte-granular WSTRB support on RW and W1C registers.
//   - Asynchronous active-low reset (aresetn) for all stateful registers.
//   - Hardware-set takes priority over same-cycle W1C clear on OVF_STICKY.
//   - Returns SLVERR (2'b10) on unaligned addresses, unimplemented offsets,
//     and writes to read-only registers (COUNT, PERIPH_ID).
// ============================================================================

`timescale 1ns / 1ps

module ctrl_status_regs #(
    parameter                  ADDR_WIDTH    = 8,
    parameter                  DATA_WIDTH    = 32,
    parameter                  STRB_WIDTH    = (DATA_WIDTH / 8),
    parameter [DATA_WIDTH-1:0] THRESHOLD_RST = 32'h0000_000F,
    parameter [DATA_WIDTH-1:0] PERIPH_ID_VAL = 32'hA410_0100
) (
    input  wire                    aclk,
    input  wire                    aresetn,

    // ------------------------------------------------------------------------
    // Internal Register Write Bus
    // ------------------------------------------------------------------------
    input  wire                    wr_en,
    output wire                    wr_ready,
    input  wire [ADDR_WIDTH-1:0]   wr_addr,
    input  wire [DATA_WIDTH-1:0]   wr_data,
    input  wire [STRB_WIDTH-1:0]   wr_strb,
    output reg  [1:0]              wr_resp,

    // ------------------------------------------------------------------------
    // Internal Register Read Bus
    // ------------------------------------------------------------------------
    input  wire                    rd_en,
    output wire                    rd_ready,
    input  wire [ADDR_WIDTH-1:0]   rd_addr,
    output reg  [DATA_WIDTH-1:0]   rd_data,
    output reg  [1:0]              rd_resp,

    // ------------------------------------------------------------------------
    // Peripheral Interrupt Output
    // ------------------------------------------------------------------------
    output wire                    irq_out
);

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;

    localparam [ADDR_WIDTH-1:0] ADDR_CTRL      = 8'h00;
    localparam [ADDR_WIDTH-1:0] ADDR_STATUS    = 8'h04;
    localparam [ADDR_WIDTH-1:0] ADDR_THRESHOLD = 8'h08;
    localparam [ADDR_WIDTH-1:0] ADDR_COUNT     = 8'h0C;
    localparam [ADDR_WIDTH-1:0] ADDR_PERIPH_ID = 8'h10;

    // Stateful registers
    reg                  ctrl_enable_q;
    reg                  ctrl_auto_reload_q;
    reg                  ctrl_irq_en_q;
    reg                  ovf_sticky_q;
    reg                  one_shot_done_q;
    reg [7:0]            match_count_q;
    reg [DATA_WIDTH-1:0] threshold_q;
    reg [DATA_WIDTH-1:0] count_q;

    // Derived status & interrupt signals
    wire counter_active = ctrl_enable_q && !one_shot_done_q;
    wire irq_pending    = ovf_sticky_q && ctrl_irq_en_q;
    assign irq_out      = irq_pending;

    // Zero-wait-state peripheral
    assign wr_ready = 1'b1;
    assign rd_ready = 1'b1;

    // Write address decode & access checking
    wire wr_aligned = (wr_addr[1:0] == 2'b00);
    wire wr_fire    = wr_en && wr_ready;

    wire wr_sel_ctrl      = wr_aligned && (wr_addr == ADDR_CTRL);
    wire wr_sel_status    = wr_aligned && (wr_addr == ADDR_STATUS);
    wire wr_sel_threshold = wr_aligned && (wr_addr == ADDR_THRESHOLD);

    always @(*) begin
        if (wr_sel_ctrl || wr_sel_status || wr_sel_threshold) begin
            wr_resp = RESP_OKAY;
        end else begin
            wr_resp = RESP_SLVERR;
        end
    end

    // Action pulses
    wire soft_rst_pulse = wr_fire && wr_sel_ctrl   && wr_strb[0] && wr_data[3];
    wire w1c_ovf_clear  = wr_fire && wr_sel_status && wr_strb[0] && wr_data[1];
    wire match_event    = counter_active && !soft_rst_pulse && (count_q >= threshold_q);

    // ------------------------------------------------------------------------
    // Sequential Control, Status, Counter, and Threshold Logic
    // ------------------------------------------------------------------------
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            ctrl_enable_q      <= 1'b0;
            ctrl_auto_reload_q <= 1'b0;
            ctrl_irq_en_q      <= 1'b0;
            ovf_sticky_q       <= 1'b0;
            one_shot_done_q    <= 1'b0;
            match_count_q      <= 8'h00;
            threshold_q        <= THRESHOLD_RST;
            count_q            <= {DATA_WIDTH{1'b0}};
        end else begin
            // 1. CTRL register (RW, byte 0 only)
            if (wr_fire && wr_sel_ctrl && wr_strb[0]) begin
                ctrl_enable_q      <= wr_data[0];
                ctrl_auto_reload_q <= wr_data[1];
                ctrl_irq_en_q      <= wr_data[2];
            end

            // 2. THRESHOLD register (RW, full WSTRB byte-lane support)
            if (wr_fire && wr_sel_threshold) begin
                if (wr_strb[0]) threshold_q[ 7: 0] <= wr_data[ 7: 0];
                if (wr_strb[1]) threshold_q[15: 8] <= wr_data[15: 8];
                if (wr_strb[2]) threshold_q[23:16] <= wr_data[23:16];
                if (wr_strb[3]) threshold_q[31:24] <= wr_data[31:24];
            end

            // 3. OVF_STICKY (hardware match_event takes priority over W1C clear)
            if (match_event) begin
                ovf_sticky_q <= 1'b1;
            end else if (w1c_ovf_clear) begin
                ovf_sticky_q <= 1'b0;
            end

            // 4. MATCH_COUNT (saturating 8-bit event counter)
            if (match_event && (match_count_q != 8'hFF)) begin
                match_count_q <= match_count_q + 8'h01;
            end

            // 5. One-shot completion latch
            if (soft_rst_pulse || !ctrl_enable_q ||
                (wr_fire && wr_sel_ctrl && wr_strb[0] && (!wr_data[0] || wr_data[1]))) begin
                one_shot_done_q <= 1'b0;
            end else if (match_event && !ctrl_auto_reload_q) begin
                one_shot_done_q <= 1'b1;
            end

            // 6. Hardware up-counter
            if (soft_rst_pulse) begin
                count_q <= {DATA_WIDTH{1'b0}};
            end else if (counter_active) begin
                if (match_event) begin
                    count_q <= {DATA_WIDTH{1'b0}};
                end else begin
                    count_q <= count_q + {{(DATA_WIDTH-1){1'b0}}, 1'b1};
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // Combinational Read Multiplexer
    // ------------------------------------------------------------------------
    wire [DATA_WIDTH-1:0] ctrl_rd_val = {
        28'd0,
        1'b0,               // [3] SOFT_RST always reads as 0
        ctrl_irq_en_q,      // [2]
        ctrl_auto_reload_q, // [1]
        ctrl_enable_q       // [0]
    };

    wire [DATA_WIDTH-1:0] status_rd_val = {
        16'd0,
        match_count_q,      // [15:8]
        5'd0,               // [7:3]
        irq_pending,        // [2]
        ovf_sticky_q,       // [1]
        counter_active      // [0] RUNNING
    };

    always @(*) begin
        rd_data = {DATA_WIDTH{1'b0}};
        rd_resp = RESP_SLVERR;

        if (rd_addr[1:0] == 2'b00) begin
            case (rd_addr)
                ADDR_CTRL: begin
                    rd_resp = RESP_OKAY;
                    if (rd_en) rd_data = ctrl_rd_val;
                end
                ADDR_STATUS: begin
                    rd_resp = RESP_OKAY;
                    if (rd_en) rd_data = status_rd_val;
                end
                ADDR_THRESHOLD: begin
                    rd_resp = RESP_OKAY;
                    if (rd_en) rd_data = threshold_q;
                end
                ADDR_COUNT: begin
                    rd_resp = RESP_OKAY;
                    if (rd_en) rd_data = count_q;
                end
                ADDR_PERIPH_ID: begin
                    rd_resp = RESP_OKAY;
                    if (rd_en) rd_data = PERIPH_ID_VAL;
                end
                default: begin
                    rd_resp = RESP_SLVERR;
                    rd_data = {DATA_WIDTH{1'b0}};
                end
            endcase
        end
    end

endmodule
