`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Default TB for version-1:
// configurable npu_core_tile_4x4 with DATAFLOW_MODE.
//
// DATAFLOW_MODE=0 : OS flow test (matrix-friendly)
// DATAFLOW_MODE=1 : WS flow test (convolution-friendly reuse)
//////////////////////////////////////////////////////////////////////////////////
module tb_npu_core_tile_4x4;

    localparam integer DATA_W        = 8;
    localparam integer SIMD_PER_PE   = 2;
    localparam integer ACC_W         = 32;
    localparam integer DATAFLOW_MODE = 0; // default: first version uses configurable core in OS mode
    localparam integer VEC_W         = DATA_W * SIMD_PER_PE;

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

    npu_core_tile_4x4 #(
        .DATA_W(DATA_W),
        .SIMD_PER_PE(SIMD_PER_PE),
        .ACC_W(ACC_W),
        .DATAFLOW_MODE(DATAFLOW_MODE)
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
        // C = A(4x2) * B(2x4)
        // row0
        exp_base_mat[0*ACC_W +: ACC_W]  = $signed(32'sd1);
        exp_base_mat[1*ACC_W +: ACC_W]  = $signed(32'sd2);
        exp_base_mat[2*ACC_W +: ACC_W]  = $signed(32'sd3);
        exp_base_mat[3*ACC_W +: ACC_W]  = $signed(32'sd0);
        // row1
        exp_base_mat[4*ACC_W +: ACC_W]  = $signed(32'sd3);
        exp_base_mat[5*ACC_W +: ACC_W]  = $signed(32'sd4);
        exp_base_mat[6*ACC_W +: ACC_W]  = $signed(32'sd7);
        exp_base_mat[7*ACC_W +: ACC_W]  = $signed(32'sd2);
        // row2
        exp_base_mat[8*ACC_W +: ACC_W]  = $signed(32'sd5);
        exp_base_mat[9*ACC_W +: ACC_W]  = $signed(32'sd6);
        exp_base_mat[10*ACC_W +: ACC_W] = $signed(32'sd11);
        exp_base_mat[11*ACC_W +: ACC_W] = $signed(32'sd4);
        // row3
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

    task automatic check_matrix(
        input [16*ACC_W-1:0] mat,
        input [16*ACC_W-1:0] exp_mat,
        input [255:0] phase_name
    );
        integer i;
        reg fail;
        reg signed [ACC_W-1:0] got;
        begin
            fail = 1'b0;
            for (i = 0; i < 16; i = i + 1) begin
                got = $signed(mat[i*ACC_W +: ACC_W]);
                if (got !== $signed(exp_mat[i*ACC_W +: ACC_W])) begin
                    fail = 1'b1;
                    $display("[TB][%0s] MISMATCH idx=%0d got=%0d exp=%0d",
                             phase_name, i, got, $signed(exp_mat[i*ACC_W +: ACC_W]));
                end
            end
            if (fail) begin
                $display("[TB] FAIL phase: %0s", phase_name);
                $finish(1);
            end else begin
                $display("[TB] PASS phase: %0s", phase_name);
            end
        end
    endtask

    // OS skewed feed, 7 cycles for 4x4.
    task automatic drive_os_once;
        integer t, r, c;
        reg [4*VEC_W-1:0] a_tmp;
        reg [4*VEC_W-1:0] b_tmp;
        begin
            for (t = 0; t <= 6; t = t + 1) begin
                a_tmp = {4*VEC_W{1'b0}};
                b_tmp = {4*VEC_W{1'b0}};
                for (r = 0; r < 4; r = r + 1)
                    if (t == r) a_tmp[r*VEC_W +: VEC_W] = row_vec(r);
                for (c = 0; c < 4; c = c + 1)
                    if (t == c) b_tmp[c*VEC_W +: VEC_W] = col_vec(c);

                @(posedge clk);
                ws_load_i <= 1'b0;
                in_valid_i <= 1'b1;
                a_west_i <= a_tmp;
                b_north_i <= b_tmp;
            end
            @(posedge clk);
            in_valid_i <= 1'b0;
            a_west_i <= {4*VEC_W{1'b0}};
            b_north_i <= {4*VEC_W{1'b0}};
        end
    endtask

    // WS preload + one-shot activation injection.
    task automatic drive_ws_once;
        integer t;
        reg [4*VEC_W-1:0] b_tmp;
        reg [4*VEC_W-1:0] a_tmp;
        begin
            // preload weights down each column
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

            // inject one activation vector per row once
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
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_npu_core_tile_4x4.vcd");
            $dumpvars(0, tb_npu_core_tile_4x4);
        end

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

        if (DATAFLOW_MODE == 0) begin
            drive_os_once();
            repeat (10) @(posedge clk);
            #1;
            check_matrix(c_mat_o, exp_base_mat, "cfg_os_first");

            drive_os_once();
            repeat (10) @(posedge clk);
            #1;
            check_matrix(c_mat_o, exp_double_mat, "cfg_os_second_acc");
        end else begin
            drive_ws_once();
            repeat (10) @(posedge clk);
            #1;
            check_matrix(c_mat_o, exp_base_mat, "cfg_ws_first");

            drive_ws_once();
            repeat (10) @(posedge clk);
            #1;
            check_matrix(c_mat_o, exp_double_mat, "cfg_ws_second_acc");
        end

        $display("[TB] ALL PASS.");
        $finish(0);
    end

endmodule

