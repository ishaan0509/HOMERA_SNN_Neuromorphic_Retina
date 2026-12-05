`timescale 1ns / 1ps
// ---------------------------------------------------------------------------
// HOMERA golden-comparison testbench (generic; used by tb_homera_32 / _128)
// Reads input.hex (pixels) and ctrl.hex (switches per frame), drives the DUT,
// and writes every spike and every per-frame summary to rtl_out.txt in the same
// format as expected.txt from gen_vectors.py.  check.py then compares them.
// GAPS = 1 inserts pseudo-random idle cycles between pixels and frames, to prove
// the pipeline does not depend on a continuous pixel stream.
// ---------------------------------------------------------------------------
module homera_tb_golden #(
    parameter W = 32, parameter H = 32, parameter NFR = 90,
    parameter F = 4, parameter K = 2, parameter LEAK_ON = 2, parameter LEAK_OFF = 1,
    parameter TH_FIX = 25, parameter TH_INIT = 25, parameter TH_MIN = 8,
    parameter TH_MAX = 4095, parameter R_MIN = 35, parameter R_MAX = 70,
    parameter VMAX = 4095, parameter GAPS = 1,
    parameter IN_FILE   = "input.hex",
    parameter CTRL_FILE = "ctrl.hex",
    parameter OUT_FILE  = "rtl_out.txt"
)();
    reg clk = 1'b0, rst = 1'b1;
    reg pv = 1'b0, a = 1'b0, s = 1'b0, c = 1'b0;
    reg [7:0] pix = 8'd0;
    always #5 clk = ~clk;                       // 100 MHz in simulation

    wire sv, son, soff, fd;
    wire [$clog2(W)-1:0] sx;
    wire [$clog2(H)-1:0] sy;
    wire [11:0] ton, toff;
    wire [$clog2(W*H):0] non, noff;

    homera_top #(.W(W), .H(H), .F(F), .K(K), .LEAK_ON(LEAK_ON), .LEAK_OFF(LEAK_OFF),
        .TH_FIX(TH_FIX), .TH_INIT(TH_INIT), .TH_MIN(TH_MIN), .TH_MAX(TH_MAX),
        .R_MIN(R_MIN), .R_MAX(R_MAX), .VMAX(VMAX)) dut (
        .clk(clk), .rst(rst), .pix_valid(pv), .pix(pix),
        .sw_adapt(a), .sw_split(s), .clear(c),
        .spk_valid(sv), .spk_on(son), .spk_off(soff), .spk_x(sx), .spk_y(sy),
        .frame_done(fd), .th_on(ton), .th_off(toff), .n_on_last(non), .n_off_last(noff));

    reg [7:0] img  [0:W*H*NFR-1];
    reg [3:0] ctrl [0:NFR-1];
    integer fo, f, k, out_fr, lfsr, cyc;

    // ---------------- output monitor ----------------
    always @(negedge clk) begin
        if (!rst && sv && (son || soff))
            $fwrite(fo, "S %0d %0d %0d %0d %0d\n", out_fr, sx, sy, son, soff);
        if (!rst && fd) begin
            $fwrite(fo, "T %0d %0d %0d %0d %0d\n", out_fr, ton, toff, non, noff);
            out_fr = out_fr + 1;
        end
    end

    task idle_random;      // 0-3 idle cycles when GAPS is on
        integer n;
        begin
            if (GAPS) begin
                lfsr = (lfsr * 1103515245 + 12345) & 32'h7fffffff;
                n = (lfsr >> 16) & 3;
                if (((lfsr >> 8) & 7) != 0) n = 0;      // most pixels have no gap
                if (n > 0) begin
                    @(negedge clk);          // let the current pixel be accepted first
                    pv = 1'b0;
                    repeat (n - 1) @(negedge clk);
                end
            end
        end
    endtask

    initial begin
        $readmemh(IN_FILE, img);
        $readmemh(CTRL_FILE, ctrl);
        fo = $fopen(OUT_FILE, "w");
        if (fo == 0) begin $display("ERROR: cannot open %s", OUT_FILE); $finish; end
        $fwrite(fo, "P %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d\n",
                W, H, F, K, LEAK_ON, LEAK_OFF, TH_FIX, TH_INIT, TH_MIN, TH_MAX,
                R_MIN, R_MAX, VMAX, NFR);
        out_fr = 0; lfsr = 1;
        repeat (5) @(negedge clk);
        rst = 1'b0;
        for (f = 0; f < NFR; f = f + 1) begin
            {c, s, a} = ctrl[f][2:0];
            for (k = 0; k < W*H; k = k + 1) begin
                idle_random;
                @(negedge clk);
                pix = img[f*W*H + k];
                pv  = 1'b1;
            end
            @(negedge clk);
            pv = 1'b0;
            if (GAPS) repeat (lfsr & 7) @(negedge clk);   // gap between frames
            if ((f+1) % 10 == 0) $display("  frame %0d / %0d", f + 1, NFR);
        end
        cyc = 0;
        while (out_fr < NFR && cyc < 100) begin @(negedge clk); cyc = cyc + 1; end
        $fclose(fo);
        $display("SIMULATION DONE: %0d frames written to %s", out_fr, OUT_FILE);
        $display("Now run:  python check.py   (in the project folder)");
        $finish;
    end
endmodule
