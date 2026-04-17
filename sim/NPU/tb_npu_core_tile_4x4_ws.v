`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Standalone WS version TB
//////////////////////////////////////////////////////////////////////////////////
module tb_npu_core_tile_4x4_ws;

    localparam integer DATA_W      = 8;
    localparam integer SIMD_PER_PE = 2;
    localparam integer ACC_W       = 32;
    localparam integer VEC_W       = DATA_W * SIMD_PER_PE;

    reg                             clk;
    reg                             resetn;
    reg                             clear_acc_i;
    reg                             ws_load_i;
    reg                             in_valid_i;
    reg  [4*VEC_W-1:0]              a_west_i;
    reg  [4*VEC_W-1:0]              b_north_i;
    wire                            out_valid_o;
    wire [16*ACC_W-1:0]             c_mat_o;
    wire [15:0]                     dbg_pe_valid_o;

    npu_core_tile_4x4_ws #(
        .DATA_W(DATA_W),
        .SIMD_PER_PE(SIMD_PER_PE),
        .ACC_W(ACC_W)
    ) dut (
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

    initial clk = 1'b0;
    always #5 clk = ~clk;

    reg [16*ACC_W-1:0] exp_base_mat;
    reg [16*ACC_W-1:0] exp_double_mat;
    integer idx;

    initial begin
        exp_base_mat = {16*ACC_W{1'b0}};
        exp_base_mat[0*ACC_W +: ACC_W]  = $signed(32'sd1);
        exp_base_mat[1*ACC_W +: ACC_W]  = $signed(32'sd2);
        exp_base_mat[2*ACC_W +: ACC_W]  = $signed(32'sd3);
        exp_base_mat[3*ACC_W +: ACC_W]  = $signed(32'sd0);
        exp_base_mat[4*ACC_W +: ACC_W]  = $signed(32'sd3);
        exp_base_mat[5*ACC_W +: ACC_W]  = $signed(32'sd4);
        exp_base_mat[6*ACC_W +: ACC_W]  = $signed(32'sd7);
        exp_base_mat[7*ACC_W +: ACC_W]  = $signed(32'sd2);
        exp_base_mat[8*ACC_W +: ACC_W]  = $signed(32'sd5);
        exp_base_mat[9*ACC_W +: ACC_W]  = $signed(32'sd6);
        exp_base_mat[10*ACC_W +: ACC_W] = $signed(32'sd11);
        exp_base_mat[11*ACC_W +: ACC_W] = $signed(32'sd4);
        exp_base_mat[12*ACC_W +: ACC_W] = $signed(32'sd7);
        exp_base_mat[13*ACC_W +: ACC_W] = $signed(32'sd8);
        exp_base_mat[14*ACC_W +: ACC_W] = $signed(32'sd15);
        exp_base_mat[15*ACC_W +: ACC_W] = $signed(32'sd6);

        exp_double_mat = {16*ACC_W{1'b0}};
        for (idx = 0; idx < 16; idx = idx + 1)
            exp_double_mat[idx*ACC_W +: ACC_W] = $signed(exp_base_mat[idx*ACC_W +: ACC_W]) <<< 1;
    end

    function automatic [VEC_W-1:0] row_vec(input integer r);
        begin
            case (r)
                0: row_vec = {8'sd2, 8'sd1};
                1: row_vec = {8'sd4, 8'sd3};
                2: row_vec = {8'sd6, 8'sd5};
                3: row_vec = {8'sd8, 8'sd7};
                default: row_vec = {VEC_W{1'b0}};
            endcase
        end
    endfunction

    function automatic [VEC_W-1:0] col_vec(input integer c);
        begin
            case (c)
                0: col_vec = {8'sd0,  8'sd1};
                1: col_vec = {8'sd1,  8'sd0};
                2: col_vec = {8'sd1,  8'sd1};
                3: col_vec = {-8'sd1, 8'sd2};
                default: col_vec = {VEC_W{1'b0}};
            endcase
        end
    endfunction

    task automatic check_matrix(input [16*ACC_W-1:0] got, input [16*ACC_W-1:0] exp, input [127:0] phase);
        integer i;
        reg fail;
        begin
            fail = 1'b0;
            for (i = 0; i < 16; i = i + 1) begin
                if ($signed(got[i*ACC_W +: ACC_W]) !== $signed(exp[i*ACC_W +: ACC_W])) begin
                    fail = 1'b1;
                    $display("[TB][%0s] idx=%0d got=%0d exp=%0d", phase, i,
                             $signed(got[i*ACC_W +: ACC_W]), $signed(exp[i*ACC_W +: ACC_W]));
                end
            end
            if (fail) begin
                $display("[TB] FAIL: %0s", phase);
                $finish(1);
            end else begin
                $display("[TB] PASS: %0s", phase);
            end
        end
    endtask

    task automatic preload_ws_weights;
        integer t;
        reg [4*VEC_W-1:0] b_tmp;
        begin
            b_tmp = {4*VEC_W{1'b0}};
            b_tmp[0*VEC_W +: VEC_W] = col_vec(0);
            b_tmp[1*VEC_W +: VEC_W] = col_vec(1);
            b_tmp[2*VEC_W +: VEC_W] = col_vec(2);
            b_tmp[3*VEC_W +: VEC_W] = col_vec(3);
            for (t = 0; t < 4; t = t + 1) begin
                @(posedge clk);
                ws_load_i <= 1'b1;
                in_valid_i <= 1'b0;
                a_west_i <= {4*VEC_W{1'b0}};
                b_north_i <= b_tmp;
            end
        end
    endtask

    task automatic inject_activation_once;
        reg [4*VEC_W-1:0] a_tmp;
        begin
            a_tmp = {4*VEC_W{1'b0}};
            a_tmp[0*VEC_W +: VEC_W] = row_vec(0);
            a_tmp[1*VEC_W +: VEC_W] = row_vec(1);
            a_tmp[2*VEC_W +: VEC_W] = row_vec(2);
            a_tmp[3*VEC_W +: VEC_W] = row_vec(3);

            @(posedge clk);
            ws_load_i <= 1'b0;
            in_valid_i <= 1'b1;
            a_west_i <= a_tmp;
            b_north_i <= {4*VEC_W{1'b0}};

            @(posedge clk);
            in_valid_i <= 1'b0;
            a_west_i <= {4*VEC_W{1'b0}};
            b_north_i <= {4*VEC_W{1'b0}};
        end
    endtask

    initial begin
        resetn      = 1'b0;
        clear_acc_i = 1'b0;
        ws_load_i   = 1'b0;
        in_valid_i  = 1'b0;
        a_west_i    = {4*VEC_W{1'b0}};
        b_north_i   = {4*VEC_W{1'b0}};

        repeat (3) @(posedge clk);
        resetn <= 1'b1;

        @(posedge clk);
        clear_acc_i <= 1'b1;
        @(posedge clk);
        clear_acc_i <= 1'b0;

        preload_ws_weights();
        inject_activation_once();
        repeat (10) @(posedge clk);
        #1 check_matrix(c_mat_o, exp_base_mat, "ws_first");

        preload_ws_weights();
        inject_activation_once();
        repeat (10) @(posedge clk);
        #1 check_matrix(c_mat_o, exp_double_mat, "ws_second_acc");

        $display("[TB] ALL PASS.");
        $finish(0);
    end

endmodule

