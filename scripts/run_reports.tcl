# ---------------------------------------------------------------------------
# HOMERA - synthesis + implementation reports for the paper (core only,
# out-of-context, so the numbers do not include I/O pins).
# Run from a Windows command prompt (Vivado bin folder on PATH):
#   cd C:\VivadoProjects\Neuromorphic_SNN
#   vivado -mode batch -source scripts/run_reports.tcl
# Reports appear in reports\  (utilization, timing, power)
# ---------------------------------------------------------------------------
set root [file normalize [file dirname [file dirname [info script]]]]
set src  [file join $root Neuromorphic_SNN.srcs sources_1 new]
set out  [file join $root reports]
file mkdir $out
foreach size {32 128} {
    read_verilog [glob [file join $src homera_*.v]]
    synth_design -top homera_top -part xc7a35tftg256-1 -mode out_of_context \
                 -generic W=$size -generic H=$size
    create_clock -period 20.000 -name clk [get_ports clk]
    opt_design
    place_design
    route_design
    report_utilization    -file [file join $out utilization_${size}.rpt]
    report_timing_summary -file [file join $out timing_${size}.rpt]
    report_power          -file [file join $out power_${size}.rpt]
    puts "HOMERA ${size}x${size}: WNS = [get_property SLACK [get_timing_paths]] ns at 50 MHz"
    close_design
}
puts "Reports written to $out"
