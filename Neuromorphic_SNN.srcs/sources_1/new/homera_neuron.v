`timescale 1ns / 1ps
// ---------------------------------------------------------------------------
// HOMERA - per-pixel datapath (purely combinational, shifts and adds only)
//   1. centre-surround:  sur = (3*(N+S+E+W) + corners) >> 4,  dog = C - sur
//   2. temporal high-pass with F fractional bits:
//        hpq = (dog << F) - lpq ; lpq' = lpq + (hpq >>> K) ; hp = hpq >>> F
//   3. ON/OFF split and leaky integrate-and-fire with saturation at VMAX:
//        v' = sat(v - (v >> LEAK) + in) ; fire if v' >= th ; reset v' to 0
//   On an init frame: lpq' = dog << F, v' = 0, no spike.
// ---------------------------------------------------------------------------
module homera_dog (
    input  wire [7:0] t0, t1, t2, m0, m1, m2, b0, b1, b2,
    output wire signed [9:0] dog
);
    wire [9:0]  sum4 = t1 + b1 + m0 + m2;              // N + S + W + E
    wire [9:0]  sumc = t0 + t2 + b0 + b2;              // corners
    wire [11:0] wsum = {sum4, 1'b0} + sum4 + sumc;     // 3*sum4 + sumc  (max 4080)
    wire [7:0]  sur  = wsum[11:4];
    assign dog = $signed({2'b00, m1}) - $signed({2'b00, sur});
endmodule

module homera_neuron #(
    parameter F        = 4,
    parameter K        = 2,
    parameter LEAK_ON  = 2,
    parameter LEAK_OFF = 1,
    parameter VMAX     = 4095,
    parameter LW       = 14,      // low-pass state width (signed)
    parameter VW       = 12       // membrane width (unsigned)
)(
    input  wire                 init,
    input  wire signed [9:0]    dog,
    input  wire signed [LW-1:0] lpq,
    input  wire [VW-1:0]        von,
    input  wire [VW-1:0]        voff,
    input  wire [VW-1:0]        th_on,
    input  wire [VW-1:0]        th_off,
    output wire signed [LW-1:0] lpq_n,
    output wire [VW-1:0]        von_n,
    output wire [VW-1:0]        voff_n,
    output wire                 fire_on,
    output wire                 fire_off
);
    wire signed [LW:0]   dogq = $signed(dog) <<< F;             // dog << F
    wire signed [LW:0]   hpq  = dogq - lpq;
    wire signed [LW:0]   lpn  = lpq + (hpq >>> K);
    wire signed [LW-F:0] hp   = hpq >>> F;
    wire signed [LW-F:0] nhp  = -hp;                     // magnitude of a negative hp
    // hp and nhp are only used when positive, so zero-extension is safe
    wire [VW-1:0] in_on  = (hp  > 0) ? {{(VW-LW+F-1){1'b0}}, hp}  : {VW{1'b0}};
    wire [VW-1:0] in_off = (nhp > 0) ? {{(VW-LW+F-1){1'b0}}, nhp} : {VW{1'b0}};

    wire [VW:0] son  = von  - (von  >> LEAK_ON)  + in_on;
    wire [VW:0] soff = voff - (voff >> LEAK_OFF) + in_off;
    wire [VW-1:0] non  = (son  > VMAX) ? VMAX : son[VW-1:0];
    wire [VW-1:0] noff = (soff > VMAX) ? VMAX : soff[VW-1:0];

    assign fire_on  = !init && (non  >= th_on);
    assign fire_off = !init && (noff >= th_off);
    assign lpq_n  = init ? dogq[LW-1:0] : lpn[LW-1:0];
    assign von_n  = (init || fire_on)  ? {VW{1'b0}} : non;
    assign voff_n = (init || fire_off) ? {VW{1'b0}} : noff;
endmodule
