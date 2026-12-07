`timescale 1ns / 1ps
// ===========================================================================
// HOMERA AXI wrapper for Zynq / PYNQ (PYNQ-Z2)
// ---------------------------------------------------------------------------
// s_axis : 8-bit pixels in, raster order, 128x128 per frame (from AXI DMA MM2S)
// m_axis : one byte per interior pixel (126x126 per frame) to AXI DMA S2MM
//          byte = {6'b0, ON, OFF};  TLAST after the last pixel of every
//          BATCH-th frame (BATCH = 1 by default: one DMA transfer per frame)
// s_axi  : AXI4-Lite registers
//   0x00 CTRL    bit0 adapt, bit1 split, bit2 clear (sampled at each frame start),
//                bit31 = soft reset (write 1; self-clearing, retina back to power-on state)
//   0x04 FRAMES  number of frames finished since reset           (read only)
//   0x08 TH      [27:16] th_off, [11:0] th_on  (after the last frame's update)
//   0x0C COUNTS  [30:16] OFF spikes, [14:0] ON spikes  (of the last frame)
//   0x10 ID      0x484F4D52 ("HOMR")
//   0x14 VERSION 0x00010000
//   0x18 SIZE    [31:16] H, [15:0] W
//   0x1C BATCH   frames per TLAST (default 1)
// The retina core accepts one pixel per clock and has no stall input, so a small
// output FIFO holds results; s_axis_tready drops when that FIFO is nearly full.
// The core (homera_top) is unchanged from the verified design.
// ===========================================================================
module homera_axis #(
    parameter W = 128, parameter H = 128,
    parameter TH_FIX = 40, parameter TH_INIT = 40,
    parameter R_MIN = 300, parameter R_MAX = 900,
    parameter FIFO_AW = 6
)(
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axis:m_axis:s_axi, ASSOCIATED_RESET aresetn" *)
    input  wire        aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input  wire        aresetn,

    input  wire [7:0]  s_axis_tdata,
    input  wire        s_axis_tvalid,
    output wire        s_axis_tready,
    input  wire        s_axis_tlast,

    output wire [7:0]  m_axis_tdata,
    output wire        m_axis_tvalid,
    input  wire        m_axis_tready,
    output wire        m_axis_tlast,

    input  wire [5:0]  s_axi_awaddr,
    input  wire [2:0]  s_axi_awprot,
    input  wire        s_axi_awvalid,
    output reg         s_axi_awready,
    input  wire [31:0] s_axi_wdata,
    input  wire [3:0]  s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output reg         s_axi_wready,
    output wire [1:0]  s_axi_bresp,
    output reg         s_axi_bvalid,
    input  wire        s_axi_bready,
    input  wire [5:0]  s_axi_araddr,
    input  wire [2:0]  s_axi_arprot,
    input  wire        s_axi_arvalid,
    output reg         s_axi_arready,
    output reg  [31:0] s_axi_rdata,
    output wire [1:0]  s_axi_rresp,
    output reg         s_axi_rvalid,
    input  wire        s_axi_rready
);
    localparam XW = $clog2(W), YW = $clog2(H), CW = XW + YW + 1;
    localparam DEPTH = 1 << FIFO_AW;
    localparam [15:0] W16 = W, H16 = H;

    // ---------------- registers ----------------
    reg  [2:0]  ctrl;
    reg  [3:0]  srst_cnt;
    reg  [31:0] frames, batch;
    wire        core_rst = !aresetn || (srst_cnt != 0);
    assign s_axi_bresp = 2'b00;
    assign s_axi_rresp = 2'b00;

    // ---------------- retina core ----------------
    wire        spk_valid, spk_on, spk_off, frame_done;
    wire [XW-1:0] spk_x;
    wire [YW-1:0] spk_y;
    wire [11:0] th_on, th_off;
    wire [CW-1:0] n_on, n_off;
    reg  [FIFO_AW:0] fcount;
    wire        accept = s_axis_tvalid && s_axis_tready;
    assign s_axis_tready = !core_rst && (fcount <= DEPTH - 8);

    homera_top #(.W(W), .H(H), .TH_FIX(TH_FIX), .TH_INIT(TH_INIT), .R_MIN(R_MIN), .R_MAX(R_MAX)) u_core (
        .clk(aclk), .rst(core_rst), .pix_valid(accept), .pix(s_axis_tdata),
        .sw_adapt(ctrl[0]), .sw_split(ctrl[1]), .clear(ctrl[2]),
        .spk_valid(spk_valid), .spk_on(spk_on), .spk_off(spk_off), .spk_x(spk_x), .spk_y(spk_y),
        .frame_done(frame_done), .th_on(th_on), .th_off(th_off), .n_on_last(n_on), .n_off_last(n_off));

    // ---------------- output FIFO ----------------
    reg  [8:0] fmem [0:DEPTH-1];
    reg  [FIFO_AW-1:0] wptr, rptr;
    reg  [31:0] bcnt;
    wire last_px = spk_valid && (spk_x == W-2) && (spk_y == H-2);
    wire push    = spk_valid;
    wire pop     = m_axis_tvalid && m_axis_tready;
    wire tl      = last_px && (bcnt + 1 >= batch);
    assign m_axis_tvalid = (fcount != 0);
    assign m_axis_tdata  = {6'b0, fmem[rptr][1:0]};
    assign m_axis_tlast  = fmem[rptr][8];

    always @(posedge aclk) begin
        if (push) fmem[wptr] <= {tl, 6'b0, spk_on, spk_off};
        if (core_rst) begin
            wptr <= 0; rptr <= 0; fcount <= 0; bcnt <= 0; frames <= 0;
        end else begin
            if (push) wptr <= wptr + 1'b1;
            if (pop)  rptr <= rptr + 1'b1;
            fcount <= fcount + push - pop;
            if (last_px) bcnt <= tl ? 32'd0 : bcnt + 1'b1;
            if (frame_done) frames <= frames + 1'b1;
        end
    end

    // ---------------- AXI4-Lite ----------------
    always @(posedge aclk) begin
        if (!aresetn) begin
            s_axi_awready <= 1'b0; s_axi_wready <= 1'b0; s_axi_bvalid <= 1'b0;
            s_axi_arready <= 1'b0; s_axi_rvalid <= 1'b0; s_axi_rdata <= 32'd0;
            ctrl <= 3'b011; srst_cnt <= 4'd0; batch <= 32'd1;
        end else begin
            if (srst_cnt != 0) srst_cnt <= srst_cnt - 1'b1;
            // write: take address and data together
            s_axi_awready <= 1'b0; s_axi_wready <= 1'b0;
            if (s_axi_awvalid && s_axi_wvalid && !s_axi_bvalid && !s_axi_awready) begin
                s_axi_awready <= 1'b1; s_axi_wready <= 1'b1; s_axi_bvalid <= 1'b1;
                case (s_axi_awaddr[5:2])
                    4'd0: begin
                              ctrl <= s_axi_wdata[2:0];
                              if (s_axi_wdata[31]) srst_cnt <= 4'd15;
                          end
                    4'd7: batch <= (s_axi_wdata == 0) ? 32'd1 : s_axi_wdata;
                    default: ;
                endcase
            end else if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 1'b0;
            // read
            s_axi_arready <= 1'b0;
            if (s_axi_arvalid && !s_axi_rvalid && !s_axi_arready) begin
                s_axi_arready <= 1'b1; s_axi_rvalid <= 1'b1;
                case (s_axi_araddr[5:2])
                    4'd0: s_axi_rdata <= {29'd0, ctrl};
                    4'd1: s_axi_rdata <= frames;
                    4'd2: s_axi_rdata <= {4'd0, th_off, 4'd0, th_on};
                    4'd3: s_axi_rdata <= {{(16-CW){1'b0}}, n_off, {(16-CW){1'b0}}, n_on};
                    4'd4: s_axi_rdata <= 32'h484F4D52;
                    4'd5: s_axi_rdata <= 32'h00010000;
                    4'd6: s_axi_rdata <= {H16, W16};
                    4'd7: s_axi_rdata <= batch;
                    default: s_axi_rdata <= 32'hDEADBEEF;
                endcase
            end else if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 1'b0;
        end
    end
endmodule
