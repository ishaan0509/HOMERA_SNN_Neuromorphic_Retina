`timescale 1ns / 1ps
// ---------------------------------------------------------------------------
// Unit test: homera_ctrl (homeostatic threshold rule), band [35, 70],
// limits [8, 4095].  Every expected value is worked out in the comment.
// ---------------------------------------------------------------------------
module tb_homera_ctrl;
    reg  [11:0] th;
    reg  [15:0] n;
    wire [11:0] th_next;
    integer errors = 0;
    homera_ctrl #(.VW(12), .CW(16), .TH_MIN(8), .TH_MAX(4095)) dut (
        .th(th), .n(n), .rmin(16'd35), .rmax(16'd70), .th_next(th_next));

    task chk(input [255:0] name, input integer t, input integer nn, input integer e);
        begin
            th = t; n = nn; #1;
            if (th_next !== e) begin
                errors = errors + 1;
                $display("FAIL %0s: th=%0d n=%0d -> %0d, expected %0d", name, t, nn, th_next, e);
            end else $display("ok   %0s: th=%0d n=%0d -> %0d", name, t, nn, th_next);
        end
    endtask

    initial begin
        chk("too many spikes, raise",  40, 100,   46);   // 40 + 5 + 1
        chk("too few spikes, lower",   40,  10,   37);   // 40 - 2 - 1
        chk("inside band, hold",       40,  50,   40);
        chk("n = R_MAX holds",         40,  70,   40);
        chk("n = R_MAX+1 raises",      40,  71,   46);
        chk("n = R_MIN holds",         40,  35,   40);
        chk("n = R_MIN-1 lowers",      40,  34,   37);
        chk("lower small value",       16,   0,   14);   // 16 - 1 - 1
        chk("lower to minimum",         9,   0,    8);   // 9 - 0 - 1
        chk("clamp at minimum",         8,   0,    8);   // 8 - 0 - 1 = 7 -> 8
        chk("clamp at maximum",      4000, 999, 4095);   // 4000+500+1 = 4501 -> 4095
        chk("stay at maximum",       4095, 999, 4095);
        chk("lower from maximum",    4095,   0, 3839);   // 4095 - 255 - 1
        if (errors == 0) $display("tb_homera_ctrl: ALL PASSED");
        else             $display("tb_homera_ctrl: %0d FAILURES", errors);
        $finish;
    end
endmodule
