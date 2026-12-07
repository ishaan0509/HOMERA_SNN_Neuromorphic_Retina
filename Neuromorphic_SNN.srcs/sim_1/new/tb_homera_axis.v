`timescale 1ns / 1ps
// ---------------------------------------------------------------------------
// HOMERA AXI wrapper test: the 40-frame t128 golden video goes in through
// AXI-Stream with random gaps, the spikes come out through AXI-Stream with
// random back-pressure (tready low), and thresholds/counts are read over
// AXI4-Lite after every frame.  Output file: <DIR>rtl_out_axis.txt in the
// same format as expected.txt.  Then:  py check.py t128 rtl_out_axis.txt
// ---------------------------------------------------------------------------
module tb_homera_axis #(
    parameter DIR = "C:/VivadoProjects/Neuromorphic_SNN/sim_data/t128/",
    parameter NFR = 40
)();
    localparam W = 128, H = 128;
    reg clk = 0; always #10 clk = ~clk;             // 50 MHz
    reg aresetn = 0;
    reg  [7:0] s_tdata = 0; reg s_tvalid = 0; reg s_tlast = 0; wire s_tready;
    wire [7:0] m_tdata; wire m_tvalid; wire m_tlast; reg m_tready = 0;
    reg  [5:0] awaddr = 0; reg awvalid = 0; wire awready; reg [31:0] wdata = 0; reg wvalid = 0; wire wready;
    wire [1:0] bresp; wire bvalid; reg bready = 0;
    reg  [5:0] araddr = 0; reg arvalid = 0; wire arready; wire [31:0] rdata; wire [1:0] rresp; wire rvalid; reg rready = 0;

    homera_axis dut (.aclk(clk), .aresetn(aresetn),
        .s_axis_tdata(s_tdata), .s_axis_tvalid(s_tvalid), .s_axis_tready(s_tready), .s_axis_tlast(s_tlast),
        .m_axis_tdata(m_tdata), .m_axis_tvalid(m_tvalid), .m_axis_tready(m_tready), .m_axis_tlast(m_tlast),
        .s_axi_awaddr(awaddr), .s_axi_awprot(3'b0), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(4'hF), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arprot(3'b0), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready));

    reg [7:0] img  [0:W*H*NFR-1];
    reg [3:0] ctrl [0:NFR-1];
    integer fo, f, k, lfsr_in = 7, lfsr_out = 99, nout, frame_seen;
    reg [31:0] rd;

    // ---------- AXI4-Lite tasks ----------
    task axil_write(input [5:0] a, input [31:0] d);
        begin
            @(negedge clk); awaddr = a; wdata = d; awvalid = 1; wvalid = 1; bready = 0;
            while (!(awready && wready)) @(negedge clk);
            awvalid = 0; wvalid = 0;
            while (!bvalid) @(negedge clk);
            bready = 1; @(negedge clk); bready = 0;
        end
    endtask
    task axil_read(input [5:0] a, output [31:0] d);
        begin
            @(negedge clk); araddr = a; arvalid = 1; rready = 0;
            while (!arready) @(negedge clk);
            arvalid = 0;
            while (!rvalid) @(negedge clk);
            d = rdata;
            rready = 1; @(negedge clk); rready = 0;
        end
    endtask

    // ---------- output side: random back-pressure, decode spikes ----------
    always @(negedge clk) begin
        lfsr_out = (lfsr_out * 1103515245 + 12345) & 32'h7fffffff;
        m_tready = ((lfsr_out >> 12) & 3) != 0;               // ready 75 % of the time
    end
    always @(posedge clk) begin
        if (aresetn && m_tvalid && m_tready) begin
            if (m_tdata[1:0] != 0)
                $fwrite(fo, "S %0d %0d %0d %0d %0d\n", frame_seen,
                        1 + (nout % (W-2)), 1 + (nout / (W-2)), m_tdata[1], m_tdata[0]);
            nout = nout + 1;
            if (m_tlast) begin
                if (nout != (W-2)*(H-2)) $display("ERROR: frame %0d had %0d outputs", frame_seen, nout);
                nout = 0; frame_seen = frame_seen + 1;
            end
        end
    end

    integer ok_id;
    initial begin
        $readmemh({DIR, "input.hex"}, img);
        $readmemh({DIR, "ctrl.hex"}, ctrl);
        fo = $fopen({DIR, "rtl_out_axis.txt"}, "w");
        $fwrite(fo, "P 128 128 4 2 2 1 40 40 8 4095 300 900 4095 %0d\n", NFR);
        nout = 0; frame_seen = 0;
        repeat (5) @(negedge clk); aresetn = 1;
        axil_read(6'h10, rd); $display("ID = %h (expect 484f4d52)", rd);
        axil_read(6'h18, rd); $display("SIZE = %0d x %0d", rd[15:0], rd[31:16]);
        axil_write(6'h00, 32'h8000_0003);                     // soft reset
        repeat (30) @(negedge clk);
        for (f = 0; f < NFR; f = f + 1) begin
            axil_write(6'h00, {29'd0, ctrl[f][2:0]});         // {clear, split, adapt}
            for (k = 0; k < W*H; k = k + 1) begin
                @(negedge clk);
                lfsr_in = (lfsr_in * 1103515245 + 12345) & 32'h7fffffff;
                while (((lfsr_in >> 9) & 7) == 0) begin          // random input gaps
                    s_tvalid = 0; @(negedge clk);
                    lfsr_in = (lfsr_in * 1103515245 + 12345) & 32'h7fffffff;
                end
                s_tdata = img[f*W*H + k]; s_tvalid = 1; s_tlast = (k == W*H-1);
                @(posedge clk); while (!s_tready) @(posedge clk);
            end
            @(negedge clk); s_tvalid = 0; s_tlast = 0;
            while (frame_seen <= f) @(negedge clk);              // wait for TLAST of this frame
            repeat (4) @(negedge clk);
            axil_read(6'h08, rd);
            axil_read(6'h0C, ok_id);
            $fwrite(fo, "T %0d %0d %0d %0d %0d\n", f, rd[11:0], rd[27:16], ok_id[14:0], ok_id[30:16]);
            if ((f + 1) % 10 == 0) $display("  frame %0d / %0d", f + 1, NFR);
        end
        axil_read(6'h04, rd); $display("FRAMES register = %0d (expect %0d)", rd, NFR);
        $fclose(fo);
        $display("AXI TEST DONE. Run:  py check.py t128 rtl_out_axis.txt");
        $finish;
    end
endmodule
