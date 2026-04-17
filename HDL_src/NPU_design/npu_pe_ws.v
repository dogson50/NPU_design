`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module: npu_pe_ws
// Function:
// - Weight-Stationary processing element.
// - ws_load_i = 1: load/update stationary weight register.
// - ws_load_i = 0: compute MAC with stationary weight.
//
// Optimization switches (all interface-compatible):
// - OPT_PIPE_GATING: update compute pipeline only on valid data.
// - OPT_ZERO_SKIP  : skip acc update when dot sum is zero.
// - OPT_ACC_SAT    : optional signed saturation on accumulator update.
//////////////////////////////////////////////////////////////////////////////////
module npu_pe_ws #(
    parameter integer DATA_W          = 8,
    parameter integer SIMD_PER_PE     = 2,
    parameter integer ACC_W           = 32,
    parameter integer OPT_PIPE_GATING = 1,
    parameter integer OPT_ZERO_SKIP   = 1,
    parameter integer OPT_ACC_SAT     = 0
) (
    input  wire                           clk,
    input  wire                           resetn,
    input  wire                           clear_acc_i,
    input  wire                           ws_load_i,
    input  wire                           in_valid_i,
    input  wire [SIMD_PER_PE*DATA_W-1:0] a_vec_i,
    input  wire [SIMD_PER_PE*DATA_W-1:0] b_vec_i,
    output reg  [SIMD_PER_PE*DATA_W-1:0] a_vec_o,
    output reg  [SIMD_PER_PE*DATA_W-1:0] b_vec_o,
    output reg                            out_valid_o,
    output wire signed [ACC_W-1:0]       acc_o
);

    localparam integer VEC_W  = SIMD_PER_PE * DATA_W;
    localparam integer PROD_W = 2 * DATA_W;
    localparam integer SUM_W  = PROD_W + ((SIMD_PER_PE <= 1) ? 1 : $clog2(SIMD_PER_PE));

    reg  [VEC_W-1:0] w_reg;

    // Stage-1/2/3 compute pipeline.
    reg  [VEC_W-1:0] a_s1;
    reg              v_s1;
    wire signed [PROD_W-1:0] lane_mult [0:SIMD_PER_PE-1];
    reg  signed [PROD_W-1:0] lane_prod_s2 [0:SIMD_PER_PE-1];
    reg                      v_s2;
    reg  signed [ACC_W-1:0]  dot_s3;
    reg                      v_s3;

    // Local accumulator.
    reg signed [ACC_W-1:0] acc_r;
    assign acc_o = acc_r;

    wire compute_valid = in_valid_i & ~ws_load_i;

    genvar lane;
    generate
        for (lane = 0; lane < SIMD_PER_PE; lane = lane + 1) begin : G_LANE
            wire signed [DATA_W-1:0] lane_a = a_s1[lane*DATA_W +: DATA_W];
            wire signed [DATA_W-1:0] lane_w = w_reg[lane*DATA_W +: DATA_W];
            (* use_dsp = "yes" *) wire signed [PROD_W-1:0] lane_mult_w = lane_a * lane_w;
            assign lane_mult[lane] = lane_mult_w;
        end
    endgenerate

    integer i;
    reg signed [SUM_W-1:0] dot_sum;
    always @* begin
        dot_sum = {SUM_W{1'b0}};
        for (i = 0; i < SIMD_PER_PE; i = i + 1)
            dot_sum = dot_sum + $signed(lane_prod_s2[i]);
    end

    wire signed [ACC_W-1:0] dot_sum_ext =
        {{(ACC_W-SUM_W){dot_sum[SUM_W-1]}}, dot_sum};

    function automatic signed [ACC_W-1:0] f_sat_add;
        input signed [ACC_W-1:0] a;
        input signed [ACC_W-1:0] b;
        reg signed [ACC_W:0] sum_ext;
        reg signed [ACC_W:0] max_ext;
        reg signed [ACC_W:0] min_ext;
        begin
            sum_ext = {a[ACC_W-1], a} + {b[ACC_W-1], b};
            max_ext = {2'b00, {(ACC_W-1){1'b1}}};
            min_ext = {2'b11, {(ACC_W-1){1'b0}}};
            if (sum_ext > max_ext)
                f_sat_add = {1'b0, {(ACC_W-1){1'b1}}};
            else if (sum_ext < min_ext)
                f_sat_add = {1'b1, {(ACC_W-1){1'b0}}};
            else
                f_sat_add = sum_ext[ACC_W-1:0];
        end
    endfunction

    integer k;
    always @(posedge clk or negedge resetn) begin
        if (!resetn) begin
            w_reg       <= {VEC_W{1'b0}};
            v_s1        <= 1'b0;
            v_s2        <= 1'b0;
            v_s3        <= 1'b0;
            acc_r       <= {ACC_W{1'b0}};
            out_valid_o <= 1'b0;
            a_vec_o     <= {VEC_W{1'b0}};
            b_vec_o     <= {VEC_W{1'b0}};
        end else begin
            // Forwarding path keeps wavefront behavior consistent.
            a_vec_o <= a_vec_i;
            b_vec_o <= b_vec_i;

            if (clear_acc_i) begin
                v_s1        <= 1'b0;
                v_s2        <= 1'b0;
                v_s3        <= 1'b0;
                acc_r       <= {ACC_W{1'b0}};
                out_valid_o <= 1'b0;
            end else begin
                if (ws_load_i)
                    w_reg <= b_vec_i;

                out_valid_o <= compute_valid;
                v_s1        <= compute_valid;
                v_s2        <= v_s1;
                v_s3        <= v_s2;

                if (v_s3) begin
                    if ((OPT_ZERO_SKIP != 0) && (dot_s3 == {ACC_W{1'b0}})) begin
                        acc_r <= acc_r;
                    end else if (OPT_ACC_SAT != 0) begin
                        acc_r <= f_sat_add(acc_r, dot_s3);
                    end else begin
                        acc_r <= acc_r + dot_s3;
                    end
                end
            end
        end
    end

    // Datapath registers intentionally no reset.
    always @(posedge clk) begin
        if (resetn && !clear_acc_i) begin
            if ((OPT_PIPE_GATING == 0) || compute_valid)
                a_s1 <= a_vec_i;

            if ((OPT_PIPE_GATING == 0) || v_s1) begin
                for (k = 0; k < SIMD_PER_PE; k = k + 1)
                    lane_prod_s2[k] <= lane_mult[k];
            end

            if ((OPT_PIPE_GATING == 0) || v_s2)
                dot_s3 <= dot_sum_ext;
        end
    end

endmodule

