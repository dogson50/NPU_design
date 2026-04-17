`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module: npu_core_tile_mesh_cfg
//
// A flexible mesh core:
// - Configurable ROWS/COLS (e.g. 4x4, 8x8).
// - Configurable dataflow: OS/WS.
// - Exposes east/south forwarding boundaries for multi-core stitching.
//////////////////////////////////////////////////////////////////////////////////
module npu_core_tile_mesh_cfg #(
    parameter integer ROWS          = 4,
    parameter integer COLS          = 4,
    parameter integer DATA_W        = 8,
    parameter integer SIMD_PER_PE   = 2,
    parameter integer ACC_W         = 32,
    parameter integer DATAFLOW_MODE = 0   // 0: OS, 1: WS
) (
    input  wire                                 clk,
    input  wire                                 resetn,
    input  wire                                 clear_acc_i,
    input  wire                                 ws_load_i,
    input  wire                                 in_valid_i,
    input  wire [ROWS*SIMD_PER_PE*DATA_W-1:0]  a_west_i,
    input  wire [COLS*SIMD_PER_PE*DATA_W-1:0]  b_north_i,
    output wire [ROWS*SIMD_PER_PE*DATA_W-1:0]  a_east_o,
    output wire [COLS*SIMD_PER_PE*DATA_W-1:0]  b_south_o,
    output wire                                 out_valid_o,
    output wire [ROWS*COLS*ACC_W-1:0]          c_mat_o,
    output wire [ROWS*COLS-1:0]                dbg_pe_valid_o
);

    localparam integer VEC_W = SIMD_PER_PE * DATA_W;

    wire [VEC_W-1:0] a_west_vec [0:ROWS-1];
    wire [VEC_W-1:0] b_north_vec[0:COLS-1];

    genvar rr, cc;
    generate
        for (rr = 0; rr < ROWS; rr = rr + 1) begin : G_WEST_UNPACK
            assign a_west_vec[rr] = a_west_i[rr*VEC_W +: VEC_W];
        end
        for (cc = 0; cc < COLS; cc = cc + 1) begin : G_NORTH_UNPACK
            assign b_north_vec[cc] = b_north_i[cc*VEC_W +: VEC_W];
        end
    endgenerate

    wire [VEC_W-1:0]        a_fwd [0:ROWS-1][0:COLS-1];
    wire [VEC_W-1:0]        b_fwd [0:ROWS-1][0:COLS-1];
    wire                    v_fwd [0:ROWS-1][0:COLS-1];
    wire signed [ACC_W-1:0] acc   [0:ROWS-1][0:COLS-1];

    generate
        for (rr = 0; rr < ROWS; rr = rr + 1) begin : G_ROW
            for (cc = 0; cc < COLS; cc = cc + 1) begin : G_COL
                wire [VEC_W-1:0] a_in_vec;
                wire [VEC_W-1:0] b_in_vec;
                wire             pe_valid_in;

                if (DATAFLOW_MODE == 0) begin : G_OS_CONNECT
                    if (rr == 0 && cc == 0) begin : G_OS_IN_00
                        assign a_in_vec    = a_west_vec[rr];
                        assign b_in_vec    = b_north_vec[cc];
                        assign pe_valid_in = in_valid_i;
                    end else if (rr == 0) begin : G_OS_IN_TOP
                        assign a_in_vec    = a_fwd[rr][cc-1];
                        assign b_in_vec    = b_north_vec[cc];
                        assign pe_valid_in = v_fwd[rr][cc-1];
                    end else if (cc == 0) begin : G_OS_IN_LEFT
                        assign a_in_vec    = a_west_vec[rr];
                        assign b_in_vec    = b_fwd[rr-1][cc];
                        assign pe_valid_in = v_fwd[rr-1][cc];
                    end else begin : G_OS_IN_MID
                        assign a_in_vec    = a_fwd[rr][cc-1];
                        assign b_in_vec    = b_fwd[rr-1][cc];
                        assign pe_valid_in = v_fwd[rr][cc-1] & v_fwd[rr-1][cc];
                    end

                    npu_pe #(
                        .DATA_W(DATA_W),
                        .SIMD_PER_PE(SIMD_PER_PE),
                        .ACC_W(ACC_W)
                    ) u_pe_os (
                        .clk(clk),
                        .resetn(resetn),
                        .clear_acc_i(clear_acc_i),
                        .in_valid_i(pe_valid_in),
                        .a_vec_i(a_in_vec),
                        .b_vec_i(b_in_vec),
                        .a_vec_o(a_fwd[rr][cc]),
                        .b_vec_o(b_fwd[rr][cc]),
                        .out_valid_o(v_fwd[rr][cc]),
                        .acc_o(acc[rr][cc])
                    );
                end else begin : G_WS_CONNECT
                    if (cc == 0) begin : G_WS_IN_LEFT
                        assign a_in_vec    = a_west_vec[rr];
                        assign pe_valid_in = in_valid_i;
                    end else begin : G_WS_IN_MID
                        assign a_in_vec    = a_fwd[rr][cc-1];
                        assign pe_valid_in = v_fwd[rr][cc-1];
                    end

                    if (rr == 0) begin : G_WS_B_TOP
                        assign b_in_vec = b_north_vec[cc];
                    end else begin : G_WS_B_MID
                        assign b_in_vec = b_fwd[rr-1][cc];
                    end

                    npu_pe_ws #(
                        .DATA_W(DATA_W),
                        .SIMD_PER_PE(SIMD_PER_PE),
                        .ACC_W(ACC_W)
                    ) u_pe_ws (
                        .clk(clk),
                        .resetn(resetn),
                        .clear_acc_i(clear_acc_i),
                        .ws_load_i(ws_load_i),
                        .in_valid_i(pe_valid_in),
                        .a_vec_i(a_in_vec),
                        .b_vec_i(b_in_vec),
                        .a_vec_o(a_fwd[rr][cc]),
                        .b_vec_o(b_fwd[rr][cc]),
                        .out_valid_o(v_fwd[rr][cc]),
                        .acc_o(acc[rr][cc])
                    );
                end

                assign c_mat_o[(rr*COLS + cc)*ACC_W +: ACC_W] = acc[rr][cc];
                assign dbg_pe_valid_o[rr*COLS + cc]           = v_fwd[rr][cc];
            end
        end
    endgenerate

    generate
        for (rr = 0; rr < ROWS; rr = rr + 1) begin : G_EAST_PACK
            assign a_east_o[rr*VEC_W +: VEC_W] = a_fwd[rr][COLS-1];
        end
        for (cc = 0; cc < COLS; cc = cc + 1) begin : G_SOUTH_PACK
            assign b_south_o[cc*VEC_W +: VEC_W] = b_fwd[ROWS-1][cc];
        end
    endgenerate

    assign out_valid_o = v_fwd[ROWS-1][COLS-1];

endmodule

