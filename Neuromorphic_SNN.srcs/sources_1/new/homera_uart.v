`timescale 1ns / 1ps
// ---------------------------------------------------------------------------
// HOMERA board - UART receiver and transmitter (8N1), run-time baud divisor.
// div = clock cycles per bit (50 MHz: 434 = 115200, 54 = 921600, 25 = 2 Mbaud)
// ---------------------------------------------------------------------------
module homera_uart_rx (
    input  wire        clk,
    input  wire        rst,
    input  wire [15:0] div,
    input  wire        rx,
    output reg  [7:0]  data,
    output reg         valid
);
    reg [2:0]  sync = 3'b111;               // 2-FF synchroniser + previous value
    reg [15:0] cnt;
    reg [3:0]  bitn;
    reg [7:0]  sh;
    reg [1:0]  st;
    localparam IDLE = 2'd0, START = 2'd1, DATA = 2'd2, STOP = 2'd3;
    wire r = sync[1];

    always @(posedge clk) begin
        sync  <= {sync[1:0], rx};
        valid <= 1'b0;
        if (rst) begin
            st <= IDLE; cnt <= 0; bitn <= 0;
        end else case (st)
            IDLE:  if (!r) begin st <= START; cnt <= {1'b0, div[15:1]}; end
            START: if (cnt == 0) begin
                       if (!r) begin st <= DATA; cnt <= div - 1'b1; bitn <= 0; end
                       else    st <= IDLE;                     // glitch, not a start bit
                   end else cnt <= cnt - 1'b1;
            DATA:  if (cnt == 0) begin
                       sh  <= {r, sh[7:1]};                    // LSB first
                       cnt <= div - 1'b1;
                       if (bitn == 7) st <= STOP; else bitn <= bitn + 1'b1;
                   end else cnt <= cnt - 1'b1;
            STOP:  if (cnt == 0) begin
                       st <= IDLE;
                       if (r) begin data <= sh; valid <= 1'b1; end   // good stop bit
                   end else cnt <= cnt - 1'b1;
        endcase
    end
endmodule

module homera_uart_tx (
    input  wire        clk,
    input  wire        rst,
    input  wire [15:0] div,
    input  wire        start,
    input  wire [7:0]  data,
    output wire        busy,
    output reg         tx
);
    reg [15:0] cnt;
    reg [3:0]  bitn;
    reg [9:0]  sh;
    reg        act;
    assign busy = act | start;
    always @(posedge clk) begin
        if (rst) begin
            act <= 1'b0; tx <= 1'b1; cnt <= 0; bitn <= 0;
        end else if (!act) begin
            tx <= 1'b1;
            if (start) begin
                sh <= {1'b1, data, 1'b0};          // stop, data (LSB first), start
                act <= 1'b1; cnt <= 0; bitn <= 0;
            end
        end else begin
            if (cnt == 0) begin
                tx  <= sh[0];
                sh  <= {1'b1, sh[9:1]};
                cnt <= div - 1'b1;
                if (bitn == 10) begin act <= 1'b0; tx <= 1'b1; end
                bitn <= bitn + 1'b1;
            end else cnt <= cnt - 1'b1;
        end
    end
endmodule
