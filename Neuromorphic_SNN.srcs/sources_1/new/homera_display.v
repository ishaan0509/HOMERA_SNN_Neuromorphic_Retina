`timescale 1ns / 1ps
// ---------------------------------------------------------------------------
// HOMERA board - VGA 640x480 @ 60 Hz (25 MHz pixel enable from the 50 MHz clock)
//   left panel : retina input, 128x128 shown 2x  (grayscale, 4 bit)
//   right panel: spikes, 128x128 shown 2x  (ON = green, OFF = red, both = yellow)
//   bottom     : threshold bars (ON green, OFF red), 1 pixel per threshold step (max 511)
// The panels read two display memories in the top level (1-clock read latency).
// ---------------------------------------------------------------------------
module homera_vga (
    input  wire        clk,           // 50 MHz
    input  wire        rst,
    output reg  [13:0] img_addr,      // to input display memory
    input  wire [3:0]  img_data,
    output reg  [13:0] spk_addr,      // to spike display memory
    input  wire [1:0]  spk_data,      // {on, off}
    input  wire [11:0] th_on,
    input  wire [11:0] th_off,
    input  wire        demo_mode,
    output reg         hsync,
    output reg         vsync,
    output reg  [3:0]  r,
    output reg  [3:0]  g,
    output reg  [3:0]  b
);
    // 640x480@60: h 640+16+96+48 = 800, v 480+10+2+33 = 525, both syncs active low
    localparam HV = 640, HFP = 16, HS = 96, HT = 800;
    localparam VV = 480, VFP = 10, VS = 2,  VT = 525;
    localparam X0 = 48,  X1 = 336, Y0 = 80;      // panel origins (each 256x256)

    reg ce = 1'b0;
    reg [9:0] h, v;
    always @(posedge clk) begin
        ce <= ~ce;
        if (rst) begin h <= 0; v <= 0; end
        else if (ce) begin
            if (h == HT-1) begin h <= 0; v <= (v == VT-1) ? 10'd0 : v + 1'b1; end
            else h <= h + 1'b1;
        end
    end

    // stage A: region decode + memory address
    wire in_img = (h >= X0) && (h < X0 + 256) && (v >= Y0) && (v < Y0 + 256);
    wire in_spk = (h >= X1) && (h < X1 + 256) && (v >= Y0) && (v < Y0 + 256);
    wire [9:0] hx_i = h - X0, hx_s = h - X1, vy = v - Y0;
    wire frame_i = (h == X0-1 || h == X0+256 ) && (v >= Y0-1 && v <= Y0+256) ||
                   (v == Y0-1 || v == Y0+256 ) && (h >= X0-1 && h <= X0+256);
    wire frame_s = (h == X1-1 || h == X1+256 ) && (v >= Y0-1 && v <= Y0+256) ||
                   (v == Y0-1 || v == Y0+256 ) && (h >= X1-1 && h <= X1+256);
    wire [9:0] len_on  = (th_on  > 511) ? 10'd511 : th_on[9:0];
    wire [9:0] len_off = (th_off > 511) ? 10'd511 : th_off[9:0];
    wire bar_on  = (v >= 372) && (v < 388) && (h >= X0) && (h < X0 + len_on);
    wire bar_off = (v >= 396) && (v < 412) && (h >= X0) && (h < X0 + len_off);
    wire bar_bg  = ((v >= 372 && v < 388) || (v >= 396 && v < 412)) && (h >= X0) && (h < X0 + 512);
    wire mode_box = (v >= 430) && (v < 446) && (h >= X0) && (h < X0 + 16);
    wire active = (h < HV) && (v < VV);

    reg a_img, a_spk, a_fr, a_bon, a_boff, a_bbg, a_mode, a_act, a_hs, a_vs;
    reg b_img, b_spk, b_fr, b_bon, b_boff, b_bbg, b_mode, b_act, b_hs, b_vs;
    always @(posedge clk) if (ce) begin
        img_addr <= {vy[7:1], hx_i[7:1]};
        spk_addr <= {vy[7:1], hx_s[7:1]};
        a_img <= in_img; a_spk <= in_spk; a_fr <= frame_i | frame_s;
        a_bon <= bar_on; a_boff <= bar_off; a_bbg <= bar_bg; a_mode <= mode_box;
        a_act <= active;
        a_hs  <= ~((h >= HV + HFP) && (h < HV + HFP + HS));
        a_vs  <= ~((v >= VV + VFP) && (v < VV + VFP + VS));
        // stage B: memory data is valid now
        b_img <= a_img; b_spk <= a_spk; b_fr <= a_fr; b_bon <= a_bon; b_boff <= a_boff;
        b_bbg <= a_bbg; b_mode <= a_mode; b_act <= a_act; b_hs <= a_hs; b_vs <= a_vs;
    end

    reg [3:0] img_q; reg [1:0] spk_q;
    always @(posedge clk) if (ce) begin img_q <= img_data; spk_q <= spk_data; end

    always @(posedge clk) if (ce) begin
        hsync <= b_hs; vsync <= b_vs;
        if (!b_act)          {r, g, b} <= 12'h000;
        else if (b_img)      {r, g, b} <= {img_q, img_q, img_q};
        else if (b_spk)      {r, g, b} <= (spk_q == 2'b11) ? 12'hFF0 :
                                          (spk_q == 2'b10) ? 12'h0F0 :
                                          (spk_q == 2'b01) ? 12'hF22 : 12'h111;
        else if (b_fr)       {r, g, b} <= 12'h888;
        else if (b_bon)      {r, g, b} <= 12'h0D0;
        else if (b_boff)     {r, g, b} <= 12'hD22;
        else if (b_bbg)      {r, g, b} <= 12'h222;
        else if (b_mode)     {r, g, b} <= demo_mode ? 12'h48F : 12'hFA0;   // blue = demo, orange = PC
        else                 {r, g, b} <= 12'h000;
    end
endmodule

// ---------------------------------------------------------------------------
// 4-digit 7-segment display: shows a 12-bit value in decimal (0-4095).
// EDGE Artix-7: common anode, digit enables active HIGH, segments active LOW.
// digit[0] is taken as the right-most digit (units).
// ---------------------------------------------------------------------------
module homera_sevenseg (
    input  wire        clk,
    input  wire [11:0] value,
    output reg  [3:0]  digit,
    output reg  [7:0]  seg          // {DP, G, F, E, D, C, B, A}, active low
);
    // binary to BCD (double dabble)
    function [15:0] bcd(input [11:0] bin);
        integer i;
        reg [27:0] s;
        begin
            s = {16'd0, bin};
            for (i = 0; i < 12; i = i + 1) begin
                if (s[15:12] >= 5) s[15:12] = s[15:12] + 3;
                if (s[19:16] >= 5) s[19:16] = s[19:16] + 3;
                if (s[23:20] >= 5) s[23:20] = s[23:20] + 3;
                if (s[27:24] >= 5) s[27:24] = s[27:24] + 3;
                s = s << 1;
            end
            bcd = s[27:12];
        end
    endfunction
    function [6:0] enc(input [3:0] d);          // {G,F,E,D,C,B,A}, 1 = lit
        case (d)
            4'd0: enc = 7'b0111111; 4'd1: enc = 7'b0000110; 4'd2: enc = 7'b1011011;
            4'd3: enc = 7'b1001111; 4'd4: enc = 7'b1100110; 4'd5: enc = 7'b1101101;
            4'd6: enc = 7'b1111101; 4'd7: enc = 7'b0000111; 4'd8: enc = 7'b1111111;
            4'd9: enc = 7'b1101111; default: enc = 7'b1000000;
        endcase
    endfunction
    reg [16:0] div = 0;
    reg [15:0] bcd_r;
    always @(posedge clk) begin
        div <= div + 1'b1;
        if (div == 0) bcd_r <= bcd(value);
        case (div[16:15])
            2'd0: begin digit <= 4'b0001; seg <= {1'b1, ~enc(bcd_r[3:0])};   end
            2'd1: begin digit <= 4'b0010; seg <= {1'b1, ~enc(bcd_r[7:4])};   end
            2'd2: begin digit <= 4'b0100; seg <= {1'b1, ~enc(bcd_r[11:8])};  end
            2'd3: begin digit <= 4'b1000; seg <= {1'b1, ~enc(bcd_r[15:12])}; end
        endcase
    end
endmodule
