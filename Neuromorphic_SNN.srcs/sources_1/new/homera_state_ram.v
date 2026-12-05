`timescale 1ns / 1ps
// ---------------------------------------------------------------------------
// HOMERA - per-pixel state memory {lpq, von, voff}
// Simple dual-port RAM, one write port, one synchronous read port.
// Vivado infers block RAM from this template. Initialised to zero.
// ---------------------------------------------------------------------------
module homera_state_ram #(
    parameter AW = 14,
    parameter DW = 38
)(
    input  wire          clk,
    input  wire          we,
    input  wire [AW-1:0] waddr,
    input  wire [DW-1:0] wdata,
    input  wire [AW-1:0] raddr,
    output reg  [DW-1:0] rdata
);
    (* ram_style = "block" *) reg [DW-1:0] mem [0:(1<<AW)-1];
    integer i;
    initial begin
        for (i = 0; i < (1<<AW); i = i + 1) mem[i] = {DW{1'b0}};
        rdata = {DW{1'b0}};
    end
    always @(posedge clk) begin
        if (we) mem[waddr] <= wdata;
        rdata <= mem[raddr];
    end
endmodule
