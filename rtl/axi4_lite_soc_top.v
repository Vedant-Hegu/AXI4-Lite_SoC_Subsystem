// ============================================================================
// Module      : axi4_lite_soc_top
// Description : Top-Level AXI4-Lite SoC Subsystem.
//               Integrates the AXI4-Lite slave protocol interface, independent
//               read/write address decoder, response router, and three
//               memory-mapped peripherals:
//                 - Slot 0 (0x0000_0000 .. 0x0000_00FF): reg_bank
//                 - Slot 1 (0x0000_0100 .. 0x0000_01FF): ctrl_status_regs
//                 - Slot 2 (0x0000_0200 .. 0x0000_02FF): gpio_periph
//                 - Unmapped (0x0000_0300 .. 0xFFFF_FFFF): DECERR (2'b11)
//
// Key Design Properties:
//   - Single AXI4-Lite slave interface with independent read and write paths.
//   - Byte-granular WSTRB support across writable peripheral registers.
//   - Distinguishes unmapped decode errors (DECERR) from peripheral-level
//     alignment/bounds/RO errors (SLVERR).
//   - Asynchronous active-low reset across the entire subsystem.
// ============================================================================

`timescale 1ns / 1ps

module axi4_lite_soc_top #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32,
    parameter STRB_WIDTH = (DATA_WIDTH / 8)
) (
    input  wire                    aclk,
    input  wire                    aresetn,

    // ------------------------------------------------------------------------
    // AXI4-Lite Slave Interface
    // ------------------------------------------------------------------------
    input  wire [ADDR_WIDTH-1:0]   s_axi_awaddr,
    input  wire [2:0]              s_axi_awprot,
    input  wire                    s_axi_awvalid,
    output wire                    s_axi_awready,

    input  wire [DATA_WIDTH-1:0]   s_axi_wdata,
    input  wire [STRB_WIDTH-1:0]   s_axi_wstrb,
    input  wire                    s_axi_wvalid,
    output wire                    s_axi_wready,

    output wire [1:0]              s_axi_bresp,
    output wire                    s_axi_bvalid,
    input  wire                    s_axi_bready,

    input  wire [ADDR_WIDTH-1:0]   s_axi_araddr,
    input  wire [2:0]              s_axi_arprot,
    input  wire                    s_axi_arvalid,
    output wire                    s_axi_arready,

    output wire [DATA_WIDTH-1:0]   s_axi_rdata,
    output wire [1:0]              s_axi_rresp,
    output wire                    s_axi_rvalid,
    input  wire                    s_axi_rready,

    // ------------------------------------------------------------------------
    // External Subsystem I/O
    // ------------------------------------------------------------------------
    input  wire [DATA_WIDTH-1:0]   gpio_in,
    output wire [DATA_WIDTH-1:0]   gpio_out,
    output wire [DATA_WIDTH-1:0]   gpio_oe,
    output wire                    irq_out
);

    localparam NUM_SLOTS    = 3;
    localparam OFFSET_WIDTH = 8;

    // Internal register bus wires between axi4_lite_slave_if and fabric
    wire                  reg_wr_en;
    wire                  reg_wr_ready;
    wire [ADDR_WIDTH-1:0] reg_wr_addr;
    wire [DATA_WIDTH-1:0] reg_wr_data;
    wire [STRB_WIDTH-1:0] reg_wr_strb;
    wire [2:0]            reg_wr_prot;
    wire [1:0]            reg_wr_resp;

    wire                  reg_rd_en;
    wire                  reg_rd_ready;
    wire [ADDR_WIDTH-1:0] reg_rd_addr;
    wire [2:0]            reg_rd_prot;
    wire [DATA_WIDTH-1:0] reg_rd_data;
    wire [1:0]            reg_rd_resp;

    // Address decoder <-> peripherals / response router
    wire [NUM_SLOTS-1:0]            periph_wr_en;
    wire [OFFSET_WIDTH-1:0]         periph_wr_addr;
    wire                            wr_decerr;

    wire [NUM_SLOTS-1:0]            periph_rd_en;
    wire [OFFSET_WIDTH-1:0]         periph_rd_addr;
    wire                            rd_decerr;

    // Peripheral response buses
    wire [NUM_SLOTS-1:0]            periph_wr_ready;
    wire [NUM_SLOTS*2-1:0]          periph_wr_resp;

    wire [NUM_SLOTS-1:0]            periph_rd_ready;
    wire [NUM_SLOTS*DATA_WIDTH-1:0] periph_rd_data;
    wire [NUM_SLOTS*2-1:0]          periph_rd_resp;

    // ------------------------------------------------------------------------
    // Module 1: AXI4-Lite Slave Protocol Interface
    // ------------------------------------------------------------------------
    axi4_lite_slave_if #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) u_axi_slave_if (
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

    // ------------------------------------------------------------------------
    // Module 4: Dual-Channel Address Decoder
    // ------------------------------------------------------------------------
    addr_decoder #(
        .ADDR_WIDTH  (ADDR_WIDTH),
        .OFFSET_WIDTH(OFFSET_WIDTH),
        .NUM_SLOTS   (NUM_SLOTS)
    ) u_addr_decoder (
        .wr_en         (reg_wr_en),
        .wr_addr       (reg_wr_addr),
        .periph_wr_en  (periph_wr_en),
        .periph_wr_addr(periph_wr_addr),
        .wr_decerr     (wr_decerr),
        .rd_en         (reg_rd_en),
        .rd_addr       (reg_rd_addr),
        .periph_rd_en  (periph_rd_en),
        .periph_rd_addr(periph_rd_addr),
        .rd_decerr     (rd_decerr)
    );

    // ------------------------------------------------------------------------
    // Module 2 (Slot 0): General-Purpose Register Bank (0x0000_0000 .. 0x00FF)
    // ------------------------------------------------------------------------
    reg_bank #(
        .ADDR_WIDTH(OFFSET_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .NUM_REGS  (8),
        .RESET_VAL (32'h0000_0000)
    ) u_reg_bank (
        .aclk    (aclk),
        .aresetn (aresetn),
        .wr_en   (periph_wr_en[0]),
        .wr_ready(periph_wr_ready[0]),
        .wr_addr (periph_wr_addr),
        .wr_data (reg_wr_data),
        .wr_strb (reg_wr_strb),
        .wr_resp (periph_wr_resp[1:0]),
        .rd_en   (periph_rd_en[0]),
        .rd_ready(periph_rd_ready[0]),
        .rd_addr (periph_rd_addr),
        .rd_data (periph_rd_data[31:0]),
        .rd_resp (periph_rd_resp[1:0])
    );

    // ------------------------------------------------------------------------
    // Module 3 (Slot 1): Control & Status Registers (0x0000_0100 .. 0x01FF)
    // ------------------------------------------------------------------------
    ctrl_status_regs #(
        .ADDR_WIDTH   (OFFSET_WIDTH),
        .DATA_WIDTH   (DATA_WIDTH),
        .THRESHOLD_RST(32'h0000_000F),
        .PERIPH_ID_VAL(32'hA410_0100)
    ) u_ctrl_status_regs (
        .aclk    (aclk),
        .aresetn (aresetn),
        .wr_en   (periph_wr_en[1]),
        .wr_ready(periph_wr_ready[1]),
        .wr_addr (periph_wr_addr),
        .wr_data (reg_wr_data),
        .wr_strb (reg_wr_strb),
        .wr_resp (periph_wr_resp[3:2]),
        .rd_en   (periph_rd_en[1]),
        .rd_ready(periph_rd_ready[1]),
        .rd_addr (periph_rd_addr),
        .rd_data (periph_rd_data[63:32]),
        .rd_resp (periph_rd_resp[3:2]),
        .irq_out (irq_out)
    );

    // ------------------------------------------------------------------------
    // Module 5 (Slot 2): GPIO & Scratchpad Peripheral (0x0000_0200 .. 0x02FF)
    // ------------------------------------------------------------------------
    gpio_periph #(
        .ADDR_WIDTH(OFFSET_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) u_gpio_periph (
        .aclk    (aclk),
        .aresetn (aresetn),
        .wr_en   (periph_wr_en[2]),
        .wr_ready(periph_wr_ready[2]),
        .wr_addr (periph_wr_addr),
        .wr_data (reg_wr_data),
        .wr_strb (reg_wr_strb),
        .wr_resp (periph_wr_resp[5:4]),
        .rd_en   (periph_rd_en[2]),
        .rd_ready(periph_rd_ready[2]),
        .rd_addr (periph_rd_addr),
        .rd_data (periph_rd_data[95:64]),
        .rd_resp (periph_rd_resp[5:4]),
        .gpio_in (gpio_in),
        .gpio_out(gpio_out),
        .gpio_oe (gpio_oe)
    );

    // ------------------------------------------------------------------------
    // Module 6: Write & Read Response Router
    // ------------------------------------------------------------------------
    resp_router #(
        .NUM_SLOTS (NUM_SLOTS),
        .DATA_WIDTH(DATA_WIDTH),
        .FAULT_DATA(32'hDEAD_BEEF)
    ) u_resp_router (
        .wr_sel         (periph_wr_en),
        .wr_decerr      (wr_decerr),
        .periph_wr_ready(periph_wr_ready),
        .periph_wr_resp (periph_wr_resp),
        .reg_wr_ready   (reg_wr_ready),
        .reg_wr_resp    (reg_wr_resp),
        .rd_sel         (periph_rd_en),
        .rd_decerr      (rd_decerr),
        .periph_rd_ready(periph_rd_ready),
        .periph_rd_data (periph_rd_data),
        .periph_rd_resp (periph_rd_resp),
        .reg_rd_ready   (reg_rd_ready),
        .reg_rd_data    (reg_rd_data),
        .reg_rd_resp    (reg_rd_resp)
    );

endmodule
