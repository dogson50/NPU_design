# 进入 xsim GUI 后自动执行：
# 1) 只显示被测模块 npu_core_tile_4x4 的输入/输出端口
# 2) 自动运行到仿真结束

proc add_io_wave {sig} {
    if {[llength [get_objects -quiet $sig]] > 0} {
        log_wave $sig
        add_wave $sig
    } else {
        puts "WARNING: wave signal not found -> $sig"
    }
}

# 清空已有波形，避免重复
set cur_waves [get_waves -quiet *]
if {[llength $cur_waves] > 0} {
    delete_wave $cur_waves
}

# npu_core_tile_4x4 端口（默认只看 IO）
set io_list [list \
    /tb_npu_core_tile_4x4/dut/clk \
    /tb_npu_core_tile_4x4/dut/resetn \
    /tb_npu_core_tile_4x4/dut/clear_acc_i \
    /tb_npu_core_tile_4x4/dut/in_valid_i \
    /tb_npu_core_tile_4x4/dut/a_west_i \
    /tb_npu_core_tile_4x4/dut/b_north_i \
    /tb_npu_core_tile_4x4/dut/out_valid_o \
    /tb_npu_core_tile_4x4/dut/c_mat_o \
    /tb_npu_core_tile_4x4/dut/dbg_pe_valid_o \
]

foreach s $io_list {
    add_io_wave $s
}

run all
