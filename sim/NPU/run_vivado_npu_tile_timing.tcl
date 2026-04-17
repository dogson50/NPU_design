# Usage:
#   vivado -mode batch -source picorv32-main/picorv32-main/sim/NPU/run_vivado_npu_tile_timing.tcl
#
# Purpose:
#   Out-of-context implementation timing check for npu_core_tile_4x4.
#   Reports timing/utilization and prints estimated Fmax.

set script_dir [file dirname [file normalize [info script]]]
set proj_root  [file normalize [file join $script_dir ".." ".."]]
cd $proj_root

set part_name "xa7a12tcpg238-2I"
set clk_period_ns 3.333

set out_dir ".sim/npu_tile_timing"
if {[file exists $out_dir]} {
    file delete -force $out_dir
}
file mkdir $out_dir

read_verilog "HDL_src/NPU_design/npu_mac_lane.v"
read_verilog "HDL_src/NPU_design/npu_pe.v"
read_verilog "HDL_src/NPU_design/npu_core_tile_4x4.v"

synth_design -top npu_core_tile_4x4 -part $part_name -mode out_of_context

create_clock -name clk -period $clk_period_ns [get_ports clk]

opt_design
place_design
phys_opt_design
route_design

report_timing_summary -delay_type max -max_paths 20 -file "$out_dir/timing_summary.rpt"
report_utilization -file "$out_dir/utilization.rpt"

set worst_path [get_timing_paths -setup -max_paths 1]
set wns [get_property SLACK $worst_path]

set tns 0.0
set failing_paths [get_timing_paths -setup -slack_lesser_than 0 -max_paths 100000]
foreach p $failing_paths {
    set tns [expr {$tns + [get_property SLACK $p]}]
}
set est_period [expr {$clk_period_ns - $wns}]

if {$est_period <= 0.0} {
    set est_fmax_mhz "INF"
} else {
    set est_fmax_mhz [expr {1000.0 / $est_period}]
}

puts "================ NPU TILE TIMING RESULT ================"
puts "Part: $part_name"
puts "Target clock period (ns): $clk_period_ns"
puts "WNS (ns): $wns"
puts "TNS (ns): $tns"
puts "Estimated critical period (ns): $est_period"
puts "Estimated Fmax (MHz): $est_fmax_mhz"
puts "Reports:"
puts "  $out_dir/timing_summary.rpt"
puts "  $out_dir/utilization.rpt"
puts "========================================================="

exit
