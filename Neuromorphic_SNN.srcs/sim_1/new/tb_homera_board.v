`timescale 1ns / 1ps
// ---------------------------------------------------------------------------
// Board-level test of homera_board_top (UART protocol + retina + demo + VGA).
// The testbench acts as the PC: 2 Mbaud UART (SW15:14 = 10).
//   1. ping, 2. reset, 3. NFR frames of the t128 golden video (host control),
//   4. demo mode: let the board generate frames, then capture one VGA frame.
// Every byte the board sends goes to board_rx.txt; one VGA frame to vga_frame.txt.
// Then:  python check_board.py   compares the replies with expected.txt.
// Long simulation (about 25 M clocks): use Icarus, or Vivado with patience.
// ---------------------------------------------------------------------------
module tb_homera_board #(
    parameter DIR  = "C:/VivadoProjects/Neuromorphic_SNN/sim_data/t128/",
    parameter NFR  = 3,
    parameter CAT  = "C:/VivadoProjects/Neuromorphic_SNN/Neuromorphic_SNN.srcs/sources_1/new/homera_cat128.mem"
)();
    localparam BIT = 25;                       // clocks per bit at 2 Mbaud
    reg clk = 0;  always #10 clk = ~clk;       // 50 MHz
    reg  [15:0] sw = 16'b10_0000_0000_0000_11; // 2 Mbaud, PC mode, adapt+split
    reg  [4:0]  pb = 0;
    reg         rxd = 1'b1;                    // PC -> board
    wire        txd;                           // board -> PC
    wire [15:0] led; wire [3:0] digit; wire [7:0] seg;
    wire hs, vs; wire [3:0] r, g, b;

    homera_board_top #(.CAT_FILE(CAT), .DEMO_PERIOD(60000)) dut (
        .clk(clk), .sw(sw), .pb(pb), .usb_uart_rxd(rxd), .usb_uart_txd(txd),
        .led(led), .digit(digit), .Seven_Seg(seg),
        .vga_hsync(hs), .vga_vsync(vs), .vga_r(r), .vga_g(g), .vga_b(b));

    reg [7:0] img  [0:16384*40-1];
    reg [3:0] ctrl [0:39];
    integer fo, fv, nrx = 0, f, k;

    task send_byte(input [7:0] d);
        integer j;
        begin
            rxd = 0; repeat (BIT) @(posedge clk);
            for (j = 0; j < 8; j = j + 1) begin rxd = d[j]; repeat (BIT) @(posedge clk); end
            rxd = 1; repeat (BIT) @(posedge clk);
        end
    endtask

    // ---------- PC-side UART receiver ----------
    reg [7:0] rb; integer j2;
    initial begin
        fo = $fopen({DIR, "board_rx.txt"}, "w");
        forever begin
            @(negedge txd);
            repeat (BIT / 2) @(posedge clk);
            for (j2 = 0; j2 < 8; j2 = j2 + 1) begin repeat (BIT) @(posedge clk); rb[j2] = txd; end
            repeat (BIT) @(posedge clk);
            $fwrite(fo, "%02x\n", rb); nrx = nrx + 1;
        end
    end

    task wait_rx(input integer n);       // wait until n bytes received in total
        begin
            while (nrx < n) @(posedge clk);
            repeat (200) @(posedge clk);
        end
    endtask

    integer target, x, y;
    initial begin
        $readmemh({DIR, "input.hex"}, img);
        $readmemh({DIR, "ctrl.hex"}, ctrl);
        repeat (400) @(posedge clk);
        $display("ping");   send_byte(8'hA5); send_byte(8'h5A); send_byte(8'h03); wait_rx(11);
        $display("reset");  send_byte(8'hA5); send_byte(8'h5A); send_byte(8'h02); wait_rx(14);
        target = 14;
        for (f = 0; f < NFR; f = f + 1) begin
            $display("frame %0d", f);
            send_byte(8'hA5); send_byte(8'h5A); send_byte(8'h01); send_byte({4'h8, ctrl[f]});
            for (k = 0; k < 16384; k = k + 1) send_byte(img[f*16384 + k]);
            target = target + 4110;
            wait_rx(target);
        end
        $fclose(fo);
        // ---------- demo mode + one VGA frame ----------
        $display("demo mode");
        sw[2] = 1'b1; sw[5:4] = 2'b00;
        repeat (60000 * 3) @(posedge clk);          // a few demo frames
        @(negedge vs); @(posedge vs);               // start of a new VGA frame
        fv = $fopen({DIR, "vga_frame.txt"}, "w");
        // sample every pixel: 2 clocks per pixel, 800 x 525 per frame
        for (y = 0; y < 525; y = y + 1)
            for (x = 0; x < 800; x = x + 1) begin
                @(posedge clk); @(posedge clk);
                $fwrite(fv, "%h%h%h\n", r, g, b);
            end
        $fclose(fv);
        $display("BOARD TEST DONE: %0d bytes received. Run: python check_board.py", nrx);
        $finish;
    end
endmodule
