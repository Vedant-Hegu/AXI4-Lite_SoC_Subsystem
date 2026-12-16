// ============================================================================
// Module      : reg_bank
// Description : Memory-Mapped 32-bit Register Bank Peripheral with WSTRB.
//               Implements NUM_REGS (default 8) 32-bit read/write registers at
//               word-aligned local byte offsets 0x00 .. (NUM_REGS*4 - 4).
//
// Key Design Properties:
//   - Byte-granular write support via wr_strb[3:0] (including 4'b0000 no-op).
//   - Asynchronous active-low reset (aresetn) clears all registers to RESET_VAL.
//   - Zero-wait-state internal bus interface (wr_ready=1, rd_ready=1).
//   - Word-alignment (addr[1:0] == 2'b00) and range (< NUM_REGS) checking.
//   - Returns OKAY (2'b00) on valid accesses and SLVERR (2'b10) on unaligned
//     or out-of-range offsets within the peripheral's address window.
//   - Simultaneous read and write to the same register returns the pre-write
//     value on that clock edge while committing the write for future reads.
// ============================================================================

`timescale 1ns / 1ps

module reg_bank #(
    parameter                  ADDR_WIDTH = 8,
    parameter                  DATA_WIDTH = 32,
    parameter                  STRB_WIDTH = (DATA_WIDTH / 8),
    parameter                  NUM_REGS   = 8,
    parameter [DATA_WIDTH-1:0] RESET_VAL  = {DATA_WIDTH{1'b0}}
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
    output wire [1:0]              wr_resp,

    // ------------------------------------------------------------------------
    // Internal Register Read Bus
    // ------------------------------------------------------------------------
    input  wire                    rd_en,
    output wire                    rd_ready,
    input  wire [ADDR_WIDTH-1:0]   rd_addr,
    output reg  [DATA_WIDTH-1:0]   rd_data,
    output wire [1:0]              rd_resp
);

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;

    // Word index extraction and address validation
    wire [ADDR_WIDTH-3:0] wr_word_idx = wr_addr[ADDR_WIDTH-1:2];
    wire [ADDR_WIDTH-3:0] rd_word_idx = rd_addr[ADDR_WIDTH-1:2];

    wire wr_aligned   = (wr_addr[1:0] == 2'b00);
    wire rd_aligned   = (rd_addr[1:0] == 2'b00);
    wire wr_in_range  = ({{(32-(ADDR_WIDTH-2)){1'b0}}, wr_word_idx} < NUM_REGS);
    wire rd_in_range  = ({{(32-(ADDR_WIDTH-2)){1'b0}}, rd_word_idx} < NUM_REGS);

    wire wr_addr_ok   = wr_aligned && wr_in_range;
    wire rd_addr_ok   = rd_aligned && rd_in_range;

    // Flattened register bus for clean Verilog-2001 combinational read mux
    wire [NUM_REGS*DATA_WIDTH-1:0] regs_flat;

    // Zero-wait-state peripheral: always ready when selected
    assign wr_ready = 1'b1;
    assign rd_ready = 1'b1;

    assign wr_resp  = wr_addr_ok ? RESP_OKAY : RESP_SLVERR;
    assign rd_resp  = rd_addr_ok ? RESP_OKAY : RESP_SLVERR;

    // ------------------------------------------------------------------------
    // Byte-Enable Registers: Synchronous Write, Asynchronous Active-Low Reset
    // ------------------------------------------------------------------------
    genvar g;
    genvar b;

    generate
        for (g = 0; g < NUM_REGS; g = g + 1) begin : gen_reg
            reg [DATA_WIDTH-1:0] reg_q;
            wire reg_wr_sel = wr_en && wr_ready && wr_addr_ok &&
                              ({{(32-(ADDR_WIDTH-2)){1'b0}}, wr_word_idx} == g);

            for (b = 0; b < STRB_WIDTH; b = b + 1) begin : gen_byte
                always @(posedge aclk or negedge aresetn) begin
                    if (!aresetn) begin
                        reg_q[b*8 +: 8] <= RESET_VAL[b*8 +: 8];
                    end else if (reg_wr_sel && wr_strb[b]) begin
                        reg_q[b*8 +: 8] <= wr_data[b*8 +: 8];
                    end
                end
            end

            assign regs_flat[g*DATA_WIDTH +: DATA_WIDTH] = reg_q;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Combinational Read Multiplexer (Zero-Wait-State)
    // ------------------------------------------------------------------------
    always @(*) begin
        if (rd_en && rd_addr_ok) begin
            rd_data = regs_flat[rd_word_idx*DATA_WIDTH +: DATA_WIDTH];
        end else begin
            rd_data = {DATA_WIDTH{1'b0}};
        end
    end

endmodule
