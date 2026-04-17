`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// TB: npu_core_tile_4x4_rv
// 目标:
// 1) 验证 ready/valid 包装层功能正确，不改变原 tile 数值结果。
// 2) 验证 out_ready 背压时，输出FIFO可缓存至少两次结果且不溢出。
//////////////////////////////////////////////////////////////////////////////////
module tb_npu_core_tile_4x4_rv;

    localparam integer DATA_W      = 8;
    localparam integer SIMD_PER_PE = 2;
    localparam integer ACC_W       = 32;
    localparam integer VEC_W       = DATA_W * SIMD_PER_PE;

    reg                             clk;
    reg                             resetn;
    reg                             clear_acc_i;
    reg                             ws_load_i;
    reg                             in_valid_i;
    wire                            in_ready_o;
    reg  [4*VEC_W-1:0]              a_west_i;
    reg  [4*VEC_W-1:0]              b_north_i;
    wire                            out_valid_o;
    reg                             out_ready_i;
    wire [16*ACC_W-1:0]             c_mat_o;
    wire [15:0]                     dbg_pe_valid_o;
    wire                            overflow_o;

    npu_core_tile_4x4_rv #(
        .DATA_W(DATA_W),
        .SIMD_PER_PE(SIMD_PER_PE),
        .ACC_W(ACC_W),
        .DATAFLOW_MODE(0),
        .OUT_FIFO_DEPTH(2)
    ) dut (
        .clk(clk),
        .resetn(resetn),
        .clear_acc_i(clear_acc_i),
        .ws_load_i(ws_load_i),
        .in_valid_i(in_valid_i),
        .in_ready_o(in_ready_o),
        .a_west_i(a_west_i),
        .b_north_i(b_north_i),
        .out_valid_o(out_valid_o),
        .out_ready_i(out_ready_i),
        .c_mat_o(c_mat_o),
        .dbg_pe_valid_o(dbg_pe_valid_o),
        .overflow_o(overflow_o)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    reg [16*ACC_W-1:0] exp_base_mat;
    reg [16*ACC_W-1:0] exp_double_mat;
    reg [16*ACC_W-1:0] cap0, cap1;
    integer idx;

    initial begin
        exp_base_mat = {16*ACC_W{1'b0}};
        // C = A(4x2) * B(2x4)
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

                // Stream one beat. Keep contiguous valid unless backpressure appears.
                while (!in_ready_o) @(posedge clk);
                in_valid_i <= 1'b1;
                ws_load_i  <= 1'b0;
                a_west_i   <= a_tmp;
                b_north_i  <= b_tmp;
                @(posedge clk);
            end

            in_valid_i <= 1'b0;
            a_west_i   <= {4*VEC_W{1'b0}};
            b_north_i  <= {4*VEC_W{1'b0}};
        end
    endtask

    integer pop_cnt;
    integer timeout;

    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_npu_core_tile_4x4_rv.vcd");
            $dumpvars(0, tb_npu_core_tile_4x4_rv);
        end

        resetn      = 1'b0;
        clear_acc_i = 1'b0;
        ws_load_i   = 1'b0;
        in_valid_i  = 1'b0;
        a_west_i    = {4*VEC_W{1'b0}};
        b_north_i   = {4*VEC_W{1'b0}};
        out_ready_i = 1'b0; // 先施加背压
        cap0        = {16*ACC_W{1'b0}};
        cap1        = {16*ACC_W{1'b0}};

        repeat (3) @(posedge clk);
        resetn <= 1'b1;

        @(posedge clk);
        clear_acc_i <= 1'b1;
        @(posedge clk);
        clear_acc_i <= 1'b0;

        // 连续两次任务，在背压状态下让输出FIFO缓存两份结果。
        drive_os_once();
        repeat (16) @(posedge clk);
        drive_os_once();

        repeat (40) @(posedge clk);
        if (overflow_o) begin
            $display("[TB] FAIL: overflow asserted before drain.");
            $finish(1);
        end

        out_ready_i <= 1'b1;
        pop_cnt = 0;
        timeout = 0;
        while ((pop_cnt < 2) && (timeout < 200)) begin
            @(posedge clk);
            timeout = timeout + 1;
            if (out_valid_o && out_ready_i) begin
                if (pop_cnt == 0) cap0 <= c_mat_o;
                else              cap1 <= c_mat_o;
                pop_cnt = pop_cnt + 1;
            end
        end

        if (pop_cnt != 2) begin
            $display("[TB] FAIL: expected 2 outputs, got %0d", pop_cnt);
            $finish(1);
        end

        @(posedge clk);
        #1;
        check_matrix(cap0, exp_base_mat,   "rv_first");
        check_matrix(cap1, exp_double_mat, "rv_second_acc");

        if (overflow_o) begin
            $display("[TB] FAIL: overflow asserted after drain.");
            $finish(1);
        end

        $display("[TB] ALL PASS.");
        $finish(0);
    end

endmodule
