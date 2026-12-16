// ============================================================================
// Module      : gpio_periph
// Description : Memory-Mapped 32-bit GPIO & Scratchpad Peripheral.
//               Intended for SoC Slot 2 (local byte offsets 0x00 .. 0xFF).
//
// Register Map (32-bit word-aligned offsets):
//   0x00 GPIO_OUT (RW) : Output data register driving gpio_out[31:0].
//   0x04 GPIO_OE  (RW) : Direction / output-enable register driving gpio_oe[31:0]
//                        (1 = output enabled, 0 = input / high-Z externally).
//   0x08 GPIO_IN  (RO) : Synchronized input sample register. External gpio_in[31:0]
//                        passes through a two-stage flip-flop synchronizer
//                        (gpio_in_meta -> gpio_in_sync) clocked by aclk before
//                        being read (writes return SLVERR).
//   0x0C SCRATCH  (RW) : General-purpose 32-bit scratchpad register.
//
// Key Design Properties:
//   - Byte-granular WSTRB support on all RW registers (GPIO_OUT, GPIO_OE, SCRATCH).
//   - Asynchronous active-low reset (aresetn) clears all registers to 0
//     (GPIO pins default safely to input mode: gpio_oe = 0).
//   - Zero-wait-state internal bus interface (wr_ready=1, rd_ready=1).
//   - Returns SLVERR (2'b10) on writes to RO register GPIO_IN, unaligned
//     addresses, and unimplemented offsets (0x10 .. 0xFF).
// ============================================================================

`timescale 1ns / 1ps

module gpio_periph #(
    parameter ADDR_WIDTH = 8,
    parameter DATA_WIDTH = 32,
    parameter STRB_WIDTH = (DATA_WIDTH / 8)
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
    // External GPIO Pins
    // ------------------------------------------------------------------------
    input  wire [DATA_WIDTH-1:0]   gpio_in,
    output wire [DATA_WIDTH-1:0]   gpio_out,
    output wire [DATA_WIDTH-1:0]   gpio_oe
);

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;

    localparam [ADDR_WIDTH-1:0] ADDR_GPIO_OUT = 8'h00;
    localparam [ADDR_WIDTH-1:0] ADDR_GPIO_OE  = 8'h04;
    localparam [ADDR_WIDTH-1:0] ADDR_GPIO_IN  = 8'h08;
    localparam [ADDR_WIDTH-1:0] ADDR_SCRATCH  = 8'h0C;

    reg [DATA_WIDTH-1:0] gpio_out_q;
    reg [DATA_WIDTH-1:0] gpio_oe_q;
    (* ASYNC_REG = "TRUE" *) reg [DATA_WIDTH-1:0] gpio_in_meta;
    (* ASYNC_REG = "TRUE" *) reg [DATA_WIDTH-1:0] gpio_in_sync;
    reg [DATA_WIDTH-1:0] scratch_q;

    assign gpio_out = gpio_out_q;
    assign gpio_oe  = gpio_oe_q;

    // Zero-wait-state peripheral
    assign wr_ready = 1'b1;
    assign rd_ready = 1'b1;

    wire wr_aligned = (wr_addr[1:0] == 2'b00);
    wire wr_fire    = wr_en && wr_ready;

    wire wr_sel_out     = wr_aligned && (wr_addr == ADDR_GPIO_OUT);
    wire wr_sel_oe      = wr_aligned && (wr_addr == ADDR_GPIO_OE);
    wire wr_sel_scratch = wr_aligned && (wr_addr == ADDR_SCRATCH);

    always @(*) begin
        if (wr_sel_out || wr_sel_oe || wr_sel_scratch) begin
            wr_resp = RESP_OKAY;
        end else begin
            wr_resp = RESP_SLVERR;
        end
    end

    // ------------------------------------------------------------------------
    // Sequential Registers & Input Pin Capture (Async Active-Low Reset)
    // ------------------------------------------------------------------------
    genvar b;
    generate
        for (b = 0; b < STRB_WIDTH; b = b + 1) begin : gen_gpio_lanes
            always @(posedge aclk or negedge aresetn) begin
                if (!aresetn) begin
                    gpio_out_q[b*8 +: 8] <= 8'h00;
                    gpio_oe_q [b*8 +: 8] <= 8'h00;
                    scratch_q [b*8 +: 8] <= 8'h00;
                end else if (wr_fire && wr_strb[b]) begin
                    if (wr_sel_out)     gpio_out_q[b*8 +: 8] <= wr_data[b*8 +: 8];
                    if (wr_sel_oe)      gpio_oe_q [b*8 +: 8] <= wr_data[b*8 +: 8];
                    if (wr_sel_scratch) scratch_q [b*8 +: 8] <= wr_data[b*8 +: 8];
                end
            end
        end
    endgenerate

    // Two-stage CDC synchronizer for asynchronous gpio_in inputs
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            gpio_in_meta <= {DATA_WIDTH{1'b0}};
            gpio_in_sync <= {DATA_WIDTH{1'b0}};
        end else begin
            gpio_in_meta <= gpio_in;
            gpio_in_sync <= gpio_in_meta;
        end
    end

    // ------------------------------------------------------------------------
    // Combinational Read Multiplexer
    // ------------------------------------------------------------------------
    always @(*) begin
        rd_data = {DATA_WIDTH{1'b0}};
        rd_resp = RESP_SLVERR;

        if (rd_addr[1:0] == 2'b00) begin
            case (rd_addr)
                ADDR_GPIO_OUT: begin
                    rd_resp = RESP_OKAY;
                    if (rd_en) rd_data = gpio_out_q;
                end
                ADDR_GPIO_OE: begin
                    rd_resp = RESP_OKAY;
                    if (rd_en) rd_data = gpio_oe_q;
                end
                ADDR_GPIO_IN: begin
                    rd_resp = RESP_OKAY;
                    if (rd_en) rd_data = gpio_in_sync;
                end
                ADDR_SCRATCH: begin
                    rd_resp = RESP_OKAY;
                    if (rd_en) rd_data = scratch_q;
                end
                default: begin
                    rd_resp = RESP_SLVERR;
                    rd_data = {DATA_WIDTH{1'b0}};
                end
            endcase
        end
    end

endmodule
