`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Testbench: tb_npu_top
// -----------------------------------------------------------------------------
// 验证目标：
// 1) 通过 AXI-Lite CSR 配置 NPU_TOP；
// 2) 启动一次 4x2 * 2x4 的矩阵乘；
// 3) 检查写回的 4x4 结果矩阵是否正确；
// 4) 检查 done/irq 行为。
//////////////////////////////////////////////////////////////////////////////////
module tb_npu_top;

    localparam integer LOCAL_AW        = 16;
    localparam integer NPU_DATA_W      = 8;
    localparam integer NPU_SIMD_PER_PE = 1;
    localparam integer NPU_ACC_W       = 32;
    localparam integer MEM_DEPTH       = (1 << 12);

    reg                         clk;
    reg                         resetn;

    // AXI-Lite CSR
    reg                         s_axi_awvalid;
    wire                        s_axi_awready;
    reg  [31:0]                 s_axi_awaddr;
    reg  [2:0]                  s_axi_awprot;
    reg                         s_axi_wvalid;
    wire                        s_axi_wready;
    reg  [31:0]                 s_axi_wdata;
    reg  [3:0]                  s_axi_wstrb;
    wire                        s_axi_bvalid;
    reg                         s_axi_bready;
    reg                         s_axi_arvalid;
    wire                        s_axi_arready;
    reg  [31:0]                 s_axi_araddr;
    reg  [2:0]                  s_axi_arprot;
    wire                        s_axi_rvalid;
    reg                         s_axi_rready;
    wire [31:0]                 s_axi_rdata;

    // Local SRAM ports
    wire                        rd0_en;
    wire [LOCAL_AW-1:0]         rd0_addr;
    reg  [31:0]                 rd0_data;
    wire                        rd1_en;
    wire [LOCAL_AW-1:0]         rd1_addr;
    reg  [31:0]                 rd1_data;
    wire                        wr_en;
    wire [LOCAL_AW-1:0]         wr_addr;
    wire [31:0]                 wr_data;
    wire [3:0]                  wr_strb;
    wire                        irq_npu;

    // DUT
    NPU_TOP #(
        .LOCAL_AW(LOCAL_AW),
        .NPU_DATA_W(NPU_DATA_W),
        .NPU_SIMD_PER_PE(NPU_SIMD_PER_PE),
        .NPU_ACC_W(NPU_ACC_W),
        .NPU_DATAFLOW_MODE(0)
    ) dut (
        .clk(clk),
        .resetn(resetn),
        .s_axi_awvalid(s_axi_awvalid),
        .s_axi_awready(s_axi_awready),
        .s_axi_awaddr(s_axi_awaddr),
        .s_axi_awprot(s_axi_awprot),
        .s_axi_wvalid(s_axi_wvalid),
        .s_axi_wready(s_axi_wready),
        .s_axi_wdata(s_axi_wdata),
        .s_axi_wstrb(s_axi_wstrb),
        .s_axi_bvalid(s_axi_bvalid),
        .s_axi_bready(s_axi_bready),
        .s_axi_arvalid(s_axi_arvalid),
        .s_axi_arready(s_axi_arready),
        .s_axi_araddr(s_axi_araddr),
        .s_axi_arprot(s_axi_arprot),
        .s_axi_rvalid(s_axi_rvalid),
        .s_axi_rready(s_axi_rready),
        .s_axi_rdata(s_axi_rdata),
        .rd0_en(rd0_en),
        .rd0_addr(rd0_addr),
        .rd0_data(rd0_data),
        .rd1_en(rd1_en),
        .rd1_addr(rd1_addr),
        .rd1_data(rd1_data),
        .wr_en(wr_en),
        .wr_addr(wr_addr),
        .wr_data(wr_data),
        .wr_strb(wr_strb),
        .irq_npu(irq_npu)
    );

    // Simplified memory model
    reg [31:0] mem_a   [0:MEM_DEPTH-1];
    reg [31:0] mem_b   [0:MEM_DEPTH-1];
    reg [31:0] mem_out [0:MEM_DEPTH-1];

    // Expected 4x4 result (row-major)
    reg signed [31:0] exp_c [0:15];

    integer i;

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // Read ports: combinational read model
    always @* begin
        if (rd0_en)
            rd0_data = mem_a[rd0_addr];
        else
            rd0_data = 32'h0;
    end

    always @* begin
        if (rd1_en)
            rd1_data = mem_b[rd1_addr];
        else
            rd1_data = 32'h0;
    end

    // Write port: synchronous write model
    always @(posedge clk) begin
        if (wr_en) begin
            if (wr_strb[0]) mem_out[wr_addr][7:0]   <= wr_data[7:0];
            if (wr_strb[1]) mem_out[wr_addr][15:8]  <= wr_data[15:8];
            if (wr_strb[2]) mem_out[wr_addr][23:16] <= wr_data[23:16];
            if (wr_strb[3]) mem_out[wr_addr][31:24] <= wr_data[31:24];
        end
    end

    task automatic axi_write(input [31:0] addr, input [31:0] data);
        begin
            @(posedge clk);
            s_axi_awaddr  <= addr;
            s_axi_awvalid <= 1'b1;
            s_axi_wdata   <= data;
            s_axi_wstrb   <= 4'hf;
            s_axi_wvalid  <= 1'b1;
            s_axi_bready  <= 1'b1;

            while (!(s_axi_awready && s_axi_wready))
                @(posedge clk);

            @(posedge clk);
            s_axi_awvalid <= 1'b0;
            s_axi_wvalid  <= 1'b0;

            while (!s_axi_bvalid)
                @(posedge clk);

            @(posedge clk);
        end
    endtask

    task automatic axi_read(input [31:0] addr, output [31:0] data);
        begin
            @(posedge clk);
            s_axi_araddr  <= addr;
            s_axi_arvalid <= 1'b1;
            s_axi_rready  <= 1'b1;

            while (!s_axi_arready)
                @(posedge clk);

            @(posedge clk);
            s_axi_arvalid <= 1'b0;

            while (!s_axi_rvalid)
                @(posedge clk);

            data = s_axi_rdata;
            @(posedge clk);
        end
    endtask

    task automatic check_result;
        integer k;
        reg fail;
        begin
            fail = 1'b0;
            for (k = 0; k < 16; k = k + 1) begin
                if ($signed(mem_out[k]) !== exp_c[k]) begin
                    fail = 1'b1;
                    $display("[TB][ERR] C[%0d] got=%0d exp=%0d (raw=0x%08x)",
                             k, $signed(mem_out[k]), exp_c[k], mem_out[k]);
                end
            end

            if (fail) begin
                $display("[TB] FAIL: output matrix mismatch.");
                $finish(1);
            end else begin
                $display("[TB] PASS: output matrix matched.");
            end
        end
    endtask

    reg [31:0] status_reg;
    integer timeout;

    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_npu_top.vcd");
            $dumpvars(0, tb_npu_top);
        end

        // AXI init
        resetn        = 1'b0;
        s_axi_awvalid = 1'b0;
        s_axi_awaddr  = 32'h0;
        s_axi_awprot  = 3'b000;
        s_axi_wvalid  = 1'b0;
        s_axi_wdata   = 32'h0;
        s_axi_wstrb   = 4'h0;
        s_axi_bready  = 1'b0;
        s_axi_arvalid = 1'b0;
        s_axi_araddr  = 32'h0;
        s_axi_arprot  = 3'b000;
        s_axi_rready  = 1'b0;

        // Clear memories
        for (i = 0; i < MEM_DEPTH; i = i + 1) begin
            mem_a[i]   = 32'h0;
            mem_b[i]   = 32'h0;
            mem_out[i] = 32'h0;
        end

        // A = [ [1,2], [3,4], [5,6], [7,8] ]
        // NPU_TOP uses k-major layout:
        // k=0 -> [A00,A10,A20,A30], k=1 -> [A01,A11,A21,A31]
        mem_a[0] = 32'd1;
        mem_a[1] = 32'd3;
        mem_a[2] = 32'd5;
        mem_a[3] = 32'd7;
        mem_a[4] = 32'd2;
        mem_a[5] = 32'd4;
        mem_a[6] = 32'd6;
        mem_a[7] = 32'd8;

        // B = [ [1,0,1,2], [0,1,1,-1] ]
        // k-major layout:
        // k=0 -> [B00,B01,B02,B03], k=1 -> [B10,B11,B12,B13]
        mem_b[0] = 32'd1;
        mem_b[1] = 32'd0;
        mem_b[2] = 32'd1;
        mem_b[3] = 32'd2;
        mem_b[4] = 32'd0;
        mem_b[5] = 32'd1;
        mem_b[6] = 32'd1;
        mem_b[7] = 32'h000000ff; // -1 on int8 lane

        // Expected C (row-major)
        // [ [1,2,3,0], [3,4,7,2], [5,6,11,4], [7,8,15,6] ]
        exp_c[0]  = 32'sd1;
        exp_c[1]  = 32'sd2;
        exp_c[2]  = 32'sd3;
        exp_c[3]  = 32'sd0;
        exp_c[4]  = 32'sd3;
        exp_c[5]  = 32'sd4;
        exp_c[6]  = 32'sd7;
        exp_c[7]  = 32'sd2;
        exp_c[8]  = 32'sd5;
        exp_c[9]  = 32'sd6;
        exp_c[10] = 32'sd11;
        exp_c[11] = 32'sd4;
        exp_c[12] = 32'sd7;
        exp_c[13] = 32'sd8;
        exp_c[14] = 32'sd15;
        exp_c[15] = 32'sd6;

        repeat (5) @(posedge clk);
        resetn = 1'b1;
        repeat (2) @(posedge clk);

        // CSR config
        // 0x04 k_iter=2
        // 0x08 a_base=0
        // 0x0C b_base=0
        // 0x10 out_base=0
        // 0x14 drain_cycles=12
        // 0x18 irq_en=1
        axi_write(32'h0000_0004, 32'd2);
        axi_write(32'h0000_0008, 32'd0);
        axi_write(32'h0000_000c, 32'd0);
        axi_write(32'h0000_0010, 32'd0);
        axi_write(32'h0000_0014, 32'd12);
        axi_write(32'h0000_0018, 32'd1);

        // start (0x00 bit0)
        axi_write(32'h0000_0000, 32'h0000_0001);

        // poll done/busy
        timeout = 0;
        status_reg = 32'h0;
        begin : POLL_DONE
            while (1) begin
                axi_read(32'h0000_0000, status_reg);
                if (status_reg[1]) // done
                    disable POLL_DONE;
                timeout = timeout + 1;
                if (timeout > 2000) begin
                    $display("[TB] FAIL: timeout waiting done.");
                    $finish(1);
                end
            end
        end

        if (!irq_npu) begin
            $display("[TB] FAIL: irq_npu expected high after done.");
            $finish(1);
        end

        // read output and compare
        check_result();

        // irq ack (0x00 bit2)
        axi_write(32'h0000_0000, 32'h0000_0004);
        axi_read(32'h0000_0000, status_reg);
        if (status_reg[2] !== 1'b0) begin
            $display("[TB] FAIL: irq_pending not cleared by ack.");
            $finish(1);
        end

        $display("[TB] ALL PASS.");
        $finish(0);
    end

endmodule
