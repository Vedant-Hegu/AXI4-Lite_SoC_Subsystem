// ============================================================================
// Module      : resp_router
// Description : Combinational Write & Read Response Router.
//               Multiplexes per-slot peripheral ready, read data, and response
//               codes back onto the internal bus, and injects DECERR (2'b11)
//               plus deterministic fault read data on unmapped addresses.
//
// Key Design Properties:
//   - Independent write and read routing paths (simultaneous read & write).
//   - Preserves peripheral wait states (periph_wr_ready / periph_rd_ready = 0)
//     for the selected slot without cross-talk from unselected peripherals.
//   - Returns DECERR (2'b11) and FAULT_DATA (32'hDEAD_BEEF) with ready=1 when
//     addr_decoder asserts wr_decerr / rd_decerr.
//   - Pure combinational one-hot masked reduction (zero latches).
// ============================================================================

`timescale 1ns / 1ps

module resp_router #(
    parameter                  NUM_SLOTS  = 3,
    parameter                  DATA_WIDTH = 32,
    parameter [DATA_WIDTH-1:0] FAULT_DATA = 32'hDEAD_BEEF
) (
    // ------------------------------------------------------------------------
    // Write Path Routing
    // ------------------------------------------------------------------------
    input  wire [NUM_SLOTS-1:0]            wr_sel,
    input  wire                            wr_decerr,
    input  wire [NUM_SLOTS-1:0]            periph_wr_ready,
    input  wire [NUM_SLOTS*2-1:0]          periph_wr_resp,
    output wire                            reg_wr_ready,
    output wire [1:0]                      reg_wr_resp,

    // ------------------------------------------------------------------------
    // Read Path Routing
    // ------------------------------------------------------------------------
    input  wire [NUM_SLOTS-1:0]            rd_sel,
    input  wire                            rd_decerr,
    input  wire [NUM_SLOTS-1:0]            periph_rd_ready,
    input  wire [NUM_SLOTS*DATA_WIDTH-1:0] periph_rd_data,
    input  wire [NUM_SLOTS*2-1:0]          periph_rd_resp,
    output wire                            reg_rd_ready,
    output wire [DATA_WIDTH-1:0]           reg_rd_data,
    output wire [1:0]                      reg_rd_resp
);

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_DECERR = 2'b11;

    // One-hot masked OR reduction chains
    wire [NUM_SLOTS:0]            wr_ready_chain;
    wire [1:0]                    wr_resp_chain  [0:NUM_SLOTS];
    wire [NUM_SLOTS:0]            rd_ready_chain;
    wire [1:0]                    rd_resp_chain  [0:NUM_SLOTS];
    wire [DATA_WIDTH-1:0]         rd_data_chain  [0:NUM_SLOTS];

    assign wr_ready_chain[0] = 1'b0;
    assign wr_resp_chain[0]  = RESP_OKAY;
    assign rd_ready_chain[0] = 1'b0;
    assign rd_resp_chain[0]  = RESP_OKAY;
    assign rd_data_chain[0]  = {DATA_WIDTH{1'b0}};

    genvar k;
    generate
        for (k = 0; k < NUM_SLOTS; k = k + 1) begin : gen_slot_mux
            assign wr_ready_chain[k+1] = wr_ready_chain[k] |
                                         (wr_sel[k] ? periph_wr_ready[k] : 1'b0);
            assign wr_resp_chain[k+1]  = wr_resp_chain[k] |
                                         (wr_sel[k] ? periph_wr_resp[k*2 +: 2] : 2'b00);

            assign rd_ready_chain[k+1] = rd_ready_chain[k] |
                                         (rd_sel[k] ? periph_rd_ready[k] : 1'b0);
            assign rd_resp_chain[k+1]  = rd_resp_chain[k] |
                                         (rd_sel[k] ? periph_rd_resp[k*2 +: 2] : 2'b00);
            assign rd_data_chain[k+1]  = rd_data_chain[k] |
                                         (rd_sel[k] ? periph_rd_data[k*DATA_WIDTH +: DATA_WIDTH]
                                                    : {DATA_WIDTH{1'b0}});
        end
    endgenerate

    assign reg_wr_ready = wr_decerr ? 1'b1        : wr_ready_chain[NUM_SLOTS];
    assign reg_wr_resp  = wr_decerr ? RESP_DECERR : wr_resp_chain[NUM_SLOTS];

    assign reg_rd_ready = rd_decerr ? 1'b1        : rd_ready_chain[NUM_SLOTS];
    assign reg_rd_resp  = rd_decerr ? RESP_DECERR : rd_resp_chain[NUM_SLOTS];
    assign reg_rd_data  = rd_decerr ? FAULT_DATA  : rd_data_chain[NUM_SLOTS];

endmodule
