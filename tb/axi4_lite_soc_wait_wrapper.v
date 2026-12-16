// ============================================================================
// Verification Component : axi4_lite_soc_wait_wrapper
// Description            : Simulation-Only SoC Wrapper with Configurable
//                          Downstream Peripheral Wait-State & Hang Injection.
//
// Purpose:
//   Wraps all six unmodified production RTL modules identically to
//   rtl/axi4_lite_soc_top.v, inserting per-slot (Slot 0 reg_bank,
//   Slot 1 ctrl_status_regs, Slot 2 gpio_periph) configurable wait-state and
//   hang injectors on the internal peripheral buses.
//
// How Wait States Are Injected Safely:
//   - While wait_cnt < cfg_wait (or cfg_hang == 1):
//       * gated_periph_en    = 1'b0 (prevents duplicate RW/W1C/SOFT_RST commits)
//       * gated_periph_ready = 1'b0 (stalls axi4_lite_slave_if via resp_router)
//       * gated_periph_rdata = 32'hBAAD_DEAD, gated_periph_resp = 2'b01 (EXOKAY)
//         (verifies axi4_lite_slave_if ignores wait-cycle garbage before ready=1)
//   - On the acceptance cycle (wait_cnt == cfg_wait && !cfg_hang):
//       * gated_periph_en passes raw periph_en, gated_periph_ready/data/resp
//         pass the real peripheral outputs directly through resp_router.
//   - Unmapped DECERR (addr_decoder -> resp_router wr_decerr/rd_decerr)
//     bypasses peripheral wait injectors cleanly, matching real SoC topology.
// ============================================================================

`timescale 1ns / 1ps

module axi4_lite_soc_wait_wrapper #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32,
    parameter STRB_WIDTH = (DATA_WIDTH / 8)
) (
    input  wire                    aclk,
    input  wire                    aresetn,

    // AXI4-Lite Slave Interface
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

    // External Subsystem I/O
    input  wire [DATA_WIDTH-1:0]   gpio_in,
    output wire [DATA_WIDTH-1:0]   gpio_out,
    output wire [DATA_WIDTH-1:0]   gpio_oe,
    output wire                    irq_out,

    // Wait-State & Hang Injection Controls (Simulation Only)
    input  wire [7:0]              cfg_wr_wait_0,
    input  wire [7:0]              cfg_wr_wait_1,
    input  wire [7:0]              cfg_wr_wait_2,
    input  wire [7:0]              cfg_rd_wait_0,
    input  wire [7:0]              cfg_rd_wait_1,
    input  wire [7:0]              cfg_rd_wait_2,
    input  wire [2:0]              cfg_wr_hang,
    input  wire [2:0]              cfg_rd_hang,

    // Internal Bus Visibility for Wait-State Invariant Checking
    output wire                    dbg_reg_wr_en,
    output wire                    dbg_reg_wr_ready,
    output wire [ADDR_WIDTH-1:0]   dbg_reg_wr_addr,
    output wire [DATA_WIDTH-1:0]   dbg_reg_wr_data,
    output wire [STRB_WIDTH-1:0]   dbg_reg_wr_strb,
    output wire                    dbg_reg_rd_en,
    output wire                    dbg_reg_rd_ready,
    output wire [ADDR_WIDTH-1:0]   dbg_reg_rd_addr
);

    localparam NUM_SLOTS    = 3;
    localparam OFFSET_WIDTH = 8;
    localparam [1:0] RESP_EXOKAY = 2'b01;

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

    assign dbg_reg_wr_en    = reg_wr_en;
    assign dbg_reg_wr_ready = reg_wr_ready;
    assign dbg_reg_wr_addr  = reg_wr_addr;
    assign dbg_reg_wr_data  = reg_wr_data;
    assign dbg_reg_wr_strb  = reg_wr_strb;
    assign dbg_reg_rd_en    = reg_rd_en;
    assign dbg_reg_rd_ready = reg_rd_ready;
    assign dbg_reg_rd_addr  = reg_rd_addr;

    // Address decoder <-> injector <-> peripherals / resp_router
    wire [NUM_SLOTS-1:0]            dec_periph_wr_en;
    wire [OFFSET_WIDTH-1:0]         periph_wr_addr;
    wire                            wr_decerr;

    wire [NUM_SLOTS-1:0]            dec_periph_rd_en;
    wire [OFFSET_WIDTH-1:0]         periph_rd_addr;
    wire                            rd_decerr;

    // Gated enables into peripherals
    wire [NUM_SLOTS-1:0]            gated_periph_wr_en;
    wire [NUM_SLOTS-1:0]            gated_periph_rd_en;

    // Raw peripheral responses
    wire [NUM_SLOTS-1:0]            raw_periph_wr_ready;
    wire [NUM_SLOTS*2-1:0]          raw_periph_wr_resp;
    wire [NUM_SLOTS-1:0]            raw_periph_rd_ready;
    wire [NUM_SLOTS*DATA_WIDTH-1:0] raw_periph_rd_data;
    wire [NUM_SLOTS*2-1:0]          raw_periph_rd_resp;

    // Gated responses into resp_router
    wire [NUM_SLOTS-1:0]            gated_periph_wr_ready;
    wire [NUM_SLOTS*2-1:0]          gated_periph_wr_resp;
    wire [NUM_SLOTS-1:0]            gated_periph_rd_ready;
    wire [NUM_SLOTS*DATA_WIDTH-1:0] gated_periph_rd_data;
    wire [NUM_SLOTS*2-1:0]          gated_periph_rd_resp;

    // ------------------------------------------------------------------------
    // Unmodified RTL Module 1: axi4_lite_slave_if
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
    // Unmodified RTL Module 4: addr_decoder
    // ------------------------------------------------------------------------
    addr_decoder #(
        .ADDR_WIDTH  (ADDR_WIDTH),
        .OFFSET_WIDTH(OFFSET_WIDTH),
        .NUM_SLOTS   (NUM_SLOTS)
    ) u_addr_decoder (
        .wr_en         (reg_wr_en),
        .wr_addr       (reg_wr_addr),
        .periph_wr_en  (dec_periph_wr_en),
        .periph_wr_addr(periph_wr_addr),
        .wr_decerr     (wr_decerr),
        .rd_en         (reg_rd_en),
        .rd_addr       (reg_rd_addr),
        .periph_rd_en  (dec_periph_rd_en),
        .periph_rd_addr(periph_rd_addr),
        .rd_decerr     (rd_decerr)
    );

    // ------------------------------------------------------------------------
    // Per-Slot Wait-State & Hang Injectors
    // ------------------------------------------------------------------------
    wire [NUM_SLOTS*8-1:0] cfg_wr_wait_vec = {cfg_wr_wait_2, cfg_wr_wait_1, cfg_wr_wait_0};
    wire [NUM_SLOTS*8-1:0] cfg_rd_wait_vec = {cfg_rd_wait_2, cfg_rd_wait_1, cfg_rd_wait_0};

    genvar s;
    generate
        for (s = 0; s < NUM_SLOTS; s = s + 1) begin : gen_wait_inj
            reg  [7:0] wr_wait_cnt;
            reg  [7:0] rd_wait_cnt;
            wire [7:0] slot_wr_target = cfg_wr_wait_vec[s*8 +: 8];
            wire [7:0] slot_rd_target = cfg_rd_wait_vec[s*8 +: 8];

            wire wr_grant = dec_periph_wr_en[s] && !cfg_wr_hang[s] && (wr_wait_cnt >= slot_wr_target);
            wire rd_grant = dec_periph_rd_en[s] && !cfg_rd_hang[s] && (rd_wait_cnt >= slot_rd_target);

            always @(posedge aclk or negedge aresetn) begin
                if (!aresetn) begin
                    wr_wait_cnt <= 8'd0;
                    rd_wait_cnt <= 8'd0;
                end else begin
                    if (!dec_periph_wr_en[s]) begin
                        wr_wait_cnt <= 8'd0;
                    end else if (wr_grant && raw_periph_wr_ready[s]) begin
                        wr_wait_cnt <= 8'd0;
                    end else if (!cfg_wr_hang[s] && (wr_wait_cnt < slot_wr_target)) begin
                        wr_wait_cnt <= wr_wait_cnt + 8'd1;
                    end

                    if (!dec_periph_rd_en[s]) begin
                        rd_wait_cnt <= 8'd0;
                    end else if (rd_grant && raw_periph_rd_ready[s]) begin
                        rd_wait_cnt <= 8'd0;
                    end else if (!cfg_rd_hang[s] && (rd_wait_cnt < slot_rd_target)) begin
                        rd_wait_cnt <= rd_wait_cnt + 8'd1;
                    end
                end
            end

            assign gated_periph_wr_en[s]                  = wr_grant;
            assign gated_periph_wr_ready[s]               = wr_grant ? raw_periph_wr_ready[s] : 1'b0;
            assign gated_periph_wr_resp[s*2 +: 2]         = wr_grant ? raw_periph_wr_resp[s*2 +: 2] : RESP_EXOKAY;

            assign gated_periph_rd_en[s]                  = rd_grant;
            assign gated_periph_rd_ready[s]               = rd_grant ? raw_periph_rd_ready[s] : 1'b0;
            assign gated_periph_rd_data[s*32 +: 32]       = rd_grant ? raw_periph_rd_data[s*32 +: 32] : 32'hBAAD_DEAD;
            assign gated_periph_rd_resp[s*2 +: 2]         = rd_grant ? raw_periph_rd_resp[s*2 +: 2] : RESP_EXOKAY;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Unmodified RTL Peripherals (Slots 0, 1, 2)
    // ------------------------------------------------------------------------
    reg_bank #(
        .ADDR_WIDTH(OFFSET_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .NUM_REGS  (8),
        .RESET_VAL (32'h0000_0000)
    ) u_reg_bank (
        .aclk    (aclk),
        .aresetn (aresetn),
        .wr_en   (gated_periph_wr_en[0]),
        .wr_ready(raw_periph_wr_ready[0]),
        .wr_addr (periph_wr_addr),
        .wr_data (reg_wr_data),
        .wr_strb (reg_wr_strb),
        .wr_resp (raw_periph_wr_resp[1:0]),
        .rd_en   (gated_periph_rd_en[0]),
        .rd_ready(raw_periph_rd_ready[0]),
        .rd_addr (periph_rd_addr),
        .rd_data (raw_periph_rd_data[31:0]),
        .rd_resp (raw_periph_rd_resp[1:0])
    );

    ctrl_status_regs #(
        .ADDR_WIDTH   (OFFSET_WIDTH),
        .DATA_WIDTH   (DATA_WIDTH),
        .THRESHOLD_RST(32'h0000_000F),
        .PERIPH_ID_VAL(32'hA410_0100)
    ) u_ctrl_status_regs (
        .aclk    (aclk),
        .aresetn (aresetn),
        .wr_en   (gated_periph_wr_en[1]),
        .wr_ready(raw_periph_wr_ready[1]),
        .wr_addr (periph_wr_addr),
        .wr_data (reg_wr_data),
        .wr_strb (reg_wr_strb),
        .wr_resp (raw_periph_wr_resp[3:2]),
        .rd_en   (gated_periph_rd_en[1]),
        .rd_ready(raw_periph_rd_ready[1]),
        .rd_addr (periph_rd_addr),
        .rd_data (raw_periph_rd_data[63:32]),
        .rd_resp (raw_periph_rd_resp[3:2]),
        .irq_out (irq_out)
    );

    gpio_periph #(
        .ADDR_WIDTH(OFFSET_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) u_gpio_periph (
        .aclk    (aclk),
        .aresetn (aresetn),
        .wr_en   (gated_periph_wr_en[2]),
        .wr_ready(raw_periph_wr_ready[2]),
        .wr_addr (periph_wr_addr),
        .wr_data (reg_wr_data),
        .wr_strb (reg_wr_strb),
        .wr_resp (raw_periph_wr_resp[5:4]),
        .rd_en   (gated_periph_rd_en[2]),
        .rd_ready(raw_periph_rd_ready[2]),
        .rd_addr (periph_rd_addr),
        .rd_data (raw_periph_rd_data[95:64]),
        .rd_resp (raw_periph_rd_resp[5:4]),
        .gpio_in (gpio_in),
        .gpio_out(gpio_out),
        .gpio_oe (gpio_oe)
    );

    // ------------------------------------------------------------------------
    // Unmodified RTL Module 6: resp_router
    // ------------------------------------------------------------------------
    resp_router #(
        .NUM_SLOTS (NUM_SLOTS),
        .DATA_WIDTH(DATA_WIDTH),
        .FAULT_DATA(32'hDEAD_BEEF)
    ) u_resp_router (
        .wr_sel         (dec_periph_wr_en),
        .wr_decerr      (wr_decerr),
        .periph_wr_ready(gated_periph_wr_ready),
        .periph_wr_resp (gated_periph_wr_resp),
        .reg_wr_ready   (reg_wr_ready),
        .reg_wr_resp    (reg_wr_resp),
        .rd_sel         (dec_periph_rd_en),
        .rd_decerr      (rd_decerr),
        .periph_rd_ready(gated_periph_rd_ready),
        .periph_rd_data (gated_periph_rd_data),
        .periph_rd_resp (gated_periph_rd_resp),
        .reg_rd_ready   (reg_rd_ready),
        .reg_rd_data    (reg_rd_data),
        .reg_rd_resp    (reg_rd_resp)
    );

endmodule
