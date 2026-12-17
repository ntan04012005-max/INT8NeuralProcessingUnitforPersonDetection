# make_jtag_sys.tcl -- tao he thong Platform Designer "jtag_sys":
#   JTAG-to-Avalon Master (PC ghi/doc qua cap USB-Blaster) -> Avalon-MM bridge -> xuat ra cong "npu"
#   (noi vao npu_avalon.sv trong de10_npu_top.sv). Xung 25 MHz tu PLL.
# Chay:  qsys-script --script=make_jtag_sys.tcl   roi   qsys-generate jtag_sys.qsys --synthesis=VERILOG
package require -exact qsys 16.1

create_system jtag_sys
set_project_property DEVICE_FAMILY {Cyclone V}
set_project_property DEVICE {5CSXFC6D6F31C6}

add_instance clk_0 clock_source
set_instance_parameter_value clk_0 clockFrequency {25000000.0}
set_instance_parameter_value clk_0 clockFrequencyKnown {1}
set_instance_parameter_value clk_0 resetSynchronousEdges {DEASSERT}

add_instance master_0 altera_jtag_avalon_master

add_instance bridge_0 altera_avalon_mm_bridge
set_instance_parameter_value bridge_0 DATA_WIDTH {32}
set_instance_parameter_value bridge_0 SYMBOL_WIDTH {8}
set_instance_parameter_value bridge_0 ADDRESS_WIDTH {23}
set_instance_parameter_value bridge_0 USE_AUTO_ADDRESS_WIDTH {0}
set_instance_parameter_value bridge_0 ADDRESS_UNITS {SYMBOLS}
set_instance_parameter_value bridge_0 MAX_BURST_SIZE {1}
set_instance_parameter_value bridge_0 MAX_PENDING_RESPONSES {4}
set_instance_parameter_value bridge_0 PIPELINE_COMMAND {1}
set_instance_parameter_value bridge_0 PIPELINE_RESPONSE {1}

add_connection clk_0.clk master_0.clk
add_connection clk_0.clk bridge_0.clk
add_connection clk_0.clk_reset master_0.clk_reset
add_connection clk_0.clk_reset bridge_0.reset
add_connection master_0.master bridge_0.s0
set_connection_parameter_value master_0.master/bridge_0.s0 baseAddress {0x00000000}

add_interface clk clock sink
set_interface_property clk EXPORT_OF clk_0.clk_in
add_interface reset reset sink
set_interface_property reset EXPORT_OF clk_0.clk_in_reset
add_interface npu avalon start
set_interface_property npu EXPORT_OF bridge_0.m0

save_system jtag_sys.qsys
