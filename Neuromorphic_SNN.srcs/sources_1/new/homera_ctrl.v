`timescale 1ns / 1ps
// ---------------------------------------------------------------------------
// HOMERA - homeostatic threshold rule (combinational, one pathway)
//   if   n > rmax : th' = th + (th >> 3) + 1      (about +12.5 %)
//   elif n < rmin : th' = th - (th >> 4) - 1      (about -6.25 %)
//   else          : th' = th
//   then clamp to [TH_MIN, TH_MAX]
// Raising faster than lowering stops the loop from ringing.
// ---------------------------------------------------------------------------
module homera_ctrl #(
    parameter VW     = 12,
    parameter CW     = 16,
    parameter TH_MIN = 8,
    parameter TH_MAX = 4095
)(
    input  wire [VW-1:0] th,
    input  wire [CW-1:0] n,
    input  wire [CW-1:0] rmin,
    input  wire [CW-1:0] rmax,
    output wire [VW-1:0] th_next
);
    localparam [VW:0] THMAX_C = TH_MAX;
    localparam [VW:0] THMIN_C = TH_MIN;
    wire [VW:0] up   = th + (th >> 3) + 1'b1;
    wire [VW:0] down = th - (th >> 4) - 1'b1;      // never negative for th >= 1
    wire [VW:0] raw  = (n > rmax) ? up : (n < rmin) ? down : {1'b0, th};
    wire [VW:0] clamped = (raw > THMAX_C) ? THMAX_C : (raw < THMIN_C) ? THMIN_C : raw;
    assign th_next = clamped[VW-1:0];
endmodule
