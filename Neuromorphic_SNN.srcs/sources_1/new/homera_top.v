`timescale 1ns / 1ps
// ===========================================================================
// HOMERA - HOMEostatic Retina with Asymmetric ON/OFF pathways
// ---------------------------------------------------------------------------
// Streaming neuromorphic retina: 8-bit grayscale pixels in (raster order,
// up to one per clock), ON/OFF spikes out (one result per interior pixel).
//
//   window -> centre-surround -> temporal high-pass -> ON / OFF LIF neurons
//                                                   -> per-frame threshold control
//
// Pipeline:  S0 window registers (state RAM read issued)
//            S1 neuron update, state RAM write-back
//            S2 registered spike outputs
//            S3 frame counters and threshold update (pipelined off the
//               neuron path so the RAM -> neuron -> controller chain is cut)
// Consecutive pixels never share a state address, so there is no
// read-after-write hazard; the same address recurs only one frame later.
//
// Switches (sampled on the first pixel of each frame):
//   sw_adapt = 0 : fixed threshold TH_FIX (baseline)
//   sw_adapt = 1 : homeostatic thresholds
//   sw_split = 1 : separate ON and OFF thresholds (HOMERA); 0 : one shared
//   clear    = 1 : treat the frame as an init frame (state reset, no spikes)
// Only multipliers used: none (shifts and adds).  W and H must be powers of two.
// ===========================================================================
module homera_top #(
    parameter W        = 128,
    parameter H        = 128,
    parameter F        = 4,
    parameter K        = 2,
    parameter LEAK_ON  = 2,
    parameter LEAK_OFF = 1,
    parameter TH_FIX   = 40,
    parameter TH_INIT  = 40,
    parameter TH_MIN   = 8,
    parameter TH_MAX   = 4095,
    parameter R_MIN    = 100,
    parameter R_MAX    = 400,
    parameter VMAX     = 4095
)(
    input  wire          clk,
    input  wire          rst,
    input  wire          pix_valid,
    input  wire [7:0]    pix,
    input  wire          sw_adapt,
    input  wire          sw_split,
    input  wire          clear,
    output reg           spk_valid,
    output reg           spk_on,
    output reg           spk_off,
    output reg  [$clog2(W)-1:0] spk_x,
    output reg  [$clog2(H)-1:0] spk_y,
    output reg           frame_done,
    output reg  [11:0]   th_on,
    output reg  [11:0]   th_off,
    output reg  [$clog2(W*H):0] n_on_last,
    output reg  [$clog2(W*H):0] n_off_last
);
    localparam XW = $clog2(W);
    localparam YW = $clog2(H);
    localparam AW = XW + YW;
    localparam CW = AW + 1;
    localparam LW = 14;
    localparam VW = 12;
    localparam DW = LW + 2 * VW;
    localparam [CW-1:0] RMIN_C  = R_MIN;
    localparam [CW-1:0] RMAX_C  = R_MAX;
    localparam [CW:0]   RMIN2_C = 2 * R_MIN;
    localparam [CW:0]   RMAX2_C = 2 * R_MAX;
    localparam [11:0]   THFIX_C = TH_FIX;
    localparam [11:0]   THINI_C = TH_INIT;

    // ---------------- S0: window ----------------
    wire w_valid, w_last, w_init, w_adapt, w_split;
    wire [XW-1:0] w_cx;
    wire [YW-1:0] w_cy;
    wire [7:0] t0, t1, t2, m0, m1, m2, b0, b1, b2;
    homera_window #(.W(W), .H(H), .XW(XW), .YW(YW)) u_win (
        .clk(clk), .rst(rst), .pix_valid(pix_valid), .pix(pix),
        .sw_adapt(sw_adapt), .sw_split(sw_split), .clear(clear),
        .win_valid(w_valid), .cx(w_cx), .cy(w_cy), .win_last(w_last),
        .win_init(w_init), .win_adapt(w_adapt), .win_split(w_split),
        .t0(t0), .t1(t1), .t2(t2), .m0(m0), .m1(m1), .m2(m2), .b0(b0), .b1(b1), .b2(b2));

    wire signed [9:0] w_dog;
    homera_dog u_dog (.t0(t0), .t1(t1), .t2(t2), .m0(m0), .m1(m1), .m2(m2),
                      .b0(b0), .b1(b1), .b2(b2), .dog(w_dog));

    // ---------------- S1: neuron update ----------------
    reg               s1_valid, s1_last, s1_init, s1_adapt, s1_split;
    reg signed [9:0]  s1_dog;
    reg [XW-1:0]      s1_x;
    reg [YW-1:0]      s1_y;
    wire [DW-1:0]     st_rd;
    wire [DW-1:0]     st_wr;

    homera_state_ram #(.AW(AW), .DW(DW)) u_ram (
        .clk(clk), .we(s1_valid), .waddr({s1_y, s1_x}), .wdata(st_wr),
        .raddr({w_cy, w_cx}), .rdata(st_rd));

    always @(posedge clk) begin
        if (rst) begin
            s1_valid <= 1'b0; s1_last <= 1'b0; s1_init <= 1'b0;
            s1_adapt <= 1'b0; s1_split <= 1'b0; s1_dog <= 0; s1_x <= 0; s1_y <= 0;
        end else begin
            s1_valid <= w_valid;
            s1_last  <= w_valid && w_last;
            s1_init  <= w_init;  s1_adapt <= w_adapt; s1_split <= w_split;
            s1_dog   <= w_dog;   s1_x <= w_cx;        s1_y <= w_cy;
        end
    end

    wire [VW-1:0] th_on_e  = s1_adapt ? th_on : THFIX_C;
    wire [VW-1:0] th_off_e = s1_adapt ? (s1_split ? th_off : th_on) : THFIX_C;

    wire signed [LW-1:0] lpq_n;
    wire [VW-1:0] von_n, voff_n;
    wire fire_on, fire_off;
    homera_neuron #(.F(F), .K(K), .LEAK_ON(LEAK_ON), .LEAK_OFF(LEAK_OFF),
                    .VMAX(VMAX), .LW(LW), .VW(VW)) u_neu (
        .init(s1_init), .dog(s1_dog),
        .lpq(st_rd[DW-1 -: LW]), .von(st_rd[2*VW-1 -: VW]), .voff(st_rd[VW-1:0]),
        .th_on(th_on_e), .th_off(th_off_e),
        .lpq_n(lpq_n), .von_n(von_n), .voff_n(voff_n),
        .fire_on(fire_on), .fire_off(fire_off));
    assign st_wr = {lpq_n, von_n, voff_n};

    // ---------------- frame statistics and threshold control ----------------
    reg  [CW-1:0] cnt_on, cnt_off;
    reg           s2_last, s2_init, s2_adapt, s2_split;
    wire [CW-1:0] n_on  = cnt_on  + spk_on;     // spk_* are the registered S2 spikes
    wire [CW-1:0] n_off = cnt_off + spk_off;
    wire [CW:0]   n_sum = n_on + n_off;

    wire [VW-1:0] nx_on, nx_off, nx_sh;
    homera_ctrl #(.VW(VW), .CW(CW), .TH_MIN(TH_MIN), .TH_MAX(TH_MAX)) u_c_on (
        .th(th_on), .n(n_on), .rmin(RMIN_C), .rmax(RMAX_C), .th_next(nx_on));
    homera_ctrl #(.VW(VW), .CW(CW), .TH_MIN(TH_MIN), .TH_MAX(TH_MAX)) u_c_off (
        .th(th_off), .n(n_off), .rmin(RMIN_C), .rmax(RMAX_C), .th_next(nx_off));
    homera_ctrl #(.VW(VW), .CW(CW+1), .TH_MIN(TH_MIN), .TH_MAX(TH_MAX)) u_c_sh (
        .th(th_on), .n(n_sum), .rmin(RMIN2_C), .rmax(RMAX2_C), .th_next(nx_sh));

    // ---------------- S2: outputs ----------------
    always @(posedge clk) begin
        if (rst) begin
            spk_valid <= 1'b0; spk_on <= 1'b0; spk_off <= 1'b0; spk_x <= 0; spk_y <= 0;
            s2_last <= 1'b0; s2_init <= 1'b0; s2_adapt <= 1'b0; s2_split <= 1'b0;
        end else begin
            spk_valid <= s1_valid;
            spk_on    <= s1_valid && fire_on;
            spk_off   <= s1_valid && fire_off;
            spk_x     <= s1_x;
            spk_y     <= s1_y;
            s2_last   <= s1_valid && s1_last;
            s2_init   <= s1_init; s2_adapt <= s1_adapt; s2_split <= s1_split;
        end
    end

    // ---------------- S3: frame statistics, threshold update ----------------
    always @(posedge clk) begin
        if (rst) begin
            frame_done <= 1'b0;
            th_on <= THINI_C; th_off <= THINI_C;
            cnt_on <= 0; cnt_off <= 0; n_on_last <= 0; n_off_last <= 0;
        end else begin
            frame_done <= s2_last;
            if (spk_valid) begin
                if (s2_last) begin
                    cnt_on <= 0; cnt_off <= 0;
                    n_on_last <= n_on; n_off_last <= n_off;
                    if (s2_adapt && !s2_init) begin
                        if (s2_split) begin
                            th_on <= nx_on;  th_off <= nx_off;
                        end else begin
                            th_on <= nx_sh;  th_off <= nx_sh;
                        end
                    end
                end else begin
                    cnt_on <= n_on; cnt_off <= n_off;
                end
            end
        end
    end
endmodule
