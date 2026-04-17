# Default waveform set for tb_npu_top.

log_wave -r /tb_npu_top/clk
log_wave -r /tb_npu_top/resetn

# AXI-Lite
log_wave -r /tb_npu_top/s_axi_awvalid
log_wave -r /tb_npu_top/s_axi_awready
log_wave -r /tb_npu_top/s_axi_awaddr
log_wave -r /tb_npu_top/s_axi_wvalid
log_wave -r /tb_npu_top/s_axi_wready
log_wave -r /tb_npu_top/s_axi_wdata
log_wave -r /tb_npu_top/s_axi_bvalid
log_wave -r /tb_npu_top/s_axi_bready
log_wave -r /tb_npu_top/s_axi_arvalid
log_wave -r /tb_npu_top/s_axi_arready
log_wave -r /tb_npu_top/s_axi_araddr
log_wave -r /tb_npu_top/s_axi_rvalid
log_wave -r /tb_npu_top/s_axi_rready
log_wave -r /tb_npu_top/s_axi_rdata

# NPU local memory ports
log_wave -r /tb_npu_top/rd0_en
log_wave -r /tb_npu_top/rd0_addr
log_wave -r /tb_npu_top/rd0_data
log_wave -r /tb_npu_top/rd1_en
log_wave -r /tb_npu_top/rd1_addr
log_wave -r /tb_npu_top/rd1_data
log_wave -r /tb_npu_top/wr_en
log_wave -r /tb_npu_top/wr_addr
log_wave -r /tb_npu_top/wr_data
log_wave -r /tb_npu_top/wr_strb
log_wave -r /tb_npu_top/irq_npu

# DUT internals useful for bring-up
log_wave -r /tb_npu_top/dut/st_reg
log_wave -r /tb_npu_top/dut/k_idx_reg
log_wave -r /tb_npu_top/dut/t_idx_reg
log_wave -r /tb_npu_top/dut/out_idx_reg
log_wave -r /tb_npu_top/dut/core_in_valid
log_wave -r /tb_npu_top/dut/core_out_valid
log_wave -r /tb_npu_top/dut/core_dbg_pe_valid

run all
