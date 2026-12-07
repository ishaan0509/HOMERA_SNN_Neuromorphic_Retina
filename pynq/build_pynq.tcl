# ===========================================================================
# HOMERA on PYNQ-Z2 - build the overlay (homera.bit + homera.hwh)
# ---------------------------------------------------------------------------
# Vivado 2023.2 (other recent versions should work). In the Vivado Tcl Console:
#     source C:/VivadoProjects/Neuromorphic_SNN/pynq/build_pynq.tcl
# or from a command prompt:
#     cd C:\VivadoProjects\Neuromorphic_SNN\pynq
#     vivado -mode batch -source build_pynq.tcl
#
# Block design:  Zynq PS (PYNQ-Z2 preset, FCLK0 = 50 MHz)
#                -> AXI DMA (MM2S 8-bit stream, S2MM 8-bit stream, no SG)
#                -> homera_axis (verified retina core + AXI wrapper)
# Output:        pynq/board/homera.bit and pynq/board/homera.hwh
#                pynq/reports/*.rpt
# Takes about 10-15 minutes.
# ===========================================================================
set here [file normalize [file dirname [info script]]]
set root [file dirname $here]
set src  [file join $root Neuromorphic_SNN.srcs sources_1 new]
set proj [file join $here vivado]
set outd [file join $here board]
set repd [file join $here reports]
file mkdir $outd $repd

# PYNQ-Z2 board files are shipped in pynq/board_files (from AMD's XilinxBoardStore)
set_param board.repoPaths [list [file join $here board_files]]

puts "HOMERA: creating project in $proj"
create_project homera_pynq $proj -part xc7z020clg400-1 -force
set bp [lindex [lsort [get_board_parts -quiet *pynq-z2*]] end]
if {$bp eq ""} {
    error "HOMERA: PYNQ-Z2 board files not found. Check that pynq/board_files/pynq-z2/A.0/board.xml exists."
}
puts "HOMERA: board part $bp"
set_property board_part $bp [current_project]

# RTL: the verified core + the AXI wrapper
foreach f {homera_axis.v homera_top.v homera_window.v homera_neuron.v homera_ctrl.v homera_state_ram.v} {
    add_files -norecurse [file join $src $f]
}
update_compile_order -fileset sources_1

proc ipvlnv {name} {
    set v [lindex [lsort [get_ipdefs -all "xilinx.com:ip:${name}:*"]] end]
    if {$v eq ""} { error "HOMERA: IP $name not found in this Vivado" }
    return $v
}

# ---------------- block design ----------------
create_bd_design homera
set ps [create_bd_cell -type ip -vlnv [ipvlnv processing_system7] ps7]
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" apply_board_preset "1" Master "Disable" Slave "Disable"} $ps
set_property -dict [list \
    CONFIG.PCW_USE_M_AXI_GP0 {1} \
    CONFIG.PCW_USE_S_AXI_HP0 {1} \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {50} ] $ps

set dma [create_bd_cell -type ip -vlnv [ipvlnv axi_dma] axi_dma_0]
set_property -dict [list \
    CONFIG.c_include_sg {0} \
    CONFIG.c_sg_length_width {23} \
    CONFIG.c_m_axis_mm2s_tdata_width {8} \
    CONFIG.c_s_axis_s2mm_tdata_width {8} \
    CONFIG.c_m_axi_mm2s_data_width {32} \
    CONFIG.c_m_axi_s2mm_data_width {32} \
    CONFIG.c_mm2s_burst_size {16} \
    CONFIG.c_s2mm_burst_size {16} ] $dma

set hom [create_bd_cell -type module -reference homera_axis homera_0]

connect_bd_intf_net [get_bd_intf_pins axi_dma_0/M_AXIS_MM2S] [get_bd_intf_pins homera_0/s_axis]
connect_bd_intf_net [get_bd_intf_pins homera_0/m_axis]       [get_bd_intf_pins axi_dma_0/S_AXIS_S2MM]

# AXI4-Lite control (PS master GP0) and memory access (DMA -> HP0)
apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { Clk_master {Auto} Clk_slave {Auto} Clk_xbar {Auto} Master {/ps7/M_AXI_GP0} Slave {/axi_dma_0/S_AXI_LITE} ddr_seg {Auto} intc_ip {New AXI Interconnect} master_apm {0}} [get_bd_intf_pins axi_dma_0/S_AXI_LITE]
apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { Clk_master {Auto} Clk_slave {Auto} Clk_xbar {Auto} Master {/ps7/M_AXI_GP0} Slave {/homera_0/s_axi} ddr_seg {Auto} intc_ip {Auto} master_apm {0}} [get_bd_intf_pins homera_0/s_axi]
apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { Clk_master {Auto} Clk_slave {Auto} Clk_xbar {Auto} Master {/axi_dma_0/M_AXI_MM2S} Slave {/ps7/S_AXI_HP0} ddr_seg {Auto} intc_ip {New AXI Interconnect} master_apm {0}} [get_bd_intf_pins ps7/S_AXI_HP0]
apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { Clk_master {Auto} Clk_slave {Auto} Clk_xbar {Auto} Master {/axi_dma_0/M_AXI_S2MM} Slave {/ps7/S_AXI_HP0} ddr_seg {Auto} intc_ip {Auto} master_apm {0}} [get_bd_intf_pins axi_dma_0/M_AXI_S2MM]

# make sure the retina's clock and reset are connected (automation normally does this)
set fclk [get_bd_pins ps7/FCLK_CLK0]
if {[llength [get_bd_nets -quiet -of_objects [get_bd_pins homera_0/aclk]]] == 0} {
    connect_bd_net $fclk [get_bd_pins homera_0/aclk]
}
if {[llength [get_bd_nets -quiet -of_objects [get_bd_pins homera_0/aresetn]]] == 0} {
    set rst [lindex [get_bd_cells -quiet -filter {VLNV =~ "*proc_sys_reset*"}] 0]
    connect_bd_net [get_bd_pins $rst/peripheral_aresetn] [get_bd_pins homera_0/aresetn]
}

assign_bd_address
validate_bd_design
save_bd_design

# ---------------- wrapper, synthesis, implementation, bitstream ----------------
set bdf [get_files homera.bd]
make_wrapper -files $bdf -top
set wrap [glob -nocomplain [file join $proj homera_pynq.gen sources_1 bd homera hdl homera_wrapper.v] \
                           [file join $proj homera_pynq.srcs sources_1 bd homera hdl homera_wrapper.v]]
add_files -norecurse [lindex $wrap 0]
set_property top homera_wrapper [current_fileset]
update_compile_order -fileset sources_1

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
set st [get_property STATUS [get_runs impl_1]]
puts "HOMERA: implementation status: $st"
if {![string match "*Complete*" $st]} { error "HOMERA: bitstream not generated - see the Messages tab" }

# ---------------- copy the overlay files for PYNQ ----------------
set rundir [get_property DIRECTORY [get_runs impl_1]]
file copy -force [file join $rundir homera_wrapper.bit] [file join $outd homera.bit]
set hwh [glob -nocomplain [file join $proj homera_pynq.gen sources_1 bd homera hw_handoff homera.hwh] \
                          [file join $proj homera_pynq.srcs sources_1 bd homera hw_handoff homera.hwh]]
file copy -force [lindex $hwh 0] [file join $outd homera.hwh]

open_run impl_1
report_utilization    -file [file join $repd pynq_utilization.rpt]
report_timing_summary -file [file join $repd pynq_timing.rpt]
report_power          -file [file join $repd pynq_power.rpt]
puts "=================================================================="
puts "HOMERA PYNQ OVERLAY READY:"
puts "   [file join $outd homera.bit]"
puts "   [file join $outd homera.hwh]"
puts "Reports in $repd"
puts "Next: copy the folder pynq/board to the PYNQ-Z2 (see pynq/README_PYNQ.md)"
puts "=================================================================="
