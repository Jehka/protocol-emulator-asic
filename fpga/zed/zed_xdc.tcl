## ZedBoard. Clocks come from the PS, whose IP constrains them.
## JA is the chip, JB is miniNOC's end of the link. Wire JA1-JB1, JA2-JB2, JA3-JB3, JA4-JB4,
## JA7-JB7, JA8-JB8, JA9-JB9, JA10-JB10. Leave the 3V3 pins (6, 12) unconnected; it is one
## board, so ground is already shared.
set ja {Y11 AA11 Y10 AA9 AB11 AB10 AB9 AA8}
set jb {W12 W11 V10 W8 V12 W10 V9 V8}
for {set i 0} {$i < 8} {incr i} {
  set pull [expr {$i == 0 ? "PULLUP" : "PULLDOWN"}]
  set_property -dict [list PACKAGE_PIN [lindex $ja $i] IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW PULLTYPE $pull] [get_ports "ja[$i]"]
  set_property -dict [list PACKAGE_PIN [lindex $jb $i] IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW PULLTYPE $pull] [get_ports "jb[$i]"]
}
## Bank 35 follows the VADJ jumper J18: LVCMOS18 as in miniNOC, LVCMOS25 if J18 is at 2.5 V.
set_property -dict {PACKAGE_PIN F22 IOSTANDARD LVCMOS18} [get_ports sw0]
set led {T22 T21 U22 U21 V22 W22 U19 U14}
for {set i 0} {$i < 8} {incr i} {
  set_property -dict [list PACKAGE_PIN [lindex $led $i] IOSTANDARD LVCMOS33] [get_ports "led[$i]"]
}
## Every crossing goes through two-flop synchronisers, on the link and at the host port.
## Those in the chip and in flit_link are marked here, so the chip's RTL stays as taped out.
set sync {}
foreach c [get_cells -quiet -hierarchical -filter {IS_SEQUENTIAL}] {
  if {[regexp {/(pin_m|pin_s|rst_q|csn_q|mosi_q|d_q)_reg\[\d\]$} $c] ||
      [regexp {/(sck_q|frm_q|ck_q|ack_q)_reg\[[01]\]$} $c]} { lappend sync $c }
}
puts "SYNCHRONISER FLOPS MARKED: [llength $sync]"
if {[llength $sync]} { set_property ASYNC_REG TRUE $sync }
set_clock_groups -asynchronous -group [get_clocks clk_fpga_0] -group [get_clocks clk_fpga_1]
set_false_path -from [get_ports {sw0 ja[*] jb[*]}]
set_false_path -to   [get_ports {led[*] ja[*] jb[*]}]
