# ---------------------------------------------------------------------------
# HOMERA - program the EDGE Artix-7 over USB-JTAG (board plugged in, powered on).
#   source C:/VivadoProjects/Neuromorphic_SNN/scripts/program_board.tcl
# This loads the FPGA (lost at power-off). See the guide for flash programming.
# ---------------------------------------------------------------------------
set proj_dir [get_property DIRECTORY [current_project]]
set bit [file join $proj_dir Neuromorphic_SNN.runs impl_1 homera_board_top.bit]
open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target
set dev [lindex [get_hw_devices xc7a35t*] 0]
current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
refresh_hw_device $dev
puts "HOMERA: FPGA programmed with $bit"
