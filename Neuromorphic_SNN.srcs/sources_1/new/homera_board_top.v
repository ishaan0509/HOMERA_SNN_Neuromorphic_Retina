`timescale 1ns / 1ps
// ===========================================================================
// HOMERA board top - EDGE Artix-7 (xc7a35tftg256-1), 50 MHz clock on N11
// ---------------------------------------------------------------------------
// Two ways to feed the retina (homera_top, 128x128):
//   PC mode   (SW2 = 0): the laptop sends frames over USB-UART; after every frame
//                        the board sends back the ON/OFF spike maps + thresholds.
//   Demo mode (SW2 = 1): the board replays the last uploaded image (or the
//                        built-in cat) at about 30 frames/s with on-chip jitter,
//                        dimming, noise and low contrast set by switches.
// VGA shows the input and the spikes live; the 7-segment shows a threshold.
//
// Switches   SW0 adapt (self-regulation on)     SW1 split ON/OFF thresholds
//            SW2 demo mode                      SW3 7-seg shows th_off (else th_on)
//            SW5:4 demo dimming 100/50/25/12 %  SW7:6 demo noise off/8/16/32
//            SW8 demo low contrast              SW9 demo: freeze jitter (still image)
//            SW15:14 baud 00=115200 01=921600 10=2000000 11=1000000
// Buttons    centre = reset everything          top = clear (re-initialise retina)
// LEDs       0 heartbeat 1 UART RX 2 UART TX 3 demo mode 4 adapt 5 split
//            6 frame toggle 7 host control      15:8 spike-count bar (log scale)
//
// UART protocol (all multi-byte values big-endian)
//   PC -> board  A5 5A 01 ctrl <16384 pixels>   frame (ctrl bit7 = use ctrl bits
//                                               0 adapt,1 split,2 clear instead of switches)
//                A5 5A 02                       reset retina
//                A5 5A 03                       ping
//   board -> PC  5A A5 81 frame ctrl_used th_on(2) th_off(2) n_on(2) n_off(2)
//                <2048 B ON bitmap> <2048 B OFF bitmap> xor   (4110 bytes, PC mode)
//                5A A5 82   image stored (demo mode)   5A A5 83   reset done
//                5A A5 84 'HOMERA' 80 01                pong
//   ctrl_used: bit0 adapt, bit1 split, bit2 clear, bit6 retina was reset before
//              this frame, bit7 host control.  Bitmap bit j of byte k = pixel 8k+j
//              in raster order (x fastest).  xor = XOR of all bytes after 81.
// ===========================================================================
module homera_board_top #(
    parameter CAT_FILE = "C:/VivadoProjects/Neuromorphic_SNN/Neuromorphic_SNN.srcs/sources_1/new/homera_cat128.mem",
    parameter DEMO_PERIOD = 1666667          // clocks between demo frames (30 fps)
)(
    input  wire        clk,
    input  wire [15:0] sw,
    input  wire [4:0]  pb,
    input  wire        usb_uart_rxd,
    output wire        usb_uart_txd,
    output reg  [15:0] led,
    output wire [3:0]  digit,
    output wire [7:0]  Seven_Seg,
    output wire        vga_hsync,
    output wire        vga_vsync,
    output wire [3:0]  vga_r,
    output wire [3:0]  vga_g,
    output wire [3:0]  vga_b
);
    localparam N = 16384;                    // 128 x 128 pixels

    // ---------------- reset, switch and button synchronisers ----------------
    reg [15:0] sw_s1, sw_s;
    reg [4:0]  pb_s1, pb_s, pb_d;
    reg [7:0]  por = 8'd0;
    always @(posedge clk) begin
        sw_s1 <= sw; sw_s <= sw_s1;
        pb_s1 <= pb; pb_s <= pb_s1; pb_d <= pb_s;
        if (por != 8'hFF) por <= por + 1'b1;
    end
    wire rst_sys  = (por != 8'hFF) || pb_s[4];
    wire clr_push = pb_s[0] && !pb_d[0];
    wire demo     = sw_s[2];
    reg  [15:0] div;
    always @(posedge clk)
        case (sw_s[15:14])
            2'b00: div <= 16'd434;   // 115200
            2'b01: div <= 16'd54;    // 921600
            2'b10: div <= 16'd25;    // 2000000
            default: div <= 16'd50;  // 1000000
        endcase

    // ---------------- UART ----------------
    wire [7:0] rx_data; wire rx_valid;
    reg  [7:0] tx_data; reg tx_start; wire tx_busy;
    homera_uart_rx u_rx (.clk(clk), .rst(rst_sys), .div(div), .rx(usb_uart_rxd), .data(rx_data), .valid(rx_valid));
    homera_uart_tx u_tx (.clk(clk), .rst(rst_sys), .div(div), .start(tx_start), .data(tx_data), .busy(tx_busy), .tx(usb_uart_txd));

    // ---------------- retina core ----------------
    reg        core_rst_req;
    reg  [2:0] core_rst_cnt;
    wire       core_rst = rst_sys || (core_rst_cnt != 0);
    reg        r_pv;   reg [7:0] r_pix;
    wire       r_adapt, r_split, r_clear;
    wire spk_valid, spk_on, spk_off, frame_done;
    wire [6:0] spk_x, spk_y;
    wire [11:0] th_on, th_off;
    wire [14:0] n_on_last, n_off_last;
    homera_top #(.W(128), .H(128), .TH_FIX(40), .TH_INIT(40), .R_MIN(300), .R_MAX(900)) u_core (
        .clk(clk), .rst(core_rst), .pix_valid(r_pv), .pix(r_pix),
        .sw_adapt(r_adapt), .sw_split(r_split), .clear(r_clear),
        .spk_valid(spk_valid), .spk_on(spk_on), .spk_off(spk_off), .spk_x(spk_x), .spk_y(spk_y),
        .frame_done(frame_done), .th_on(th_on), .th_off(th_off),
        .n_on_last(n_on_last), .n_off_last(n_off_last));

    reg demo_d;
    always @(posedge clk) begin
        demo_d <= demo;
        if (rst_sys) core_rst_cnt <= 3'd7;
        else if (core_rst_req || (demo != demo_d)) core_rst_cnt <= 3'd7;   // mode change resets the retina
        else if (core_rst_cnt != 0) core_rst_cnt <= core_rst_cnt - 1'b1;
    end

    // ---------------- memories ----------------
    (* ram_style = "block" *) reg [7:0] src_mem [0:N-1];     // image source for demo mode
    (* ram_style = "block" *) reg [3:0] disp_mem[0:N-1];     // what the retina saw (VGA)
    (* ram_style = "block" *) reg [1:0] spkv_mem[0:N-1];     // spikes for VGA
    (* ram_style = "block" *) reg       spkt_on [0:N-1];     // spikes for UART (ON)
    (* ram_style = "block" *) reg       spkt_off[0:N-1];     // spikes for UART (OFF)
    integer i;
    initial begin
        $readmemh(CAT_FILE, src_mem);
        for (i = 0; i < N; i = i + 1) begin
            disp_mem[i] = 4'd0; spkv_mem[i] = 2'd0; spkt_on[i] = 1'b0; spkt_off[i] = 1'b0;
        end
    end

    // ---------------- UART protocol (receive side) ----------------
    localparam P_IDLE = 3'd0, P_H1 = 3'd1, P_CMD = 3'd2, P_CTRL = 3'd3, P_PIX = 3'd4, P_WAIT = 3'd5;
    reg [2:0]  ps;
    reg [13:0] pcnt;
    reg [24:0] tmo;
    reg [2:0]  tx_req;           // 0 none, 1 result, 2 stored, 3 reset done, 4 pong
    reg        tx_done_p;
    reg [7:0]  frame_idx;
    reg [11:0] snap_th_on, snap_th_off;
    reg [14:0] snap_n_on, snap_n_off;
    reg [7:0]  snap_ctrl;
    reg        pend_frame;       // PC frame fed, waiting for frame_done

    // ---------------- input frame bookkeeping ----------------
    reg [13:0] in_cnt;
    reg [7:0]  ctrl_used, hc;
    reg        host_frame, rst_seen, clr_req;
    wire       use_host = host_frame && hc[7] && !demo;
    assign r_adapt = use_host ? hc[0] : sw_s[0];
    assign r_split = use_host ? hc[1] : sw_s[1];
    assign r_clear = (use_host && hc[2]) || clr_req;

    wire src_we = rx_valid && (ps == P_PIX) && !tmo[24] && !rst_sys;   // store the upload
    always @(posedge clk) if (src_we) src_mem[pcnt] <= rx_data;
    always @(posedge clk) begin
        if (r_pv) disp_mem[in_cnt] <= r_pix[7:4];
        if (spk_valid) begin
            spkv_mem[{spk_y, spk_x}] <= {spk_on, spk_off};
            spkt_on [{spk_y, spk_x}] <= spk_on;
            spkt_off[{spk_y, spk_x}] <= spk_off;
        end
    end

    // ---------------- demo-mode stimulus generator ----------------
    reg [20:0] gtimer;
    reg        grun, g_v1, g_v2;
    reg [6:0]  gx, gy;
    reg [1:0]  gdx, gdy;
    reg [2:0]  gj;
    reg [13:0] src_raddr;
    reg [7:0]  src_q;
    reg [15:0] lfsr = 16'hACE1;
    reg [1:0]  g_dim, g_noise; reg g_lowc;
    always @(posedge clk) lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
    always @(posedge clk) src_q <= src_mem[src_raddr];

    wire [7:0] cxp = (gx + gdx > 127) ? 8'd127 : gx + gdx;
    wire [7:0] cyp = (gy + gdy > 127) ? 8'd127 : gy + gdy;
    // pixel transform: low contrast -> dimming -> noise -> clamp
    wire [7:0]  p_c  = g_lowc ? (src_q >> 2) + 8'd96 : src_q;
    wire [7:0]  p_d  = p_c >> g_dim;
    wire signed [7:0] nz = (g_noise == 2'd1) ? $signed({4'b0, lfsr[3:0]}) - 8'sd8  :
                           (g_noise == 2'd2) ? $signed({3'b0, lfsr[4:0]}) - 8'sd16 :
                           (g_noise == 2'd3) ? $signed({2'b0, lfsr[5:0]}) - 8'sd32 : 8'sd0;
    wire signed [9:0] p_n = $signed({2'b0, p_d}) + nz;
    wire [7:0] p_out = (p_n < 0) ? 8'd0 : (p_n > 255) ? 8'd255 : p_n[7:0];


    always @(posedge clk) begin
        r_pv <= 1'b0;
        core_rst_req <= 1'b0;
        tx_req <= 3'd0;
        if (rst_sys) begin
            ps <= P_IDLE; pcnt <= 0; tmo <= 0; in_cnt <= 0; frame_idx <= 0;
            rst_seen <= 1'b1; clr_req <= 1'b0; host_frame <= 1'b0; hc <= 8'h00;
            grun <= 1'b0; gtimer <= 0; g_v1 <= 1'b0; g_v2 <= 1'b0; gj <= 0; pend_frame <= 1'b0;
            ctrl_used <= 0;
        end else begin
            if (clr_push) clr_req <= 1'b1;

            // ----- retina input: first pixel of a frame latches the switches used -----
            if (r_pv) begin
                if (in_cnt == 0) begin
                    ctrl_used <= {use_host, rst_seen, 3'b000, r_clear, r_split, r_adapt};
                    rst_seen  <= 1'b0;
                    clr_req   <= 1'b0;
                end
                in_cnt <= in_cnt + 1'b1;
            end
            if (core_rst) begin in_cnt <= 0; rst_seen <= 1'b1; frame_idx <= 0; pend_frame <= 1'b0; end

            // ----- frame finished in the core -----
            if (frame_done) begin
                frame_idx  <= frame_idx + 1'b1;
                snap_th_on <= th_on;  snap_th_off <= th_off;
                snap_n_on  <= n_on_last; snap_n_off <= n_off_last;
                snap_ctrl  <= ctrl_used;
                if (pend_frame) begin pend_frame <= 1'b0; tx_req <= 3'd1; end
            end

            // ----- UART packet parser -----
            if (rx_valid) tmo <= 0; else if (ps != P_IDLE && ps != P_WAIT) tmo <= tmo + 1'b1;
            if (tmo[24]) begin                                   // ~0.34 s silence mid-packet
                if (ps == P_PIX && !demo) core_rst_req <= 1'b1;  // drop the half frame
                ps <= P_IDLE; tmo <= 0;
            end else if (rx_valid) case (ps)
                P_IDLE: if (rx_data == 8'hA5) ps <= P_H1;
                P_H1:   ps <= (rx_data == 8'h5A) ? P_CMD : (rx_data == 8'hA5) ? P_H1 : P_IDLE;
                P_CMD:  case (rx_data)
                            8'h01: ps <= P_CTRL;
                            8'h02: begin core_rst_req <= 1'b1; tx_req <= 3'd3; ps <= P_IDLE; end
                            8'h03: begin tx_req <= 3'd4; ps <= P_IDLE; end
                            default: ps <= P_IDLE;
                        endcase
                P_CTRL: begin hc <= rx_data; pcnt <= 0; ps <= P_PIX; host_frame <= 1'b1; end
                P_PIX:  begin
                            if (!demo) begin r_pv <= 1'b1; r_pix <= rx_data; end
                            pcnt <= pcnt + 1'b1;
                            if (pcnt == N-1) begin
                                if (demo) begin tx_req <= 3'd2; ps <= P_IDLE; end
                                else begin pend_frame <= 1'b1; ps <= P_WAIT; end
                            end
                        end
                default: ;
            endcase
            if (ps == P_WAIT && !pend_frame && !tx_req[0]) ps <= P_IDLE;

            // ----- demo generator -----
            if (!demo) begin
                grun <= 1'b0; g_v1 <= 1'b0; g_v2 <= 1'b0; gtimer <= 0;
            end else begin
                host_frame <= 1'b0;
                gtimer <= (gtimer >= DEMO_PERIOD - 1) ? 21'd0 : gtimer + 1'b1;
                if (gtimer == 0 && !grun && !core_rst) begin
                    grun <= 1'b1; gx <= 0; gy <= 0;
                    g_dim <= sw_s[5:4]; g_noise <= sw_s[7:6]; g_lowc <= sw_s[8];
                    if (!sw_s[9]) gj <= (gj == 4) ? 3'd0 : gj + 1'b1;
                    case (sw_s[9] ? 3'd0 : gj)
                        3'd0: begin gdx <= 2'd0; gdy <= 2'd0; end
                        3'd1: begin gdx <= 2'd1; gdy <= 2'd0; end
                        3'd2: begin gdx <= 2'd2; gdy <= 2'd1; end
                        3'd3: begin gdx <= 2'd1; gdy <= 2'd2; end
                        default: begin gdx <= 2'd0; gdy <= 2'd1; end
                    endcase
                end
                g_v1 <= grun;
                g_v2 <= g_v1;
                if (grun) begin
                    src_raddr <= {cyp[6:0], cxp[6:0]};
                    gx <= gx + 1'b1;
                    if (gx == 127) begin
                        gy <= gy + 1'b1;
                        if (gy == 127) grun <= 1'b0;
                    end
                end
                if (g_v2) begin r_pv <= 1'b1; r_pix <= p_out; end
            end
        end
    end

    // ---------------- UART transmit engine ----------------
    localparam T_IDLE = 3'd0, T_PREP = 3'd1, T_GATH = 3'd2, T_SEND = 3'd3, T_WAIT = 3'd4;
    reg [2:0]  ts;
    reg [2:0]  tkind;
    reg [2:0]  tq;               // one pending reply request
    reg [12:0] ti, tlen;
    reg [7:0]  tbyte, xsum;
    reg [3:0]  gi;
    reg [13:0] tr_addr;
    reg        tr_on_q, tr_off_q, t_off_sel;
    always @(posedge clk) begin tr_on_q <= spkt_on[tr_addr]; tr_off_q <= spkt_off[tr_addr]; end

    function [7:0] hdr(input [2:0] k, input [12:0] n);
        begin
            hdr = 8'h00;
            if (n == 0) hdr = 8'h5A;
            else if (n == 1) hdr = 8'hA5;
            else if (n == 2) hdr = (k == 1) ? 8'h81 : (k == 2) ? 8'h82 : (k == 3) ? 8'h83 : 8'h84;
            else if (k == 4) case (n)
                3: hdr = "H"; 4: hdr = "O"; 5: hdr = "M"; 6: hdr = "E"; 7: hdr = "R"; 8: hdr = "A";
                9: hdr = 8'h80; 10: hdr = 8'h01; default: hdr = 8'h00;
            endcase
        end
    endfunction

    always @(posedge clk) begin
        tx_start <= 1'b0;
        if (rst_sys) begin
            ts <= T_IDLE; ti <= 0; tlen <= 0; xsum <= 0; tq <= 0;
        end else begin
          case (ts)
            T_IDLE: if (tq != 0) begin
                        tkind <= tq; ti <= 0; xsum <= 0; tq <= 0;
                        tlen <= (tq == 3'd1) ? 13'd4110 : (tq == 3'd4) ? 13'd11 : 13'd3;
                        ts <= T_PREP;
                    end
            T_PREP: begin
                        if (tkind == 3'd1 && ti >= 13 && ti < 4109) begin
                            t_off_sel <= (ti >= 2061);
                            tr_addr <= (ti >= 2061) ? {ti - 13'd2061, 3'b000} : {ti - 13'd13, 3'b000};
                            gi <= 0; ts <= T_GATH;
                        end else begin
                            if (tkind == 3'd1)
                                case (ti)
                                    0: tbyte <= 8'h5A;  1: tbyte <= 8'hA5;  2: tbyte <= 8'h81;
                                    3: tbyte <= frame_idx - 1'b1;  4: tbyte <= snap_ctrl;
                                    5: tbyte <= {4'd0, snap_th_on[11:8]};   6: tbyte <= snap_th_on[7:0];
                                    7: tbyte <= {4'd0, snap_th_off[11:8]};  8: tbyte <= snap_th_off[7:0];
                                    9: tbyte <= {1'b0, snap_n_on[14:8]};    10: tbyte <= snap_n_on[7:0];
                                    11: tbyte <= {1'b0, snap_n_off[14:8]};  12: tbyte <= snap_n_off[7:0];
                                    default: tbyte <= xsum;                 // 4109: checksum
                                endcase
                            else tbyte <= hdr(tkind, ti);
                            ts <= T_SEND;
                        end
                    end
            T_GATH: begin                                // read 8 spike bits, LSB = first pixel
                        if (gi != 0) tbyte <= {(t_off_sel ? tr_off_q : tr_on_q), tbyte[7:1]};
                        tr_addr <= tr_addr + 1'b1;               // 1-cycle read latency
                        if (gi == 8) ts <= T_SEND; else gi <= gi + 1'b1;
                    end
            T_SEND: if (!tx_busy) begin
                        tx_data <= tbyte; tx_start <= 1'b1;
                        if (tkind == 3'd1 && ti >= 3 && ti < 4109) xsum <= xsum ^ tbyte;
                        ts <= T_WAIT;
                    end
            T_WAIT: if (!tx_busy && !tx_start) begin
                        if (ti == tlen - 1) ts <= T_IDLE;
                        else begin ti <= ti + 1'b1; ts <= T_PREP; end
                    end
            default: ts <= T_IDLE;
          endcase
          if (tx_req != 0) tq <= tx_req;
        end
    end

    // ---------------- VGA ----------------
    wire [13:0] v_img_addr, v_spk_addr;
    reg  [3:0]  v_img_q;
    reg  [1:0]  v_spk_q;
    always @(posedge clk) begin v_img_q <= disp_mem[v_img_addr]; v_spk_q <= spkv_mem[v_spk_addr]; end
    homera_vga u_vga (.clk(clk), .rst(rst_sys), .img_addr(v_img_addr), .img_data(v_img_q),
        .spk_addr(v_spk_addr), .spk_data(v_spk_q), .th_on(th_on), .th_off(th_off), .demo_mode(demo),
        .hsync(vga_hsync), .vsync(vga_vsync), .r(vga_r), .g(vga_g), .b(vga_b));

    // ---------------- 7-segment and LEDs ----------------
    homera_sevenseg u_seg (.clk(clk), .value(sw_s[3] ? th_off : th_on), .digit(digit), .seg(Seven_Seg));

    reg [25:0] hb;
    reg [21:0] rx_led, tx_led;
    reg        fr_tog;
    wire [15:0] ntot = n_on_last + n_off_last;
    reg  [3:0]  lvl;
    integer k;
    always @(*) begin
        lvl = 0;
        for (k = 0; k < 16; k = k + 1) if (ntot[k]) lvl = k + 1;
    end
    always @(posedge clk) begin
        hb <= hb + 1'b1;
        rx_led <= rx_valid ? 22'h3FFFFF : (rx_led != 0 ? rx_led - 1'b1 : 22'd0);
        tx_led <= tx_start ? 22'h3FFFFF : (tx_led != 0 ? tx_led - 1'b1 : 22'd0);
        if (frame_done) fr_tog <= ~fr_tog;
        led[0] <= hb[25];
        led[1] <= rx_led != 0;
        led[2] <= tx_led != 0;
        led[3] <= demo;
        led[4] <= r_adapt;
        led[5] <= r_split;
        led[6] <= fr_tog;
        led[7] <= ctrl_used[7];
        for (k = 0; k < 8; k = k + 1) led[8 + k] <= (lvl > 2 * k + 1);
    end
endmodule
