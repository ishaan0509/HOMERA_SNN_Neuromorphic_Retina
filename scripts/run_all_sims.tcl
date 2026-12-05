# ---------------------------------------------------------------------------
# HOMERA - run every testbench one after another (project must be open).
#   source C:/VivadoProjects/Neuromorphic_SNN/scripts/run_all_sims.tcl
# Unit tests print ALL PASSED; golden tests write sim_data/<test>/rtl_out.txt,
# then run "python check.py" in the project folder.
# ---------------------------------------------------------------------------
set_property -name {xsim.simulate.runtime} -value {-all} -objects [get_filesets sim_1]
foreach top {tb_homera_neuron tb_homera_ctrl tb_homera_32 tb_homera_128} {
    puts "================ $top ================"
    set_property top $top [get_filesets sim_1]
    update_compile_order -fileset sim_1
    launch_simulation -simset sim_1 -mode behavioral
    close_sim -force
}
set_property top tb_homera_32 [get_filesets sim_1]
puts "All simulations finished. Now run:  python check.py"
