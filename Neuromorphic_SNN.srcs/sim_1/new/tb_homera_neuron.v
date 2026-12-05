`timescale 1ns / 1ps
// ---------------------------------------------------------------------------
// Unit test: homera_neuron (temporal high-pass + ON/OFF LIF).
// Part 1: hand-calculated cases (worked out on paper, see comments).
// Part 2: 20000 random cases against an independent reference written here.
// Self-checking: prints "ALL PASSED" or each failure.
// ---------------------------------------------------------------------------
module tb_homera_neuron;
    reg               init;
    reg signed [9:0]  dog;
    reg signed [13:0] lpq;
    reg [11:0]        von, voff, th_on, th_off;
    wire signed [13:0] lpq_n, lpq_n8;
    wire [11:0] von_n, voff_n, von_n8, voff_n8;
    wire fon, foff, fon8, foff8;
    integer errors = 0, i;

    // default parameters (F=4, K=2, LEAK_ON=2, LEAK_OFF=1)
    homera_neuron dut (.init(init), .dog(dog), .lpq(lpq), .von(von), .voff(voff),
        .th_on(th_on), .th_off(th_off), .lpq_n(lpq_n), .von_n(von_n), .voff_n(voff_n),
        .fire_on(fon), .fire_off(foff));
    // slow leak, so the membrane can reach the 12-bit saturation limit
    homera_neuron #(.LEAK_ON(8), .LEAK_OFF(8)) dut8 (.init(init), .dog(dog), .lpq(lpq),
        .von(von), .voff(voff), .th_on(th_on), .th_off(th_off), .lpq_n(lpq_n8),
        .von_n(von_n8), .voff_n(voff_n8), .fire_on(fon8), .fire_off(foff8));

    task check_case(input [255:0] name, input integer e_lpq, input integer e_von,
                input integer e_voff, input integer e_fon, input integer e_foff);
        begin
            #1;
            if (lpq_n !== e_lpq || von_n !== e_von || voff_n !== e_voff ||
                fon !== e_fon || foff !== e_foff) begin
                errors = errors + 1;
                $display("FAIL %0s: got lpq=%0d von=%0d voff=%0d fon=%0d foff=%0d, expected %0d %0d %0d %0d %0d",
                         name, lpq_n, von_n, voff_n, fon, foff, e_lpq, e_von, e_voff, e_fon, e_foff);
            end else $display("ok   %0s", name);
        end
    endtask

    // ---------- independent reference (plain integer arithmetic) ----------
    function integer floordiv(input integer a, input integer b);   // floor(a / b), b > 0
        floordiv = (a >= 0) ? a / b : -((-a + b - 1) / b);
    endfunction
    integer hpq, lpn, hp, ion, ioff, son, soff, rlpq, rvon, rvoff, rfon, rfoff;
    task reference;
        begin
            hpq  = dog * 16 - lpq;
            lpn  = lpq + floordiv(hpq, 4);
            hp   = floordiv(hpq, 16);
            ion  = (hp > 0) ? hp : 0;
            ioff = (hp < 0) ? -hp : 0;
            son  = von  - von / 4  + ion;   if (son  > 4095) son  = 4095;
            soff = voff - voff / 2 + ioff;  if (soff > 4095) soff = 4095;
            rfon  = !init && (son  >= th_on);
            rfoff = !init && (soff >= th_off);
            rlpq  = init ? dog * 16 : lpn;
            rvon  = (init || rfon)  ? 0 : son;
            rvoff = (init || rfoff) ? 0 : soff;
        end
    endtask

    initial begin
        $display("--- hand-calculated cases ---");
        // init frame: lpq = dog*16, membranes cleared, no spikes
        init=1; dog=-5; lpq=777; von=300; voff=300; th_on=10; th_off=10;
        check_case("init frame", -80, 0, 0, 0, 0);
        // dog=10, lpq=0: hpq=160, lpq'=0+40=40, hp=10 -> v_on=10 >= 10 -> spike, reset
        init=0; dog=10; lpq=0; von=0; voff=0; th_on=10; th_off=10;
        check_case("ON spike at threshold", 40, 0, 0, 1, 0);
        // one below threshold: no spike, membrane keeps 10
        th_on=11;
        check_case("ON just below threshold", 40, 10, 0, 0, 0);
        // dog=-10: hp=-10 -> v_off = 100 - 50 + 10 = 60 < 200
        dog=-10; lpq=0; von=0; voff=100; th_on=10; th_off=200;
        check_case("OFF integrate with leak", -40, 0, 60, 0, 0);
        // ON leak: v_on = 100 - 25 + 0 = 75 (dog=0, lpq=0 -> no input)
        dog=0; lpq=0; von=100; voff=0; th_on=200;
        check_case("ON leak only", 0, 75, 0, 0, 0);
        // floor rounding of negatives: lpq=1, dog=0 -> hpq=-1, -1>>>2=-1 -> lpq'=0, hp=-1
        dog=0; lpq=1; von=0; voff=0; th_off=1;
        check_case("floor shift (OFF spike of 1)", 0, 0, 0, 0, 1);
        // lpq=-1, dog=0 -> hpq=1, 1>>>2=0 -> lpq'=-1, hp=0
        dog=0; lpq=-1; th_off=200;
        check_case("floor shift positive", -1, 0, 0, 0, 0);
        // largest positive step: dog=255, lpq=-4080 -> hpq=8160, lpq'=-2040, hp=510
        dog=255; lpq=-4080; von=0; voff=0; th_on=4095;
        check_case("max positive change", -2040, 510, 0, 0, 0);
        // largest negative step: dog=-255, lpq=4080 -> hp=-510
        dog=-255; lpq=4080; th_off=4095;
        check_case("max negative change", 2040, 0, 510, 0, 0);
        // saturation (LEAK=8): v = 4095 - 15 + 510 = 4590 -> clipped to 4095
        dog=255; lpq=-4080; von=4095; voff=0; th_on=4095;
        #1;
        if (von_n8 !== 12'd0 || fon8 !== 1'b1) begin
            errors = errors + 1; $display("FAIL saturation: von=%0d fire=%0d", von_n8, fon8);
        end else $display("ok   saturation to 4095 fires at th=4095");
        th_on=4095; von=4000; dog=0; lpq=0;
        #1;
        if (von_n8 !== 12'd3985 || fon8 !== 1'b0) begin
            errors = errors + 1; $display("FAIL leak-8: von=%0d", von_n8);
        end else $display("ok   slow leak 4000 -> 3985");

        $display("--- 20000 random cases vs reference ---");
        for (i = 0; i < 20000; i = i + 1) begin
            init   = ($random % 16) == 0;
            dog    = $random % 256;
            lpq    = $random % 4081;
            von    = {$random} % 4096;  voff = {$random} % 4096;
            th_on  = 8 + {$random} % 600; th_off = 8 + {$random} % 600;
            #1; reference;
            if (lpq_n !== rlpq || von_n !== rvon || voff_n !== rvoff || fon !== rfon || foff !== rfoff) begin
                errors = errors + 1;
                if (errors < 10) $display("FAIL random %0d: dog=%0d lpq=%0d von=%0d voff=%0d", i, dog, lpq, von, voff);
            end
        end
        if (errors == 0) $display("tb_homera_neuron: ALL PASSED");
        else             $display("tb_homera_neuron: %0d FAILURES", errors);
        $finish;
    end
endmodule
