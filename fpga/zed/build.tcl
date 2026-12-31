# ZedBoard demo: the chip's RTL and a complete miniNOC in one FPGA, driven by the PS.
#
#   vivado -mode batch -source fpga/zed/build.tcl
# or, in the Vivado window: Tools > Run Tcl Script. It finds the repo by itself.
#
# Produces build/zed/zed.xsa. Based on miniNOC's n1_bd.tcl. The chip gets 50 MHz and the
# fabric 66.67 MHz, both from the PS.
cd [file normalize [file join [file dirname [file normalize [info script]]] .. ..]]
puts "REPO: [pwd]"
set outdir build/zed
if {![file exists src/engine.sv]} { error "src/engine.sv not found" }
if {[llength [get_projects -quiet]]} { close_project }
file delete -force $outdir
create_project zed $outdir -part xc7z020clg484-1
# Boards installed from the Vivado Store live in the user's own folder, and batch mode does
# not look there unless the project says so.
set stores {}
foreach v {HOME APPDATA} sub {.Xilinx Xilinx} {
  if {[info exists ::env($v)]} {
    lappend stores {*}[glob -nocomplain -types d \
      [file join [file normalize $::env($v)] $sub Vivado [version -short] xhub board_store xilinx_board_store]]
  }
}
puts "BOARD STORES: $stores"
if {[llength $stores]} { set_property board_part_repo_paths $stores [current_project] }
set bp ""
foreach pat {avnet.com:zedboard:* *:zedboard:*} {
  if {$bp eq ""} { set bp [lindex [lsort -dictionary [get_board_parts -quiet $pat]] end] }
}
if {$bp eq ""} { error "ZedBoard not found in: $stores. Boards seen: [get_board_parts -quiet]" }
puts "BOARD: $bp"
set_property board_part $bp [current_project]

set noc test/noc/mininoc
add_files -norecurse [concat $noc/noc_pkg.sv [glob src/*.sv] \
  [lsearch -all -inline -not [glob $noc/*.sv] */noc_pkg.sv] \
  test/noc/flit_link.sv fpga/zed/zed_core.sv fpga/zed/zed_top.v]
add_files -fileset constrs_1 -norecurse fpga/zed/zed_xdc.tcl
set_property used_in_synthesis false [get_files zed_xdc.tcl]
update_compile_order -fileset sources_1

create_bd_design zed
set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7 ps7]
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
  -config {make_external "FIXED_IO, DDR" apply_board_preset "1" Master "Disable" Slave "Disable"} $ps
set_property -dict [list CONFIG.PCW_USE_M_AXI_GP0 {0} \
  CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {50} \
  CONFIG.PCW_EN_CLK1_PORT {1} CONFIG.PCW_FPGA1_PERIPHERAL_FREQMHZ {66.67} \
  CONFIG.PCW_GPIO_EMIO_GPIO_ENABLE {1} CONFIG.PCW_GPIO_EMIO_GPIO_IO {5}] $ps
set top [create_bd_cell -type module -reference zed_top top]
connect_bd_net [get_bd_pins ps7/FCLK_CLK0] [get_bd_pins top/clk_chip]
connect_bd_net [get_bd_pins ps7/FCLK_CLK1] [get_bd_pins top/clk_noc]
connect_bd_net [get_bd_pins ps7/GPIO_O] [get_bd_pins top/gpio_o]
connect_bd_net [get_bd_pins ps7/GPIO_I] [get_bd_pins top/gpio_i]
create_bd_port -dir I sw0
create_bd_port -dir O -from 7 -to 0 led
create_bd_port -dir IO -from 7 -to 0 ja
create_bd_port -dir IO -from 7 -to 0 jb
foreach p {sw0 led ja jb} { connect_bd_net [get_bd_ports $p] [get_bd_pins top/$p] }
validate_bd_design
save_bd_design
make_wrapper -files [get_files zed.bd] -top
add_files -norecurse [glob $outdir/zed.gen/sources_1/bd/zed/hdl/zed_wrapper.v]
set_property top zed_wrapper [current_fileset]
update_compile_order -fileset sources_1

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "implementation failed" }
open_run impl_1
report_timing_summary -file $outdir/timing.rpt
report_utilization -file $outdir/util.rpt
report_cdc -details -file $outdir/cdc.rpt
puts "SETUP WNS = [get_property SLACK [get_timing_paths -max_paths 1 -setup]] ns"
puts "HOLD  WHS = [get_property SLACK [get_timing_paths -max_paths 1 -hold]] ns"
write_hw_platform -fixed -include_bit -force $outdir/zed.xsa
puts "XSA: $outdir/zed.xsa"
