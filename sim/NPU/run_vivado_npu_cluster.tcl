# 用法:
# 1) Batch:
#    vivado -mode batch -source picorv32-main/picorv32-main/sim/NPU/run_vivado_npu_cluster.tcl
# 2) GUI:
#    vivado -source picorv32-main/picorv32-main/sim/NPU/run_vivado_npu_cluster.tcl -tclargs gui

set script_dir [file dirname [file normalize [info script]]]
set proj_root  [file normalize [file join $script_dir ".." ".."]]
cd $proj_root

proc run_cmd {cmd_list} {
    puts "INFO: exec $cmd_list"
    set rc [catch {exec {*}$cmd_list} out]
    if {[string length $out] > 0} {
        puts $out
    }
    if {$rc != 0} {
        puts "ERROR: command failed -> $cmd_list"
        exit 1
    }
}

set rtl_list [list \
    "HDL_src/NPU_design/npu_mac_lane.v" \
    "HDL_src/NPU_design/npu_pe.v" \
    "HDL_src/NPU_design/npu_pe_ws.v" \
    "HDL_src/NPU_design/npu_core_tile_4x4.v" \
    "HDL_src/NPU_design/npu_core_cluster.v" \
    "sim/NPU/tb_npu_core_cluster.v" \
]

foreach f $rtl_list {
    if {![file exists $f]} {
        puts "ERROR: missing file -> $f"
        exit 1
    }
}

set run_gui 0
if {[llength $argv] > 0} {
    if {[string equal -nocase [lindex $argv 0] "gui"]} {
        set run_gui 1
    }
}

if {[file exists ".sim/xsim_npu_cluster"]} {
    file delete -force ".sim/xsim_npu_cluster"
}
file mkdir ".sim/xsim_npu_cluster"

puts "INFO: xvlog compile..."
run_cmd [concat [list xvlog -sv] $rtl_list]

puts "INFO: xelab..."
run_cmd [list xelab -debug typical -s tb_npu_core_cluster_sim tb_npu_core_cluster]

puts "INFO: xsim run..."
if {$run_gui} {
    run_cmd [list xsim tb_npu_core_cluster_sim -gui -tclbatch sim/NPU/xsim_npu_cluster_gui.tcl]
} else {
    run_cmd [list xsim tb_npu_core_cluster_sim -runall]
}

puts "INFO: done."
