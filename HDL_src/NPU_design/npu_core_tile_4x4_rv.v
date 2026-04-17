`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module: npu_core_tile_4x4_rv
// Purpose:
// - Add lightweight ready/valid boundary around npu_core_tile_4x4.
// - Keep original tile/PE arithmetic behavior unchanged.
//
// Input side:
// - in_valid_i / in_ready_o controls feed pacing.
// - ws_load_i is accepted only when in_ready_o is high.
//
// Output side:
// - Use a small FIFO to absorb downstream backpressure.
// - To avoid pushing intermediate partial states, FIFO push is generated only
//   when tile out_valid window ends (1->0 transition), capturing the final
//   matrix snapshot of that window.
//////////////////////////////////////////////////////////////////////////////////
module npu_core_tile_4x4_rv #(
    parameter integer DATA_W          = 8,
    parameter integer SIMD_PER_PE     = 2,
    parameter integer ACC_W           = 32,
    parameter integer DATAFLOW_MODE   = 0,
    parameter integer OPT_PIPE_GATING = 1,
    parameter integer OPT_ZERO_SKIP   = 1,
    parameter integer OPT_ACC_SAT     = 0,
    parameter integer OUT_FIFO_DEPTH  = 2
) (
    input  wire                             clk,
    input  wire                             resetn,
    input  wire                             clear_acc_i,
    input  wire                             ws_load_i,
    input  wire                             in_valid_i,
    output wire                             in_ready_o,
    input  wire [4*SIMD_PER_PE*DATA_W-1:0] a_west_i,
    input  wire [4*SIMD_PER_PE*DATA_W-1:0] b_north_i,
    output wire                             out_valid_o,
    input  wire                             out_ready_i,
    output wire [16*ACC_W-1:0]             c_mat_o,
    output wire [15:0]                      dbg_pe_valid_o,
    output wire                             overflow_o
);

    localparam integer TILE_CW = 16 * ACC_W;
    localparam integer TILE_DW = 16;
    localparam integer PTR_W   = (OUT_FIFO_DEPTH <= 2) ? 1 : $clog2(OUT_FIFO_DEPTH);

    wire core_in_valid_w;
    wire core_ws_load_w;
    wire core_out_valid_w;
    wire [TILE_CW-1:0] core_c_mat_w;
    wire [TILE_DW-1:0] core_dbg_w;

    reg  core_out_valid_d;
    reg  [TILE_CW-1:0] core_c_mat_d;
    reg  [TILE_DW-1:0] core_dbg_d;

    reg  [TILE_CW-1:0] fifo_c_r   [0:OUT_FIFO_DEPTH-1];
    reg  [TILE_DW-1:0] fifo_dbg_r [0:OUT_FIFO_DEPTH-1];
    reg  [PTR_W-1:0]   wr_ptr_r;
    reg  [PTR_W-1:0]   rd_ptr_r;
    reg  [PTR_W:0]     count_r;
    reg                overflow_r;

    wire fifo_empty_w = (count_r == {PTR_W+1{1'b0}});
    wire fifo_full_w  = (count_r == OUT_FIFO_DEPTH[PTR_W:0]);

    // Light backpressure: pause feed when output FIFO is full.
    assign in_ready_o      = ~fifo_full_w;
    assign core_in_valid_w = in_valid_i & in_ready_o;
    assign core_ws_load_w  = ws_load_i  & in_ready_o;

    assign out_valid_o     = ~fifo_empty_w;
    assign c_mat_o         = fifo_empty_w ? {TILE_CW{1'b0}} : fifo_c_r[rd_ptr_r];
    assign dbg_pe_valid_o  = fifo_empty_w ? {TILE_DW{1'b0}} : fifo_dbg_r[rd_ptr_r];
    assign overflow_o      = overflow_r;

    function automatic [PTR_W-1:0] f_ptr_inc;
        input [PTR_W-1:0] ptr;
        begin
            if (ptr == OUT_FIFO_DEPTH-1)
                f_ptr_inc = {PTR_W{1'b0}};
            else
                f_ptr_inc = ptr + {{(PTR_W-1){1'b0}}, 1'b1};
        end
    endfunction

    wire pop_req_w  = out_valid_o & out_ready_i;
    // Push once per out_valid burst, using the final sampled c_mat/dbg.
    wire push_req_w = core_out_valid_d & ~core_out_valid_w;
    wire pop_ok_w   = pop_req_w & ~fifo_empty_w;
    wire push_ok_w  = push_req_w & (~fifo_full_w | pop_ok_w);

    always @(posedge clk or negedge resetn) begin
        if (!resetn) begin
            core_out_valid_d <= 1'b0;
            core_c_mat_d     <= {TILE_CW{1'b0}};
            core_dbg_d       <= {TILE_DW{1'b0}};

            wr_ptr_r         <= {PTR_W{1'b0}};
            rd_ptr_r         <= {PTR_W{1'b0}};
            count_r          <= {PTR_W+1{1'b0}};
            overflow_r       <= 1'b0;
        end else begin
            core_out_valid_d <= core_out_valid_w;
            if (core_out_valid_w) begin
                core_c_mat_d <= core_c_mat_w;
                core_dbg_d   <= core_dbg_w;
            end

            if (push_ok_w) begin
                fifo_c_r[wr_ptr_r]   <= core_c_mat_d;
                fifo_dbg_r[wr_ptr_r] <= core_dbg_d;
                wr_ptr_r             <= f_ptr_inc(wr_ptr_r);
            end else if (push_req_w) begin
                overflow_r <= 1'b1;
            end

            if (pop_ok_w)
                rd_ptr_r <= f_ptr_inc(rd_ptr_r);

            case ({push_ok_w, pop_ok_w})
                2'b10: count_r <= count_r + {{PTR_W{1'b0}}, 1'b1};
                2'b01: count_r <= count_r - {{PTR_W{1'b0}}, 1'b1};
                default: count_r <= count_r;
            endcase
        end
    end

    npu_core_tile_4x4 #(
        .DATA_W(DATA_W),
        .SIMD_PER_PE(SIMD_PER_PE),
        .ACC_W(ACC_W),
        .DATAFLOW_MODE(DATAFLOW_MODE),
        .OPT_PIPE_GATING(OPT_PIPE_GATING),
        .OPT_ZERO_SKIP(OPT_ZERO_SKIP),
        .OPT_ACC_SAT(OPT_ACC_SAT)
    ) u_core_tile_4x4 (
        .clk(clk),
        .resetn(resetn),
        .clear_acc_i(clear_acc_i),
        .ws_load_i(core_ws_load_w),
        .in_valid_i(core_in_valid_w),
        .a_west_i(a_west_i),
        .b_north_i(b_north_i),
        .out_valid_o(core_out_valid_w),
        .c_mat_o(core_c_mat_w),
        .dbg_pe_valid_o(core_dbg_w)
    );

endmodule

