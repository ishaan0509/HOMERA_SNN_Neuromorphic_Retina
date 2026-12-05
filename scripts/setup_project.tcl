# ---------------------------------------------------------------------------
# HOMERA - add all design, simulation and constraint files to the open project.
# In Vivado (project Neuromorphic_SNN open), Tcl Console:
#   source C:/VivadoProjects/Neuromorphic_SNN/scripts/setup_project.tcl
# ---------------------------------------------------------------------------
set proj_dir [get_property DIRECTORY [current_project]]
set src  [file join $proj_dir Neuromorphic_SNN.srcs sources_1 new]
set sim  [file join $proj_dir Neuromorphic_SNN.srcs sim_1 new]
set xdc  [file join $proj_dir Neuromorphic_SNN.srcs constrs_1 new homera_timing.xdc]

# take the placeholder test files out of the project (files stay on disk)
foreach f [get_files -quiet *test_dont_touch*] { remove_files $f }

foreach f [glob -nocomplain [file join $src homera_*.v]] {
    if {[llength [get_files -quiet $f]] == 0} { add_files -norecurse -fileset sources_1 $f }
}
foreach f [glob -nocomplain [file join $sim *homera*.v]] {
    if {[llength [get_files -quiet $f]] == 0} { add_files -norecurse -fileset sim_1 $f }
}
if {[file exists $xdc] && [llength [get_files -quiet $xdc]] == 0} {
    add_files -norecurse -fileset constrs_1 $xdc
}

set_property top homera_top [get_filesets sources_1]
set_property top tb_homera_32 [get_filesets sim_1]
set_property top_lib xil_defaultlib [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {-all} -objects [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
puts "HOMERA: files added. Design top = homera_top, simulation top = tb_homera_32."
puts "Next: Flow Navigator -> Run Simulation -> Run Behavioral Simulation"
