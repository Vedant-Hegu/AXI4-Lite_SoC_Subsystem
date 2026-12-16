// ============================================================================
// Module      : addr_decoder
// Description : Dual-Channel Combinational Address Decoder.
//               Independently decodes 32-bit write and read byte addresses
//               across the four regions defined in docs/ARCHITECTURE.md:
//                 - 0x0000_0000 .. 0x0000_00FF : Slot 0 (reg_bank)
//                 - 0x0000_0100 .. 0x0000_01FF : Slot 1 (ctrl_status_regs)
//                 - 0x0000_0200 .. 0x0000_02FF : Slot 2 (gpio_periph)
//                 - 0x0000_0300 .. 0xFFFF_FFFF : Unmapped (DECERR)
//
// Key Design Properties:
//   - Write and read decode paths are completely independent.
//   - Generates one-hot peripheral enables gated by wr_en / rd_en to prevent
//     unintended peripheral accesses when idle or on unmapped addresses.
//   - Extracts OFFSET_WIDTH-bit local byte offset for each peripheral.
//   - Preserves lower unaligned offset bits inside mapped slots so each
//     peripheral can detect misaligned accesses and raise SLVERR.
// ============================================================================

`timescale 1ns / 1ps

module addr_decoder #(
    parameter ADDR_WIDTH   = 32,
    parameter OFFSET_WIDTH = 8,
    parameter NUM_SLOTS    = 3
) (
    // ------------------------------------------------------------------------
    // Write Channel Decode
    // ------------------------------------------------------------------------
    input  wire                    wr_en,
    input  wire [ADDR_WIDTH-1:0]   wr_addr,
    output wire [NUM_SLOTS-1:0]    periph_wr_en,
    output wire [OFFSET_WIDTH-1:0] periph_wr_addr,
    output wire                    wr_decerr,

    // ------------------------------------------------------------------------
    // Read Channel Decode
    // ------------------------------------------------------------------------
    input  wire                    rd_en,
    input  wire [ADDR_WIDTH-1:0]   rd_addr,
    output wire [NUM_SLOTS-1:0]    periph_rd_en,
    output wire [OFFSET_WIDTH-1:0] periph_rd_addr,
    output wire                    rd_decerr
);

    localparam TAG_WIDTH = ADDR_WIDTH - OFFSET_WIDTH;

    localparam [TAG_WIDTH-1:0] TAG_SLOT0 = 24'h000000; // 0x0000_00xx
    localparam [TAG_WIDTH-1:0] TAG_SLOT1 = 24'h000001; // 0x0000_01xx
    localparam [TAG_WIDTH-1:0] TAG_SLOT2 = 24'h000002; // 0x0000_02xx

    // Upper address tags
    wire [TAG_WIDTH-1:0] wr_tag = wr_addr[ADDR_WIDTH-1:OFFSET_WIDTH];
    wire [TAG_WIDTH-1:0] rd_tag = rd_addr[ADDR_WIDTH-1:OFFSET_WIDTH];

    // Write hit detection
    wire wr_hit_slot0 = (wr_tag == TAG_SLOT0);
    wire wr_hit_slot1 = (wr_tag == TAG_SLOT1);
    wire wr_hit_slot2 = (wr_tag == TAG_SLOT2);
    wire wr_any_hit   = wr_hit_slot0 || wr_hit_slot1 || wr_hit_slot2;

    assign periph_wr_en[0] = wr_en && wr_hit_slot0;
    assign periph_wr_en[1] = wr_en && wr_hit_slot1;
    assign periph_wr_en[2] = wr_en && wr_hit_slot2;
    assign periph_wr_addr  = wr_addr[OFFSET_WIDTH-1:0];
    assign wr_decerr       = wr_en && !wr_any_hit;

    // Read hit detection
    wire rd_hit_slot0 = (rd_tag == TAG_SLOT0);
    wire rd_hit_slot1 = (rd_tag == TAG_SLOT1);
    wire rd_hit_slot2 = (rd_tag == TAG_SLOT2);
    wire rd_any_hit   = rd_hit_slot0 || rd_hit_slot1 || rd_hit_slot2;

    assign periph_rd_en[0] = rd_en && rd_hit_slot0;
    assign periph_rd_en[1] = rd_en && rd_hit_slot1;
    assign periph_rd_en[2] = rd_en && rd_hit_slot2;
    assign periph_rd_addr  = rd_addr[OFFSET_WIDTH-1:0];
    assign rd_decerr       = rd_en && !rd_any_hit;

endmodule
