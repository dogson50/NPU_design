`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module: npu_pe
// Function:
// - Output-Stationary processing element.
// - SIMD dot product + local accumulator.
//
// Optimization switches (all interface-compatible):
// - OPT_PIPE_GATING: update compute pipeline only when valid bubbles are absent.
// - OPT_ZERO_SKIP  : skip acc update when dot sum is zero.
// - OPT_ACC_SAT    : optional signed saturation on accumulator update.
//////////////////////////////////////////////////////////////////////////////////
module npu_pe #(
    parameter integer DATA_W          = 8,
    parameter integer SIMD_PER_PE     = 2,
    parameter integer ACC_W           = 32,
    parameter integer OPT_PIPE_GATING = 1,
    parameter integer OPT_ZERO_SKIP   = 1,
    parameter integer OPT_ACC_SAT     = 0
) (
    input  wire                                 clk,
    input  wire                                 resetn,
    input  wire                                 clear_acc_i,
    input  wire                                 in_valid_i,
    input  wire [SIMD_PER_PE*DATA_W-1:0]       a_vec_i,
    input  wire [SIMD_PER_PE*DATA_W-1:0]       b_vec_i,
    output reg  [SIMD_PER_PE*DATA_W-1:0]       a_vec_o,
    output reg  [SIMD_PER_PE*DATA_W-1:0]       b_vec_o,
    output reg                                  out_valid_o,
    output wire signed [ACC_W-1:0]             acc_o
);

    localparam integer VEC_W  = SIMD_PER_PE * DATA_W;
    localparam integer PROD_W = 2 * DATA_W;
    localparam integer SUM_W  = PROD_W + ((SIMD_PER_PE <= 1) ? 1 : $clog2(SIMD_PER_PE));

    // Stage-1 pipeline registers.
    reg  [VEC_W-1:0] a_s1;
    reg  [VEC_W-1:0] b_s1;
    reg              v_s1;

    // Stage-2 lane product registers.
    wire signed [PROD_W-1:0] lane_mult [0:SIMD_PER_PE-1];
    reg  signed [PROD_W-1:0] lane_prod_s2 [0:SIMD_PER_PE-1];
    reg                      v_s2;

    // Stage-3 dot product register.
    reg signed [ACC_W-1:0] dot_s3;
    reg                    v_s3;

    // Local accumulator.
    reg signed [ACC_W-1:0] acc_r;
    assign acc_o = acc_r;

    genvar lane;
    generate
        for (lane = 0; lane < SIMD_PER_PE; lane = lane + 1) begin : G_LANE
            wire signed [DATA_W-1:0] lane_a = a_s1[lane*DATA_W +: DATA_W];
            wire signed [DATA_W-1:0] lane_b = b_s1[lane*DATA_W +: DATA_W];
            (* use_dsp = "yes" *) wire signed [PROD_W-1:0] lane_mult_w = lane_a * lane_b;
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
            v_s1        <= 1'b0;
            v_s2        <= 1'b0;
            v_s3        <= 1'b0;
            acc_r       <= {ACC_W{1'b0}};
            out_valid_o <= 1'b0;
        end else if (clear_acc_i) begin
            v_s1        <= 1'b0;
            v_s2        <= 1'b0;
            v_s3        <= 1'b0;
            acc_r       <= {ACC_W{1'b0}};
            out_valid_o <= 1'b0;
        end else begin
            out_valid_o <= in_valid_i;
            v_s1        <= in_valid_i;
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

    // Datapath registers intentionally have no reset for better synthesis QoR.
    always @(posedge clk) begin
        if (resetn && !clear_acc_i) begin
            // Forwarding path.
            a_vec_o <= a_vec_i;
            b_vec_o <= b_vec_i;

            // Stage-1 capture.
            if ((OPT_PIPE_GATING == 0) || in_valid_i) begin
                a_s1 <= a_vec_i;
                b_s1 <= b_vec_i;
            end

            // Stage-2 capture.
            if ((OPT_PIPE_GATING == 0) || v_s1) begin
                for (k = 0; k < SIMD_PER_PE; k = k + 1)
                    lane_prod_s2[k] <= lane_mult[k];
            end

            // Stage-3 capture.
            if ((OPT_PIPE_GATING == 0) || v_s2)
                dot_s3 <= dot_sum_ext;
        end
    end

endmodule

