`timescale 1ns / 1ps
// ---------------------------------------------------------------------------
// HOMERA - 3x3 window generator
// Two line buffers (previous two rows) + 3x3 tap registers.
// Input: one 8-bit pixel per cycle when pix_valid, raster order, frame of W x H.
// After the clock edge that accepts pixel (x, y) with x >= 2 and y >= 2,
// win_valid = 1 and the taps hold the 3x3 neighbourhood centred on (x-1, y-1).
// Tap naming: <row><col>, row t/m/b = top/middle/bottom, col 0/1/2 = left/centre/right.
// The frame flags (init, adapt, split) are latched on the first pixel of a frame
// and travel with every window so the pipeline never mixes two frames.
// ---------------------------------------------------------------------------
module homera_window #(
    parameter W  = 128,
    parameter H  = 128,
    parameter XW = 7,           // log2(W)
    parameter YW = 7            // log2(H)
)(
    input  wire          clk,
    input  wire          rst,
    input  wire          pix_valid,
    input  wire [7:0]    pix,
    input  wire          sw_adapt,
    input  wire          sw_split,
    input  wire          clear,      // sampled on the first pixel of a frame
    output reg           win_valid,
    output reg  [XW-1:0] cx,
    output reg  [YW-1:0] cy,
    output reg           win_last,   // centre is the last interior pixel of the frame
    output reg           win_init,
    output reg           win_adapt,
    output reg           win_split,
    output reg  [7:0]    t0, t1, t2, m0, m1, m2, b0, b1, b2
);
    reg [7:0] lb1 [0:W-1];          // row y-1
    reg [7:0] lb2 [0:W-1];          // row y-2
    reg [XW-1:0] x;
    reg [YW-1:0] y;
    reg warm, fr_init, fr_adapt, fr_split;

    wire first = (x == 0) && (y == 0);
    // flags for the pixel being accepted now (new values on the first pixel)
    wire cur_init  = first ? (!warm || clear) : fr_init;
    wire cur_adapt = first ? sw_adapt : fr_adapt;
    wire cur_split = first ? sw_split : fr_split;

    wire [7:0] top = lb2[x];
    wire [7:0] mid = lb1[x];

    integer i;
    initial begin
        for (i = 0; i < W; i = i + 1) begin lb1[i] = 8'd0; lb2[i] = 8'd0; end
    end

    always @(posedge clk) begin
        if (pix_valid) begin
            lb2[x] <= mid;
            lb1[x] <= pix;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            x <= 0; y <= 0; warm <= 1'b0;
            fr_init <= 1'b1; fr_adapt <= 1'b0; fr_split <= 1'b0;
            win_valid <= 1'b0; win_last <= 1'b0;
            win_init <= 1'b0; win_adapt <= 1'b0; win_split <= 1'b0;
            cx <= 0; cy <= 0;
            t0 <= 0; t1 <= 0; t2 <= 0; m0 <= 0; m1 <= 0; m2 <= 0; b0 <= 0; b1 <= 0; b2 <= 0;
        end else begin
            win_valid <= 1'b0;
            if (pix_valid) begin
                // shift the 3x3 window one column to the left, new column on the right
                t0 <= t1; t1 <= t2; t2 <= top;
                m0 <= m1; m1 <= m2; m2 <= mid;
                b0 <= b1; b1 <= b2; b2 <= pix;
                if (first) begin
                    warm <= 1'b1;
                    fr_init <= cur_init; fr_adapt <= cur_adapt; fr_split <= cur_split;
                end
                win_valid <= (x >= 2) && (y >= 2);
                win_last  <= (x == W-1) && (y == H-1);
                cx <= x - 1'b1;
                cy <= y - 1'b1;
                win_init <= cur_init; win_adapt <= cur_adapt; win_split <= cur_split;
                if (x == W-1) begin
                    x <= 0;
                    y <= (y == H-1) ? {YW{1'b0}} : y + 1'b1;
                end else begin
                    x <= x + 1'b1;
                end
            end
        end
    end
endmodule
