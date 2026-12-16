// ============================================================================
// Module      : axi4_lite_slave_if
// Description : Synthesizable AXI4-Lite Slave Protocol Interface.
//               Bridges the 5-channel AXI4-Lite slave bus (AW, W, B, AR, R)
//               to an internal decoupled write/read register bus.
//
// Key Design Properties:
//   - Independent AW and W channel capture (supports AW-first, W-first, and
//     simultaneous AW+W arrivals without combinational VALID->READY loops).
//   - Independent Write and Read state machines (simultaneous read & write).
//   - Internal request signals (reg_wr_en, reg_rd_en) are held HIGH until
//     accepted by reg_wr_ready / reg_rd_ready; internal address, data, strobe,
//     and protection signals remain stable throughout downstream wait states.
//   - Strictly registered AXI outputs; BRESP, RDATA, and RRESP remain stable
//     while BVALID / RVALID are stalled by BREADY=0 / RREADY=0.
//   - Sanitizes illegal AXI4-Lite EXOKAY (2'b01) responses to SLVERR (2'b10).
// ============================================================================

`timescale 1ns / 1ps

module axi4_lite_slave_if #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32,
    parameter STRB_WIDTH = (DATA_WIDTH / 8)
) (
    input  wire                    aclk,
    input  wire                    aresetn,

    // ------------------------------------------------------------------------
    // AXI4-Lite Write Address Channel (AW)
    // ------------------------------------------------------------------------
    input  wire [ADDR_WIDTH-1:0]   s_axi_awaddr,
    input  wire [2:0]              s_axi_awprot,
    input  wire                    s_axi_awvalid,
    output reg                     s_axi_awready,

    // ------------------------------------------------------------------------
    // AXI4-Lite Write Data Channel (W)
    // ------------------------------------------------------------------------
    input  wire [DATA_WIDTH-1:0]   s_axi_wdata,
    input  wire [STRB_WIDTH-1:0]   s_axi_wstrb,
    input  wire                    s_axi_wvalid,
    output reg                     s_axi_wready,

    // ------------------------------------------------------------------------
    // AXI4-Lite Write Response Channel (B)
    // ------------------------------------------------------------------------
    output reg  [1:0]              s_axi_bresp,
    output reg                     s_axi_bvalid,
    input  wire                    s_axi_bready,

    // ------------------------------------------------------------------------
    // AXI4-Lite Read Address Channel (AR)
    // ------------------------------------------------------------------------
    input  wire [ADDR_WIDTH-1:0]   s_axi_araddr,
    input  wire [2:0]              s_axi_arprot,
    input  wire                    s_axi_arvalid,
    output reg                     s_axi_arready,

    // ------------------------------------------------------------------------
    // AXI4-Lite Read Data Channel (R)
    // ------------------------------------------------------------------------
    output reg  [DATA_WIDTH-1:0]   s_axi_rdata,
    output reg  [1:0]              s_axi_rresp,
    output reg                     s_axi_rvalid,
    input  wire                    s_axi_rready,

    // ------------------------------------------------------------------------
    // Internal Register Write Bus
    //   reg_wr_en is a request signal held HIGH until reg_wr_ready is asserted.
    //   reg_wr_addr/data/strb/prot remain stable throughout downstream wait states.
    // ------------------------------------------------------------------------
    output reg                     reg_wr_en,
    input  wire                    reg_wr_ready,
    output reg  [ADDR_WIDTH-1:0]   reg_wr_addr,
    output reg  [DATA_WIDTH-1:0]   reg_wr_data,
    output reg  [STRB_WIDTH-1:0]   reg_wr_strb,
    output reg  [2:0]              reg_wr_prot,
    input  wire [1:0]              reg_wr_resp,

    // ------------------------------------------------------------------------
    // Internal Register Read Bus
    //   reg_rd_en is a request signal held HIGH until reg_rd_ready is asserted.
    //   reg_rd_addr/prot remain stable throughout downstream wait states.
    // ------------------------------------------------------------------------
    output reg                     reg_rd_en,
    input  wire                    reg_rd_ready,
    output reg  [ADDR_WIDTH-1:0]   reg_rd_addr,
    output reg  [2:0]              reg_rd_prot,
    input  wire [DATA_WIDTH-1:0]   reg_rd_data,
    input  wire [1:0]              reg_rd_resp
);

    // AXI4-Lite response encodings
    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_EXOKAY = 2'b01;
    localparam [1:0] RESP_SLVERR = 2'b10;

    // Independent AW and W capture flags
    reg aw_captured;
    reg w_captured;

    // Handshake qualifiers
    wire aw_hs = s_axi_awvalid && s_axi_awready;
    wire w_hs  = s_axi_wvalid  && s_axi_wready;
    wire b_hs  = s_axi_bvalid  && s_axi_bready;
    wire ar_hs = s_axi_arvalid && s_axi_arready;
    wire r_hs  = s_axi_rvalid  && s_axi_rready;

    // Combined write readiness for current cycle
    wire aw_have = aw_captured || aw_hs;
    wire w_have  = w_captured  || w_hs;

    // ------------------------------------------------------------------------
    // Write Path: AW + W Independent Capture -> Internal Write -> B Response
    // ------------------------------------------------------------------------
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;
            s_axi_bvalid  <= 1'b0;
            s_axi_bresp   <= RESP_OKAY;
            aw_captured   <= 1'b0;
            w_captured    <= 1'b0;
            reg_wr_en     <= 1'b0;
            reg_wr_addr   <= {ADDR_WIDTH{1'b0}};
            reg_wr_data   <= {DATA_WIDTH{1'b0}};
            reg_wr_strb   <= {STRB_WIDTH{1'b0}};
            reg_wr_prot   <= 3'b000;
        end else begin
            if (reg_wr_en) begin
                // Hold address/data/strobe steady until peripheral accepts write
                s_axi_awready <= 1'b0;
                s_axi_wready  <= 1'b0;
                if (reg_wr_ready) begin
                    reg_wr_en    <= 1'b0;
                    s_axi_bvalid <= 1'b1;
                    s_axi_bresp  <= (reg_wr_resp == RESP_EXOKAY) ? RESP_SLVERR : reg_wr_resp;
                end
            end else if (s_axi_bvalid) begin
                // Hold BVALID and BRESP stable until master asserts BREADY
                if (b_hs) begin
                    s_axi_bvalid  <= 1'b0;
                    s_axi_awready <= 1'b1;
                    s_axi_wready  <= 1'b1;
                end else begin
                    s_axi_awready <= 1'b0;
                    s_axi_wready  <= 1'b0;
                end
            end else begin
                // Capture AW and W independently
                if (aw_hs) begin
                    reg_wr_addr <= s_axi_awaddr;
                    reg_wr_prot <= s_axi_awprot;
                end
                if (w_hs) begin
                    reg_wr_data <= s_axi_wdata;
                    reg_wr_strb <= s_axi_wstrb;
                end

                if (aw_have && w_have) begin
                    // Both AW and W have arrived: launch internal write
                    reg_wr_en     <= 1'b1;
                    aw_captured   <= 1'b0;
                    w_captured    <= 1'b0;
                    s_axi_awready <= 1'b0;
                    s_axi_wready  <= 1'b0;
                end else begin
                    // Keep waiting for whichever channel hasn't arrived yet
                    aw_captured   <= aw_have;
                    w_captured    <= w_have;
                    s_axi_awready <= !aw_have;
                    s_axi_wready  <= !w_have;
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // Read Path: AR Capture -> Internal Read -> R Response
    // ------------------------------------------------------------------------
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rdata   <= {DATA_WIDTH{1'b0}};
            s_axi_rresp   <= RESP_OKAY;
            reg_rd_en     <= 1'b0;
            reg_rd_addr   <= {ADDR_WIDTH{1'b0}};
            reg_rd_prot   <= 3'b000;
        end else begin
            if (reg_rd_en) begin
                // Hold read address steady until peripheral returns data/response
                s_axi_arready <= 1'b0;
                if (reg_rd_ready) begin
                    reg_rd_en    <= 1'b0;
                    s_axi_rvalid <= 1'b1;
                    s_axi_rdata  <= reg_rd_data;
                    s_axi_rresp  <= (reg_rd_resp == RESP_EXOKAY) ? RESP_SLVERR : reg_rd_resp;
                end
            end else if (s_axi_rvalid) begin
                // Hold RVALID, RDATA, and RRESP stable until master asserts RREADY
                if (r_hs) begin
                    s_axi_rvalid  <= 1'b0;
                    s_axi_arready <= 1'b1;
                end else begin
                    s_axi_arready <= 1'b0;
                end
            end else begin
                if (ar_hs) begin
                    reg_rd_addr   <= s_axi_araddr;
                    reg_rd_prot   <= s_axi_arprot;
                    reg_rd_en     <= 1'b1;
                    s_axi_arready <= 1'b0;
                end else begin
                    s_axi_arready <= 1'b1;
                end
            end
        end
    end

endmodule
