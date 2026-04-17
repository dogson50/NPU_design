`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module: npu_core_cluster
// Function:
// 1) 将多个 npu_core_tile_4x4 并行拼接成 cluster。
// 2) 每个 tile 拥有独立 clear/in_valid 及独立 A/B 输入。
// 3) 输出为每个 tile 的结果拼接，不做跨 tile 归约。
//
// Pipeline Latency:
// - 单个 tile 的时延模型不变（见 npu_core_tile_4x4）。
// - 若各 tile 同时启动，cluster 首批结果时延≈单 tile 时延。
//
// Theoretical Throughput (peak):
// - CORE_NUM * 16 * SIMD_PER_PE MAC / cycle.
//
// Rough Resource Estimate:
// - DSP: ~CORE_NUM * 16 * SIMD_PER_PE
// - FF / LUT / Adders: 近似按 CORE_NUM 线性增长。
//////////////////////////////////////////////////////////////////////////////////
module npu_core_cluster #(
    parameter integer CORE_NUM    = 2,
    parameter integer DATA_W      = 8,
    parameter integer SIMD_PER_PE = 2,
    parameter integer ACC_W       = 32
) (
    input  wire                                       clk,            // clock
    input  wire                                       resetn,         // active-low reset
    input  wire [CORE_NUM-1:0]                        clear_acc_i,    // per-tile clear
    input  wire [CORE_NUM-1:0]                        in_valid_i,     // per-tile input valid
    input  wire [CORE_NUM*4*SIMD_PER_PE*DATA_W-1:0]  a_west_i,       // per-tile west input
    input  wire [CORE_NUM*4*SIMD_PER_PE*DATA_W-1:0]  b_north_i,      // per-tile north input
    output wire [CORE_NUM-1:0]                        out_valid_o,    // per-tile out_valid
    output wire [CORE_NUM*16*ACC_W-1:0]              c_mat_o,        // per-tile output matrices
    output wire [CORE_NUM*16-1:0]                     dbg_pe_valid_o  // per-tile PE valid bitmaps
);

    localparam integer TILE_AW = 4 * SIMD_PER_PE * DATA_W;
    localparam integer TILE_CW = 16 * ACC_W;
    localparam integer TILE_DW = 16;

    genvar t;
    generate
        for (t = 0; t < CORE_NUM; t = t + 1) begin : G_TILE
            npu_core_tile_4x4 #(
                .DATA_W(DATA_W),
                .SIMD_PER_PE(SIMD_PER_PE),
                .ACC_W(ACC_W)
            ) u_tile (
                .clk(clk),
                .resetn(resetn),
                .clear_acc_i(clear_acc_i[t]),
                .ws_load_i(1'b0),
                .in_valid_i(in_valid_i[t]),
                .a_west_i(a_west_i[t*TILE_AW +: TILE_AW]),
                .b_north_i(b_north_i[t*TILE_AW +: TILE_AW]),
                .out_valid_o(out_valid_o[t]),
                .c_mat_o(c_mat_o[t*TILE_CW +: TILE_CW]),
                .dbg_pe_valid_o(dbg_pe_valid_o[t*TILE_DW +: TILE_DW])
            );
        end
    endgenerate

endmodule
