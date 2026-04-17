`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module: npu_core_tile_4x4_ws
// Function: standalone WS (Weight-Stationary) 4x4 tile.
//////////////////////////////////////////////////////////////////////////////////
module npu_core_tile_4x4_ws #(
    parameter integer DATA_W      = 8,
    parameter integer SIMD_PER_PE = 2,
    parameter integer ACC_W       = 32,
    parameter integer OPT_PIPE_GATING = 1,
    parameter integer OPT_ZERO_SKIP   = 1,
    parameter integer OPT_ACC_SAT     = 0
) (
    input  wire                             clk,
    input  wire                             resetn,
    input  wire                             clear_acc_i,
    input  wire                             ws_load_i,
    input  wire                             in_valid_i,
    input  wire [4*SIMD_PER_PE*DATA_W-1:0] a_west_i,
    input  wire [4*SIMD_PER_PE*DATA_W-1:0] b_north_i,
    output wire                             out_valid_o,
    output wire [16*ACC_W-1:0]             c_mat_o,
    output wire [15:0]                     dbg_pe_valid_o
);

    npu_core_tile_4x4 #(
        .DATA_W(DATA_W),
        .SIMD_PER_PE(SIMD_PER_PE),
        .ACC_W(ACC_W),
        .DATAFLOW_MODE(1),
        .OPT_PIPE_GATING(OPT_PIPE_GATING),
        .OPT_ZERO_SKIP(OPT_ZERO_SKIP),
        .OPT_ACC_SAT(OPT_ACC_SAT)
    ) u_tile_ws (
        .clk(clk),
        .resetn(resetn),
        .clear_acc_i(clear_acc_i),
        .ws_load_i(ws_load_i),
        .in_valid_i(in_valid_i),
        .a_west_i(a_west_i),
        .b_north_i(b_north_i),
        .out_valid_o(out_valid_o),
        .c_mat_o(c_mat_o),
        .dbg_pe_valid_o(dbg_pe_valid_o)
    );

endmodule
