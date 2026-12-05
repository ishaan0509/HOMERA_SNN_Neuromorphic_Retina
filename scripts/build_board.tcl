# ---------------------------------------------------------------------------
# HOMERA - build the EDGE Artix-7 bitstream (project must be open).
#   source C:/VivadoProjects/Neuromorphic_SNN/scripts/build_board.tcl
# Adds the board files, makes homera_board_top the top, uses homera_board.xdc,
# runs synthesis + implementation + bitstream, and writes reports/board_*.rpt.
# Result: Neuromorphic_SNN.runs/impl_1/homera_board_top.bit
# ---------------------------------------------------------------------------
set proj_dir [get_property DIRECTORY [current_project]]
set src [file join $proj_dir Neuromorphic_SNN.srcs sources_1 new]
set sim [file join $proj_dir Neuromorphic_SNN.srcs sim_1 new]
set con [file join $proj_dir Neuromorphic_SNN.srcs constrs_1 new]

foreach f [concat [glob -nocomplain [file join $src homera_*.v]] [list [file join $src homera_cat128.mem]]] {
    if {[file exists $f] && [llength [get_files -quiet $f]] == 0} { add_files -norecurse -fileset sources_1 $f }
}
foreach f [glob -nocomplain [file join $sim tb_homera_board.v]] {
    if {[llength [get_files -quiet $f]] == 0} { add_files -norecurse -fileset sim_1 $f }
}
set bx [file join $con homera_board.xdc]
if {[llength [get_files -quiet $bx]] == 0} { add_files -norecurse -fileset constrs_1 $bx }
# the core-only timing file is for the reports, not for the board build
set tx [get_files -quiet [file join $con homera_timing.xdc]]
if {[llength $tx]} { set_property is_enabled false $tx }
set_property is_enabled true [get_files $bx]
set_property target_constrs_file $bx [get_filesets constrs_1]

set_property top homera_board_top [get_filesets sources_1]
update_compile_order -fileset sources_1

reset_run synth_1
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
open_run impl_1
file mkdir [file join $proj_dir reports]
report_utilization    -file [file join $proj_dir reports board_utilization.rpt]
report_timing_summary -file [file join $proj_dir reports board_timing.rpt]
report_drc            -file [file join $proj_dir reports board_drc.rpt]
puts "HOMERA BOARD BUILD DONE: [get_property STATUS [get_runs impl_1]]"
puts "Bitstream: [file join $proj_dir Neuromorphic_SNN.runs impl_1 homera_board_top.bit]"
