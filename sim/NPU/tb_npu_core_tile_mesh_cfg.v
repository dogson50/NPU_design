`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Flexible mesh TB
// - Example configuration: 8x8, SIMD=1, OS mode.
// - Purpose: verify scalable wiring and matrix packing.
//////////////////////////////////////////////////////////////////////////////////
module tb_npu_core_tile_mesh_cfg;

    localparam integer ROWS          = 8;
    localparam integer COLS          = 8;
    localparam integer DATA_W        = 8;
    localparam integer SIMD_PER_PE   = 1;
    localparam integer ACC_W         = 32;
    localparam integer DATAFLOW_MODE = 0; // OS
    localparam integer VEC_W         = DATA_W * SIMD_PER_PE;

    reg                             clk;
    reg                             resetn;
    reg                             clear_acc_i;
    reg                             ws_load_i;
    reg                             in_valid_i;
    reg  [ROWS*VEC_W-1:0]           a_west_i;
    reg  [COLS*VEC_W-1:0]           b_north_i;
    wire [ROWS*VEC_W-1:0]           a_east_o;
    wire [COLS*VEC_W-1:0]           b_south_o;
    wire                            out_valid_o;
    wire [ROWS*COLS*ACC_W-1:0]      c_mat_o;
    wire [ROWS*COLS-1:0]            dbg_pe_valid_o;

    npu_core_tile_mesh_cfg #(
        .ROWS(ROWS),
        .COLS(COLS),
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
        .a_east_o(a_east_o),
        .b_south_o(b_south_o),
        .out_valid_o(out_valid_o),
        .c_mat_o(c_mat_o),
        .dbg_pe_valid_o(dbg_pe_valid_o)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    function automatic signed [DATA_W-1:0] a_row_val(input integer r);
        begin
            a_row_val = r + 1;  // 1..8
        end
    endfunction

    function automatic signed [DATA_W-1:0] b_col_val(input integer c);
        begin
            b_col_val = c + 1;  // 1..8
        end
    endfunction

    task automatic drive_os_outer_product_once;
        integer t, r, c;
        reg [ROWS*VEC_W-1:0] a_tmp;
        reg [COLS*VEC_W-1:0] b_tmp;
        begin
            for (t = 0; t <= (ROWS + COLS - 2); t = t + 1) begin
                a_tmp = {ROWS*VEC_W{1'b0}};
                b_tmp = {COLS*VEC_W{1'b0}};

                for (r = 0; r < ROWS; r = r + 1)
                    if (t == r) a_tmp[r*VEC_W +: VEC_W] = a_row_val(r);

                for (c = 0; c < COLS; c = c + 1)
                    if (t == c) b_tmp[c*VEC_W +: VEC_W] = b_col_val(c);

                @(posedge clk);
                ws_load_i <= 1'b0;
                in_valid_i <= 1'b1;
                a_west_i <= a_tmp;
                b_north_i <= b_tmp;
            end

            @(posedge clk);
            in_valid_i <= 1'b0;
            a_west_i <= {ROWS*VEC_W{1'b0}};
            b_north_i <= {COLS*VEC_W{1'b0}};
        end
    endtask

    task automatic check_outer_product_result(input [127:0] phase_name, input integer mul);
        integer r, c;
        reg fail;
        reg signed [ACC_W-1:0] got;
        reg signed [ACC_W-1:0] exp;
        begin
            fail = 1'b0;
            for (r = 0; r < ROWS; r = r + 1) begin
                for (c = 0; c < COLS; c = c + 1) begin
                    got = $signed(c_mat_o[(r*COLS + c)*ACC_W +: ACC_W]);
                    exp = $signed((r + 1) * (c + 1) * mul);
                    if (got !== exp) begin
                        fail = 1'b1;
                        $display("[TB][%0s] mismatch r=%0d c=%0d got=%0d exp=%0d",
                                 phase_name, r, c, got, exp);
                    end
                end
            end

            if (fail) begin
                $display("[TB] FAIL: %0s", phase_name);
                $finish(1);
            end else begin
                $display("[TB] PASS: %0s", phase_name);
            end
        end
    endtask

    initial begin
        resetn      = 1'b0;
        clear_acc_i = 1'b0;
        ws_load_i   = 1'b0;
        in_valid_i  = 1'b0;
        a_west_i    = {ROWS*VEC_W{1'b0}};
        b_north_i   = {COLS*VEC_W{1'b0}};

        repeat (3) @(posedge clk);
        resetn <= 1'b1;

        @(posedge clk);
        clear_acc_i <= 1'b1;
        @(posedge clk);
        clear_acc_i <= 1'b0;

        drive_os_outer_product_once();
        repeat (20) @(posedge clk);
        #1 check_outer_product_result("mesh_first", 1);

        drive_os_outer_product_once();
        repeat (20) @(posedge clk);
        #1 check_outer_product_result("mesh_second_acc", 2);

        $display("[TB] ALL PASS.");
        $finish(0);
    end

endmodule

