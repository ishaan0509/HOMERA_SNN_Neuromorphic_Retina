    ## HOMERA timing constraint - EDGE Artix-7 board clock is 50 MHz (pin N11)
create_clock -period 20.000 -name clk [get_ports clk]
## Pin locations are NOT set yet: this is enough for synthesis/implementation
## reports. Board pins (UART, VGA, switches) come in the board stage.
