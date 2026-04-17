`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module: NPU_TOP
// -----------------------------------------------------------------------------
// 功能：
// 1) 通过 AXI-Lite CSR 配置并启动 NPU 任务；
// 2) 内部驱动 4x4 脉动阵列核心 npu_core_tile_4x4；
// 3) 从本地 SRAM 读入 A/B，计算后写回 C；
// 4) 完成后置位 done，并可产生 irq_npu。
//
// 当前控制面实现为 OS 数据流下的基础版本：
// - 每个 k 迭代使用 7 拍注入（t=0..6），t<4 读 row/col 标量，t>=4 注 0 冲刷流水线；
// - 默认按 SIMD_PER_PE=1 使用，若 >1 则当前控制器仅驱动 lane0，其他 lane 置 0。
//////////////////////////////////////////////////////////////////////////////////
module NPU_TOP #(
    parameter integer LOCAL_AW          = 16,  // 本地 SRAM word 地址位宽
    parameter integer NPU_DATA_W        = 8,   // tile 标量位宽
    parameter integer NPU_SIMD_PER_PE   = 1,   // 建议先用 1
    parameter integer NPU_ACC_W         = 32,  // 累加位宽
    parameter integer NPU_DATAFLOW_MODE = 0    // 0: OS, 1: WS(当前控制流程按 OS)
) (
    input  wire                         clk,
    input  wire                         resetn,

    // AXI-Lite CSR Slave (简化：无 bresp/rresp)
    input  wire                         s_axi_awvalid,
    output wire                         s_axi_awready,
    input  wire [31:0]                  s_axi_awaddr,
    input  wire [2:0]                   s_axi_awprot,
    input  wire                         s_axi_wvalid,
    output wire                         s_axi_wready,
    input  wire [31:0]                  s_axi_wdata,
    input  wire [3:0]                   s_axi_wstrb,
    output wire                         s_axi_bvalid,
    input  wire                         s_axi_bready,
    input  wire                         s_axi_arvalid,
    output wire                         s_axi_arready,
    input  wire [31:0]                  s_axi_araddr,
    input  wire [2:0]                   s_axi_arprot,
    output wire                         s_axi_rvalid,
    input  wire                         s_axi_rready,
    output wire [31:0]                  s_axi_rdata,

    // Local SRAM read port 0 (A / activation)
    output wire                         rd0_en,
    output wire [LOCAL_AW-1:0]          rd0_addr,
    input  wire [31:0]                  rd0_data,

    // Local SRAM read port 1 (B / weight)
    output wire                         rd1_en,
    output wire [LOCAL_AW-1:0]          rd1_addr,
    input  wire [31:0]                  rd1_data,

    // Local SRAM write port (C / output)
    output wire                         wr_en,
    output wire [LOCAL_AW-1:0]          wr_addr,
    output wire [31:0]                  wr_data,
    output wire [3:0]                   wr_strb,

    output wire                         irq_npu
);

localparam integer ROWS   = 4;
localparam integer COLS   = 4;
localparam integer VEC_W  = NPU_SIMD_PER_PE * NPU_DATA_W;
localparam integer ABUS_W = ROWS * VEC_W;
localparam integer CBUS_W = ROWS * COLS * NPU_ACC_W;

localparam [2:0] ST_IDLE  = 3'd0;
localparam [2:0] ST_CLR   = 3'd1;
localparam [2:0] ST_REQ   = 3'd2;
localparam [2:0] ST_INJ   = 3'd3;
localparam [2:0] ST_DRAIN = 3'd4;
localparam [2:0] ST_WRITE = 3'd5;

function [31:0] apply_wstrb;
    input [31:0] oldv;
    input [31:0] newv;
    input [3:0]  strb;
    begin
        apply_wstrb = oldv;
        if (strb[0]) apply_wstrb[7:0]   = newv[7:0];
        if (strb[1]) apply_wstrb[15:8]  = newv[15:8];
        if (strb[2]) apply_wstrb[23:16] = newv[23:16];
        if (strb[3]) apply_wstrb[31:24] = newv[31:24];
    end
endfunction

function [VEC_W-1:0] scalar_to_vec;
    input signed [NPU_DATA_W-1:0] s;
    reg [VEC_W-1:0] ret;
    begin
        ret = {VEC_W{1'b0}};
        ret[NPU_DATA_W-1:0] = s;
        scalar_to_vec = ret;
    end
endfunction

function [31:0] acc_to_word;
    input signed [NPU_ACC_W-1:0] v;
    begin
        if (NPU_ACC_W >= 32)
            acc_to_word = v[31:0];
        else
            acc_to_word = {{(32-NPU_ACC_W){v[NPU_ACC_W-1]}}, v};
    end
endfunction

// -----------------------------------------------------------------------------
// AXI-Lite state
// -----------------------------------------------------------------------------
reg        aw_seen;
reg        w_seen;
reg [31:0] awaddr_reg;
reg [31:0] wdata_reg;
reg [3:0]  wstrb_reg;
reg        bvalid_reg;
reg        rvalid_reg;
reg [31:0] rdata_reg;

assign s_axi_awready = resetn && !aw_seen && !bvalid_reg;
assign s_axi_wready  = resetn && !w_seen && !bvalid_reg;
assign s_axi_bvalid  = bvalid_reg;
assign s_axi_arready = resetn && !rvalid_reg;
assign s_axi_rvalid  = rvalid_reg;
assign s_axi_rdata   = rdata_reg;

wire aw_hs = s_axi_awvalid && s_axi_awready;
wire w_hs  = s_axi_wvalid  && s_axi_wready;
wire b_hs  = s_axi_bvalid  && s_axi_bready;
wire ar_hs = s_axi_arvalid && s_axi_arready;
wire r_hs  = s_axi_rvalid  && s_axi_rready;

// -----------------------------------------------------------------------------
// CSR registers
// -----------------------------------------------------------------------------
reg [15:0] k_iter_reg;            // 0x04
reg [LOCAL_AW-1:0] a_base_reg;    // 0x08
reg [LOCAL_AW-1:0] b_base_reg;    // 0x0C
reg [LOCAL_AW-1:0] out_base_reg;  // 0x10
reg [15:0] drain_cycles_reg;      // 0x14
reg        irq_en_reg;            // 0x18 bit0
reg        done_reg;
reg        irq_pending_reg;

reg        start_req;             // write pulse
reg        irq_ack_req;           // write pulse

// -----------------------------------------------------------------------------
// Tile interface
// -----------------------------------------------------------------------------
reg                    core_clear_acc;
reg                    core_in_valid;
reg  [ABUS_W-1:0]      core_a_west;
reg  [ABUS_W-1:0]      core_b_north;
wire                   core_out_valid;
wire [CBUS_W-1:0]      core_c_mat;
wire [15:0]            core_dbg_pe_valid;

npu_core_tile_4x4 #(
    .DATA_W(NPU_DATA_W),
    .SIMD_PER_PE(NPU_SIMD_PER_PE),
    .ACC_W(NPU_ACC_W),
    .DATAFLOW_MODE(NPU_DATAFLOW_MODE)
) u_tile (
    .clk(clk),
    .resetn(resetn),
    .clear_acc_i(core_clear_acc),
    .ws_load_i(1'b0),
    .in_valid_i(core_in_valid),
    .a_west_i(core_a_west),
    .b_north_i(core_b_north),
    .out_valid_o(core_out_valid),
    .c_mat_o(core_c_mat),
    .dbg_pe_valid_o(core_dbg_pe_valid)
);

// -----------------------------------------------------------------------------
// Control FSM
// -----------------------------------------------------------------------------
reg [2:0]  st_reg;
reg [15:0] k_idx_reg;
reg [2:0]  t_idx_reg;      // 0..6
reg [15:0] drain_cnt_reg;
reg [4:0]  out_idx_reg;    // 0..15

reg signed [NPU_DATA_W-1:0] row_val_q;
reg signed [NPU_DATA_W-1:0] col_val_q;

wire busy_w = (st_reg != ST_IDLE);

// Local memory access
wire [31:0] a_addr_calc = {{(32-LOCAL_AW){1'b0}}, a_base_reg} + ({16'd0, k_idx_reg} << 2) + t_idx_reg;
wire [31:0] b_addr_calc = {{(32-LOCAL_AW){1'b0}}, b_base_reg} + ({16'd0, k_idx_reg} << 2) + t_idx_reg;

assign rd0_en   = (st_reg == ST_REQ) && (t_idx_reg < 3'd4);
assign rd1_en   = (st_reg == ST_REQ) && (t_idx_reg < 3'd4);
assign rd0_addr = a_addr_calc[LOCAL_AW-1:0];
assign rd1_addr = b_addr_calc[LOCAL_AW-1:0];

// Result write back
reg [31:0] wr_data_mux;
integer wi;
always @* begin
    wr_data_mux = 32'h0;
    for (wi = 0; wi < 16; wi = wi + 1) begin
        if (out_idx_reg == wi[4:0])
            wr_data_mux = acc_to_word($signed(core_c_mat[wi*NPU_ACC_W +: NPU_ACC_W]));
    end
end

wire [31:0] out_addr_calc = {{(32-LOCAL_AW){1'b0}}, out_base_reg} + out_idx_reg;
assign wr_en   = (st_reg == ST_WRITE);
assign wr_addr = out_addr_calc[LOCAL_AW-1:0];
assign wr_data = wr_data_mux;
assign wr_strb = 4'hf;

// -----------------------------------------------------------------------------
// CSR read mux
// -----------------------------------------------------------------------------
wire [31:0] status_word = {
    16'h0000,
    7'h00,
    NPU_DATAFLOW_MODE[0], // bit8
    st_reg,               // bit7:5
    1'b0,                 // bit4 reserved
    irq_en_reg,           // bit3
    irq_pending_reg,      // bit2
    done_reg,             // bit1
    busy_w                // bit0
};

wire [31:0] dbg_word = {
    6'h0,
    out_idx_reg, // [25:21]
    2'h0,
    t_idx_reg,   // [18:16]
    k_idx_reg    // [15:0]
};

reg [31:0] csr_read_data;
always @* begin
    csr_read_data = 32'h0;
    case (s_axi_araddr[7:2])
        6'h00: csr_read_data = status_word;
        6'h01: csr_read_data = {16'h0, k_iter_reg};
        6'h02: csr_read_data = {{(32-LOCAL_AW){1'b0}}, a_base_reg};
        6'h03: csr_read_data = {{(32-LOCAL_AW){1'b0}}, b_base_reg};
        6'h04: csr_read_data = {{(32-LOCAL_AW){1'b0}}, out_base_reg};
        6'h05: csr_read_data = {16'h0, drain_cycles_reg};
        6'h06: csr_read_data = {31'h0, irq_en_reg};
        6'h07: csr_read_data = dbg_word;
        6'h08: csr_read_data = {31'h0, core_out_valid};
        6'h09: csr_read_data = {16'h0, core_dbg_pe_valid};
        default: csr_read_data = 32'h0;
    endcase
end

assign irq_npu = irq_en_reg & irq_pending_reg;

reg [31:0] wr_tmp;

always @(posedge clk) begin
    if (!resetn) begin
        // AXI-Lite
        aw_seen          <= 1'b0;
        w_seen           <= 1'b0;
        awaddr_reg       <= 32'h0;
        wdata_reg        <= 32'h0;
        wstrb_reg        <= 4'h0;
        bvalid_reg       <= 1'b0;
        rvalid_reg       <= 1'b0;
        rdata_reg        <= 32'h0;

        // CSR
        k_iter_reg       <= 16'd1;
        a_base_reg       <= {LOCAL_AW{1'b0}};
        b_base_reg       <= {LOCAL_AW{1'b0}};
        out_base_reg     <= {LOCAL_AW{1'b0}};
        drain_cycles_reg <= 16'd12;
        irq_en_reg       <= 1'b0;
        done_reg         <= 1'b0;
        irq_pending_reg  <= 1'b0;
        start_req        <= 1'b0;
        irq_ack_req      <= 1'b0;

        // FSM
        st_reg           <= ST_IDLE;
        k_idx_reg        <= 16'd0;
        t_idx_reg        <= 3'd0;
        drain_cnt_reg    <= 16'd0;
        out_idx_reg      <= 5'd0;
        row_val_q        <= {NPU_DATA_W{1'b0}};
        col_val_q        <= {NPU_DATA_W{1'b0}};

        // core drive
        core_clear_acc   <= 1'b0;
        core_in_valid    <= 1'b0;
        core_a_west      <= {ABUS_W{1'b0}};
        core_b_north     <= {ABUS_W{1'b0}};
        wr_tmp           <= 32'h0;
    end else begin
        // default pulse clear
        start_req      <= 1'b0;
        irq_ack_req    <= 1'b0;

        // default core drive
        core_clear_acc <= 1'b0;
        core_in_valid  <= 1'b0;
        core_a_west    <= {ABUS_W{1'b0}};
        core_b_north   <= {ABUS_W{1'b0}};

        // -------------------------
        // AXI-Lite write channel
        // -------------------------
        if (aw_hs) begin
            aw_seen    <= 1'b1;
            awaddr_reg <= s_axi_awaddr;
        end
        if (w_hs) begin
            w_seen     <= 1'b1;
            wdata_reg  <= s_axi_wdata;
            wstrb_reg  <= s_axi_wstrb;
        end

        if (aw_seen && w_seen && !bvalid_reg) begin
            case (awaddr_reg[7:2])
                6'h00: begin
                    if (wdata_reg[0]) start_req <= 1'b1;  // start pulse
                    if (wdata_reg[2]) irq_ack_req <= 1'b1; // irq_ack pulse
                end
                6'h01: begin
                    wr_tmp = apply_wstrb({16'h0, k_iter_reg}, wdata_reg, wstrb_reg);
                    k_iter_reg  <= wr_tmp[15:0];
                end
                6'h02: begin
                    wr_tmp = apply_wstrb({{(32-LOCAL_AW){1'b0}}, a_base_reg}, wdata_reg, wstrb_reg);
                    a_base_reg  <= wr_tmp[LOCAL_AW-1:0];
                end
                6'h03: begin
                    wr_tmp = apply_wstrb({{(32-LOCAL_AW){1'b0}}, b_base_reg}, wdata_reg, wstrb_reg);
                    b_base_reg  <= wr_tmp[LOCAL_AW-1:0];
                end
                6'h04: begin
                    wr_tmp = apply_wstrb({{(32-LOCAL_AW){1'b0}}, out_base_reg}, wdata_reg, wstrb_reg);
                    out_base_reg<= wr_tmp[LOCAL_AW-1:0];
                end
                6'h05: begin
                    wr_tmp = apply_wstrb({16'h0, drain_cycles_reg}, wdata_reg, wstrb_reg);
                    drain_cycles_reg<= wr_tmp[15:0];
                end
                6'h06: begin
                    wr_tmp = apply_wstrb({31'h0, irq_en_reg}, wdata_reg, wstrb_reg);
                    irq_en_reg  <= wr_tmp[0];
                end
                default: begin
                    wr_tmp <= 32'h0;
                end
            endcase

            bvalid_reg <= 1'b1;
            aw_seen    <= 1'b0;
            w_seen     <= 1'b0;
        end

        if (bvalid_reg && b_hs)
            bvalid_reg <= 1'b0;

        // -------------------------
        // AXI-Lite read channel
        // -------------------------
        if (ar_hs) begin
            rdata_reg  <= csr_read_data;
            rvalid_reg <= 1'b1;
        end else if (rvalid_reg && r_hs) begin
            rvalid_reg <= 1'b0;
        end

        // clear irq/done by ack
        if (irq_ack_req) begin
            done_reg        <= 1'b0;
            irq_pending_reg <= 1'b0;
        end

        // -------------------------
        // control FSM
        // -------------------------
        case (st_reg)
            ST_IDLE: begin
                if (start_req) begin
                    done_reg        <= 1'b0;
                    irq_pending_reg <= 1'b0;
                    k_idx_reg       <= 16'd0;
                    t_idx_reg       <= 3'd0;
                    out_idx_reg     <= 5'd0;
                    st_reg          <= ST_CLR;
                end
            end

            ST_CLR: begin
                core_clear_acc <= 1'b1;
                st_reg <= ST_REQ;
            end

            ST_REQ: begin
                core_in_valid <= 1'b1;
                if (t_idx_reg < 3'd4) begin
                    row_val_q <= $signed(rd0_data[NPU_DATA_W-1:0]);
                    col_val_q <= $signed(rd1_data[NPU_DATA_W-1:0]);
                    core_a_west[t_idx_reg*VEC_W +: VEC_W]  <= scalar_to_vec($signed(rd0_data[NPU_DATA_W-1:0]));
                    core_b_north[t_idx_reg*VEC_W +: VEC_W] <= scalar_to_vec($signed(rd1_data[NPU_DATA_W-1:0]));
                end else begin
                    row_val_q <= {NPU_DATA_W{1'b0}};
                    col_val_q <= {NPU_DATA_W{1'b0}};
                end

                if (t_idx_reg == 3'd6) begin
                    if ((k_idx_reg + 16'd1) < k_iter_reg) begin
                        k_idx_reg <= k_idx_reg + 16'd1;
                        t_idx_reg <= 3'd0;
                        st_reg    <= ST_REQ;
                    end else begin
                        drain_cnt_reg <= drain_cycles_reg;
                        st_reg        <= ST_DRAIN;
                    end
                end else begin
                    t_idx_reg <= t_idx_reg + 3'd1;
                    st_reg    <= ST_REQ;
                end
            end

            ST_INJ: begin
                // 兼容保留状态（当前流程不进入该状态）
                st_reg <= ST_REQ;
            end

            ST_DRAIN: begin
                if (drain_cnt_reg == 16'd0) begin
                    out_idx_reg <= 5'd0;
                    st_reg      <= ST_WRITE;
                end else begin
                    drain_cnt_reg <= drain_cnt_reg - 16'd1;
                end
            end

            ST_WRITE: begin
                if (out_idx_reg == 5'd15) begin
                    done_reg <= 1'b1;
                    if (irq_en_reg)
                        irq_pending_reg <= 1'b1;
                    st_reg <= ST_IDLE;
                end else begin
                    out_idx_reg <= out_idx_reg + 5'd1;
                end
            end

            default: begin
                st_reg <= ST_IDLE;
            end
        endcase
    end
end

endmodule
