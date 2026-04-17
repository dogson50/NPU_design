`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module: npu_mac_lane
// Function:
// 1) NPU 最小计算单元，仅实现一个有符号乘法。
// 2) 不含寄存器，属于纯组合路径；累加由上层 npu_pe 完成。
//
// Pipeline Latency (output relative to input):
// - p_o relative to a_i/b_i: 0 cycle (combinational).
//
// Theoretical Throughput:
// - 1 multiplication per cycle per lane (at system clock sampling granularity).
// - Equals 1 MAC-lane multiply throughput; accumulate is outside this module.
//
// Rough Resource Estimate (per lane):
// - DSP: ~1 (typical DATA_W<=18 mapping to one DSP slice; tool-dependent).
// - FF: 0
// - LUT: very small control/wiring overhead (or more if mapped to LUT multiplier).
//////////////////////////////////////////////////////////////////////////////////
module npu_mac_lane #(
    parameter integer DATA_W = 8
) (
    input  wire signed [DATA_W-1:0] a_i, // signed operand A
    input  wire signed [DATA_W-1:0] b_i, // signed operand B
    output wire signed [2*DATA_W-1:0] p_o // signed product
);

    // Force multiplier mapping to DSP on Xilinx when possible.
    (* use_dsp = "yes" *) wire signed [2*DATA_W-1:0] mult_w = a_i * b_i;
    assign p_o = mult_w;

endmodule
