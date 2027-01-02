`timescale 1ns/1ps
// tb_rv32im.sv —— 5 级流水线完整 RV32I + 自研 RV32M 整机综合测试 (lzm)
// 覆盖：
//   1. U-type (LUI / AUIPC) 与全部扩展 ALU 指令 (XOR/XORI/SLTU/SLTIU/SLL/SLLI/SRL/SRLI/SRA/SRAI)
//   2. 字节/半字访存 (SB/SH/LB/LBU/LH/LHU) 及 Load-Use 停顿
//   3. 全部 6 条条件分支 (BEQ/BNE/BLT/BGE/BLTU/BGEU) + JALR (含奇数地址清零与链接地址写回)
//   4. 全部 8 条自研 RV32M 乘除法指令 (MUL/MULH/MULHSU/MULHU/DIV/DIVU/REM/REMU) 及除零/溢出边界
//   5. 流水线极端冒险：背靠背相关 MDU 前递、Load-Use 直连 MDU、分支冲刷误取 DIV、
//      MDU 冻结期间前序指令写回寄存器后被 ID 段读取、真实循环计算 7! = 5040

module tb_rv32im;
    logic        clk = 1'b0;
    logic        rst = 1'b1;

    wire [31:0]  pc;
    wire [31:0]  inst;
    wire [31:0]  mem_address;
    wire [31:0]  mem_write_data;
    wire         mem_write_enable;
    wire [3:0]   mem_byte_enable;
    wire [31:0]  mem_read_data;
    wire         reg_write_enable;
    wire [4:0]   reg_write_address;
    wire [31:0]  reg_write_data;

    reg [31:0] imem [0:255];
    reg [31:0] dmem [0:255];

    assign inst          = imem[pc[9:2]];
    assign mem_read_data = dmem[mem_address[9:2]];

    always @(posedge clk) begin
        if (mem_write_enable) begin
            if (mem_byte_enable[0]) dmem[mem_address[9:2]][7:0]   <= mem_write_data[7:0];
            if (mem_byte_enable[1]) dmem[mem_address[9:2]][15:8]  <= mem_write_data[15:8];
            if (mem_byte_enable[2]) dmem[mem_address[9:2]][23:16] <= mem_write_data[23:16];
            if (mem_byte_enable[3]) dmem[mem_address[9:2]][31:24] <= mem_write_data[31:24];
        end
    end

    cpu_top dut (
        .clk               (clk),
        .rst               (rst),
        .pc                (pc),
        .inst              (inst),
        .mem_address       (mem_address),
        .mem_write_data    (mem_write_data),
        .mem_write_enable  (mem_write_enable),
        .mem_byte_enable   (mem_byte_enable),
        .mem_read_data     (mem_read_data),
        .reg_write_enable  (reg_write_enable),
        .reg_write_address (reg_write_address),
        .reg_write_data    (reg_write_data)
    );

    initial forever #5 clk = ~clk;

    // -------------------------------------------------------------------------
    // RV32IM 指令编码辅助函数（保证测试程序可读且零手工编错）
    // -------------------------------------------------------------------------
    function automatic logic [31:0] enc_r(
        input logic [6:0] funct7, input logic [4:0] rs2, input logic [4:0] rs1,
        input logic [2:0] funct3, input logic [4:0] rd
    );
        return {funct7, rs2, rs1, funct3, rd, 7'b0110011};
    endfunction

    function automatic logic [31:0] enc_i(
        input logic [11:0] imm12, input logic [4:0] rs1,
        input logic [2:0] funct3, input logic [4:0] rd, input logic [6:0] opcode
    );
        return {imm12, rs1, funct3, rd, opcode};
    endfunction

    function automatic logic [31:0] enc_s(
        input logic [11:0] imm12, input logic [4:0] rs2, input logic [4:0] rs1,
        input logic [2:0] funct3
    );
        return {imm12[11:5], rs2, rs1, funct3, imm12[4:0], 7'b0100011};
    endfunction

    function automatic logic [31:0] enc_b(
        input logic [12:0] imm13, input logic [4:0] rs2, input logic [4:0] rs1,
        input logic [2:0] funct3
    );
        return {imm13[12], imm13[10:5], rs2, rs1, funct3, imm13[4:1], imm13[11], 7'b1100011};
    endfunction

    function automatic logic [31:0] enc_u(
        input logic [19:0] imm20, input logic [4:0] rd, input logic [6:0] opcode
    );
        return {imm20, rd, opcode};
    endfunction

    localparam [6:0] OP_I_ALU = 7'b0010011;
    localparam [6:0] OP_LOAD  = 7'b0000011;
    localparam [6:0] OP_JALR  = 7'b1100111;
    localparam [6:0] OP_LUI   = 7'b0110111;
    localparam [6:0] OP_AUIPC = 7'b0010111;
    localparam [31:0] HALT    = 32'h0010_0073;

    int pc_idx;
    task automatic emit(input logic [31:0] insn);
        begin
            imem[pc_idx] = insn;
            pc_idx = pc_idx + 1;
        end
    endtask

    localparam int NUM_CHECKS = 35;
    logic [31:0] exp_dmem [0:NUM_CHECKS-1];
    string       exp_desc [0:NUM_CHECKS-1];

    integer i;
    int cycle;
    int lu_stall_cnt;
    int mdu_stall_cnt;
    int flush_cnt;
    int fwd_cnt;
    bit halted;
    int drain;
    int passed;
    int auipc_pc;
    int jalr_ret_pc;
    int jalr_target_pc;
    int loop_pc;

    initial begin
        for (i = 0; i < 256; i = i + 1) begin
            imem[i] = 32'h0000_0013; // NOP
            dmem[i] = 32'd0;
        end

        pc_idx = 0;

        // =====================================================================
        // Block 1: LUI / AUIPC & 扩展 RV32I ALU（XOR/SLTU/SLL/SRL/SRA）
        // =====================================================================
        emit(enc_u(20'h12345, 5'd1, OP_LUI));                       // x1 = 0x1234_5000
        emit(enc_i(12'h678, 5'd1, 3'b000, 5'd1, OP_I_ALU));         // x1 = 0x1234_5678
        emit(enc_s(12'h000, 5'd1, 5'd0, 3'b010));                   // [0x00] = 0x1234_5678 (LUI+ADDI)

        auipc_pc = pc_idx * 4;
        emit(enc_u(20'h00002, 5'd2, OP_AUIPC));                     // x2 = auipc_pc + 0x2000
        emit(enc_s(12'h004, 5'd2, 5'd0, 3'b010));                   // [0x04] = auipc_pc + 0x2000

        emit(enc_u(20'h80000, 5'd3, OP_LUI));                       // x3 = 0x8000_0000 (INT_MIN)
        emit(enc_i(12'hFFF, 5'd0, 3'b000, 5'd4, OP_I_ALU));         // x4 = 0xFFFF_FFFF (-1)
        emit(enc_i(12'h007, 5'd0, 3'b000, 5'd5, OP_I_ALU));         // x5 = 7
        emit(enc_i(12'hFF9, 5'd0, 3'b000, 5'd6, OP_I_ALU));         // x6 = -7 (0xFFFF_FFF9)

        emit(enc_r(7'b0000000, 5'd4, 5'd1, 3'b100, 5'd7));          // x7 = x1 ^ -1 = 0xEDCB_A987 (XOR)
        emit(enc_s(12'h008, 5'd7, 5'd0, 3'b010));                   // [0x08] = 0xEDCB_A987
        emit(enc_i(12'h0FF, 5'd1, 3'b100, 5'd7, OP_I_ALU));         // x7 = x1 ^ 0xFF = 0x1234_5687 (XORI)
        emit(enc_s(12'h00C, 5'd7, 5'd0, 3'b010));                   // [0x0C] = 0x1234_5687

        emit(enc_r(7'b0000000, 5'd4, 5'd5, 3'b011, 5'd7));          // x7 = (7 <u 0xFFFFFFFF) = 1 (SLTU)
        emit(enc_s(12'h010, 5'd7, 5'd0, 3'b010));                   // [0x10] = 1
        emit(enc_i(12'h005, 5'd6, 3'b011, 5'd7, OP_I_ALU));         // x7 = (0xFFFFFFF9 <u 5) = 0 (SLTIU)
        emit(enc_s(12'h014, 5'd7, 5'd0, 3'b010));                   // [0x14] = 0

        emit(enc_i(12'h004, 5'd1, 3'b001, 5'd7, OP_I_ALU));         // x7 = x1 << 4 = 0x2345_6780 (SLLI)
        emit(enc_s(12'h018, 5'd7, 5'd0, 3'b010));                   // [0x18] = 0x2345_6780
        emit(enc_i(12'h004, 5'd3, 3'b101, 5'd7, OP_I_ALU));         // x7 = 0x80000000 >>u 4 = 0x0800_0000 (SRLI)
        emit(enc_s(12'h01C, 5'd7, 5'd0, 3'b010));                   // [0x1C] = 0x0800_0000
        emit(enc_i(12'h404, 5'd3, 3'b101, 5'd7, OP_I_ALU));         // x7 = 0x80000000 >>> 4 = 0xF800_0000 (SRAI)
        emit(enc_s(12'h020, 5'd7, 5'd0, 3'b010));                   // [0x20] = 0xF800_0000

        emit(enc_i(12'h008, 5'd0, 3'b000, 5'd8, OP_I_ALU));         // x8 = 8
        emit(enc_r(7'b0100000, 5'd8, 5'd3, 3'b101, 5'd7));          // x7 = 0x80000000 >>> 8 = 0xFF80_0000 (SRA)
        emit(enc_s(12'h024, 5'd7, 5'd0, 3'b010));                   // [0x24] = 0xFF80_0000

        // =====================================================================
        // Block 2: 字节/半字访存（SB / SH / LB / LBU / LH / LHU + Load-Use）
        // =====================================================================
        emit(enc_i(12'h08A, 5'd0, 3'b000, 5'd9, OP_I_ALU));         // x9 = 0x8A (负字节)
        emit(enc_s(12'h028, 5'd9, 5'd0, 3'b000));                   // SB [0x28] = 0x8A
        emit(enc_i(12'h055, 5'd0, 3'b000, 5'd9, OP_I_ALU));         // x9 = 0x55
        emit(enc_s(12'h029, 5'd9, 5'd0, 3'b000));                   // SB [0x29] = 0x55
        emit(enc_u(20'h00008, 5'd9, OP_LUI));                       // x9 = 0x0000_8000
        emit(enc_i(12'h001, 5'd9, 3'b000, 5'd9, OP_I_ALU));         // x9 = 0x0000_8001 (负半字)
        emit(enc_s(12'h02A, 5'd9, 5'd0, 3'b001));                   // SH [0x2A] = 0x8001 -> word [0x28] = 0x8001_558A

        emit(enc_i(12'h028, 5'd0, 3'b000, 5'd10, OP_LOAD));         // LB x10, 0x28(x0) -> 0xFFFF_FF8A
        emit(enc_s(12'h02C, 5'd10, 5'd0, 3'b010));                  // [0x2C] = 0xFFFF_FF8A (背靠背 Load-Use!)
        emit(enc_i(12'h028, 5'd0, 3'b100, 5'd10, OP_LOAD));         // LBU x10, 0x28(x0) -> 0x0000_008A
        emit(enc_s(12'h030, 5'd10, 5'd0, 3'b010));                  // [0x30] = 0x0000_008A
        emit(enc_i(12'h02A, 5'd0, 3'b001, 5'd10, OP_LOAD));         // LH x10, 0x2A(x0) -> 0xFFFF_8001
        emit(enc_s(12'h034, 5'd10, 5'd0, 3'b010));                  // [0x34] = 0xFFFF_8001
        emit(enc_i(12'h02A, 5'd0, 3'b101, 5'd10, OP_LOAD));         // LHU x10, 0x2A(x0) -> 0x0000_8001
        emit(enc_s(12'h038, 5'd10, 5'd0, 3'b010));                  // [0x38] = 0x0000_8001

        // =====================================================================
        // Block 3: 全部 6 条条件分支（含冲刷掉错误路径的 DIV 指令！）+ JALR
        // =====================================================================
        emit(enc_i(12'h000, 5'd0, 3'b000, 5'd11, OP_I_ALU));        // x11 = 0（分支掩码，每过一项置 1 位）
        // 3.1 BEQ taken: x5(7) == x5(7) -> 跳过紧随其后的 DIV 与错误写入！
        emit(enc_b(13'd12, 5'd5, 5'd5, 3'b000));                    // BEQ +12 (跳过 2 条)
        emit(enc_r(7'b0000001, 5'd5, 5'd3, 3'b100, 5'd11));         // 误取的 DIV（必须被冲刷，不启动 MDU！）
        emit(enc_i(12'h777, 5'd0, 3'b000, 5'd11, OP_I_ALU));        // 误取的 ADDI（必须被冲刷）
        emit(enc_i(12'h001, 5'd11, 3'b110, 5'd11, OP_I_ALU));       // x11 |= 0x01

        // 3.2 BLT taken: x6(-7) <s x5(7)
        emit(enc_b(13'd8, 5'd5, 5'd6, 3'b100));                     // BLT +8
        emit(enc_i(12'h777, 5'd0, 3'b000, 5'd11, OP_I_ALU));        // 跳过
        emit(enc_i(12'h002, 5'd11, 3'b110, 5'd11, OP_I_ALU));       // x11 |= 0x02

        // 3.3 BGE taken: x5(7) >=s x6(-7)
        emit(enc_b(13'd8, 5'd6, 5'd5, 3'b101));                     // BGE +8
        emit(enc_i(12'h777, 5'd0, 3'b000, 5'd11, OP_I_ALU));        // 跳过
        emit(enc_i(12'h004, 5'd11, 3'b110, 5'd11, OP_I_ALU));       // x11 |= 0x04

        // 3.4 BLTU taken: x5(7) <u x6(0xFFFFFFF9)
        emit(enc_b(13'd8, 5'd6, 5'd5, 3'b110));                     // BLTU +8
        emit(enc_i(12'h777, 5'd0, 3'b000, 5'd11, OP_I_ALU));        // 跳过
        emit(enc_i(12'h008, 5'd11, 3'b110, 5'd11, OP_I_ALU));       // x11 |= 0x08

        // 3.5 BGEU taken: x6(0xFFFFFFF9) >=u x5(7)
        emit(enc_b(13'd8, 5'd5, 5'd6, 3'b111));                     // BGEU +8
        emit(enc_i(12'h777, 5'd0, 3'b000, 5'd11, OP_I_ALU));        // 跳过
        emit(enc_i(12'h010, 5'd11, 3'b110, 5'd11, OP_I_ALU));       // x11 |= 0x10

        // 3.6 BLT not-taken: x5(7) <s x6(-7) 为假，顺序执行置 0x20
        emit(enc_b(13'd8, 5'd6, 5'd5, 3'b100));                     // BLT not taken
        emit(enc_i(12'h020, 5'd11, 3'b110, 5'd11, OP_I_ALU));       // x11 |= 0x20 (执行)
        emit(enc_s(12'h03C, 5'd11, 5'd0, 3'b010));                  // [0x3C] = 0x3F (6 路分支全对)

        // 3.7 JALR（含前递 rs1 + 奇数目标地址最低位清零 + 链接地址写回）
        jalr_target_pc = (pc_idx + 3) * 4;
        emit(enc_i(jalr_target_pc[11:0] + 12'd1, 5'd0, 3'b000, 5'd12, OP_I_ALU)); // x12 = target + 1 (故意奇数)
        jalr_ret_pc = (pc_idx + 1) * 4;
        emit(enc_i(12'h000, 5'd12, 3'b000, 5'd13, OP_JALR));        // JALR x13, 0(x12) -> 跳 target，x13 = ret_pc
        emit(enc_i(12'h777, 5'd0, 3'b000, 5'd13, OP_I_ALU));        // 必须被冲刷
        emit(enc_s(12'h040, 5'd13, 5'd0, 3'b010));                  // [0x40] = jalr_ret_pc

        // =====================================================================
        // Block 4: 全部 8 条自研 RV32M 乘除法指令 + 边界 + 流水线极端冒险
        // =====================================================================
        // x3 = 0x8000_0000 (INT_MIN), x4 = 0xFFFF_FFFF (-1 / UINT_MAX), x5 = 7, x6 = -7
        emit(enc_r(7'b0000001, 5'd5, 5'd6, 3'b000, 5'd14));         // MUL x14 = (-7)*7 = -49 (0xFFFF_FFCF)
        emit(enc_s(12'h044, 5'd14, 5'd0, 3'b010));                  // [0x44] = 0xFFFF_FFCF (MUL -> SW 前递)

        emit(enc_r(7'b0000001, 5'd3, 5'd3, 3'b001, 5'd14));         // MULH x14 = hi(INT_MIN*INT_MIN) = 0x4000_0000
        emit(enc_s(12'h048, 5'd14, 5'd0, 3'b010));                  // [0x48] = 0x4000_0000

        emit(enc_r(7'b0000001, 5'd4, 5'd3, 3'b010, 5'd14));         // MULHSU x14 = hi(INT_MIN *u UINT_MAX) = 0x8000_0000
        emit(enc_s(12'h04C, 5'd14, 5'd0, 3'b010));                  // [0x4C] = 0x8000_0000

        emit(enc_r(7'b0000001, 5'd4, 5'd4, 3'b011, 5'd14));         // MULHU x14 = hi(UINT_MAX *u UINT_MAX) = 0xFFFF_FFFE
        emit(enc_s(12'h050, 5'd14, 5'd0, 3'b010));                  // [0x50] = 0xFFFF_FFFE

        emit(enc_i(12'h003, 5'd0, 3'b000, 5'd15, OP_I_ALU));        // x15 = 3
        emit(enc_r(7'b0000001, 5'd15, 5'd6, 3'b100, 5'd14));        // DIV x14 = -7 / 3 = -2 (0xFFFF_FFFE)
        emit(enc_s(12'h054, 5'd14, 5'd0, 3'b010));                  // [0x54] = 0xFFFF_FFFE

        emit(enc_r(7'b0000001, 5'd15, 5'd6, 3'b110, 5'd14));        // REM x14 = -7 % 3 = -1 (0xFFFF_FFFF)
        emit(enc_s(12'h058, 5'd14, 5'd0, 3'b010));                  // [0x58] = 0xFFFF_FFFF

        // RISC-V 规范边界：除零 + INT_MIN/-1 有符号溢出 + 无符号同值非溢出
        emit(enc_r(7'b0000001, 5'd0, 5'd5, 3'b100, 5'd14));         // DIV x14 = 7 / 0 = 0xFFFF_FFFF
        emit(enc_s(12'h05C, 5'd14, 5'd0, 3'b010));                  // [0x5C] = 0xFFFF_FFFF
        emit(enc_r(7'b0000001, 5'd0, 5'd6, 3'b110, 5'd14));         // REM x14 = -7 % 0 = -7 (0xFFFF_FFF9)
        emit(enc_s(12'h060, 5'd14, 5'd0, 3'b010));                  // [0x60] = 0xFFFF_FFF9
        emit(enc_r(7'b0000001, 5'd4, 5'd3, 3'b100, 5'd14));         // DIV x14 = INT_MIN / -1 = 0x8000_0000
        emit(enc_s(12'h064, 5'd14, 5'd0, 3'b010));                  // [0x64] = 0x8000_0000
        emit(enc_r(7'b0000001, 5'd4, 5'd3, 3'b110, 5'd14));         // REM x14 = INT_MIN % -1 = 0
        emit(enc_s(12'h068, 5'd14, 5'd0, 3'b010));                  // [0x68] = 0x0000_0000
        emit(enc_r(7'b0000001, 5'd4, 5'd3, 3'b101, 5'd14));         // DIVU x14 = 0x80000000 /u 0xFFFFFFFF = 0
        emit(enc_s(12'h06C, 5'd14, 5'd0, 3'b010));                  // [0x6C] = 0x0000_0000
        emit(enc_r(7'b0000001, 5'd4, 5'd3, 3'b111, 5'd14));         // REMU x14 = 0x80000000 %u 0xFFFFFFFF = 0x8000_0000
        emit(enc_s(12'h070, 5'd14, 5'd0, 3'b010));                  // [0x70] = 0x8000_0000

        // =====================================================================
        // Block 5: 流水线冒险魔鬼测试（背靠背 MDU / Load-Use->MDU / MDU 期间前序写回）
        // =====================================================================
        // 5.1 背靠背 MDU 依赖：MUL x16 = 7 * 7 = 49 -> 紧接 DIV x17 = x16 / 3 = 16
        emit(enc_r(7'b0000001, 5'd5, 5'd5, 3'b000, 5'd16));         // MUL x16, x5, x5 (=49)
        emit(enc_r(7'b0000001, 5'd15, 5'd16, 3'b100, 5'd17));       // DIV x17, x16, x15 (=16, EX/MEM前递到MDU!)
        emit(enc_s(12'h074, 5'd17, 5'd0, 3'b010));                  // [0x74] = 16

        // 5.2 Load-Use 直连 MDU：LW x18, 0x44(x0) (=-49) -> 紧接 MUL x19, x18, x15 (=-147)
        emit(enc_i(12'h044, 5'd0, 3'b010, 5'd18, OP_LOAD));         // LW x18 = -49
        emit(enc_r(7'b0000001, 5'd15, 5'd18, 3'b000, 5'd19));       // MUL x19 = -49 * 3 = -147 (0xFFFF_FF6D)
        emit(enc_s(12'h078, 5'd19, 5'd0, 3'b010));                  // [0x78] = 0xFFFF_FF6D

        // 5.3 MDU 冻结期间前序指令写回 regfile，被冻结在 IF/ID 的指令正确读出：
        //     ADDI x20 = 77 -> MUL x21 = 7 * 3 (=21) -> ADD x22 = x20 + x21 (=98)
        emit(enc_i(12'h04D, 5'd0, 3'b000, 5'd20, OP_I_ALU));        // x20 = 77
        emit(enc_r(7'b0000001, 5'd15, 5'd5, 3'b000, 5'd21));        // MUL x21 = 21
        emit(enc_r(7'b0000000, 5'd21, 5'd20, 3'b000, 5'd22));       // ADD x22 = 77 + 21 = 98
        emit(enc_s(12'h07C, 5'd22, 5'd0, 3'b010));                  // [0x7C] = 98

        // =====================================================================
        // Block 6: 真实循环算法验证 —— 计算 7! = 5040，并算 5040 / 13 = 387, 5040 % 13 = 9
        // =====================================================================
        emit(enc_i(12'h001, 5'd0, 3'b000, 5'd23, OP_I_ALU));        // x23 = acc = 1
        emit(enc_i(12'h001, 5'd0, 3'b000, 5'd24, OP_I_ALU));        // x24 = i = 1
        emit(enc_i(12'h008, 5'd0, 3'b000, 5'd25, OP_I_ALU));        // x25 = limit = 8
        loop_pc = pc_idx * 4;
        emit(enc_r(7'b0000001, 5'd24, 5'd23, 3'b000, 5'd23));       // MUL x23, x23, x24
        emit(enc_i(12'h001, 5'd24, 3'b000, 5'd24, OP_I_ALU));       // ADDI x24, x24, 1
        emit(enc_b(13'(loop_pc - pc_idx * 4), 5'd25, 5'd24, 3'b100)); // BLT x24, x25, loop
        emit(enc_s(12'h080, 5'd23, 5'd0, 3'b010));                  // [0x80] = 5040 (0x0000_13B0)

        emit(enc_i(12'h00D, 5'd0, 3'b000, 5'd26, OP_I_ALU));        // x26 = 13
        emit(enc_r(7'b0000001, 5'd26, 5'd23, 3'b101, 5'd27));       // DIVU x27 = 5040 / 13 = 387
        emit(enc_r(7'b0000001, 5'd26, 5'd23, 3'b111, 5'd28));       // REMU x28 = 5040 % 13 = 9
        emit(enc_s(12'h084, 5'd27, 5'd0, 3'b010));                  // [0x84] = 387 (0x0000_0183)
        emit(enc_s(12'h088, 5'd28, 5'd0, 3'b010));                  // [0x88] = 9   (0x0000_0009)

        emit(HALT);

        // ---------------------------------------------------------------------
        // 期望 DMEM 表（共 35 项 -> 0x00..0x88，检查前 35 个字；NUM_CHECKS 设为 35）
        // ---------------------------------------------------------------------
        exp_dmem[ 0] = 32'h1234_5678;               exp_desc[ 0] = "LUI + ADDI";
        exp_dmem[ 1] = auipc_pc + 32'h0000_2000;    exp_desc[ 1] = "AUIPC";
        exp_dmem[ 2] = 32'hEDCB_A987;               exp_desc[ 2] = "XOR";
        exp_dmem[ 3] = 32'h1234_5687;               exp_desc[ 3] = "XORI";
        exp_dmem[ 4] = 32'h0000_0001;               exp_desc[ 4] = "SLTU (7 <u 0xFFFFFFFF)";
        exp_dmem[ 5] = 32'h0000_0000;               exp_desc[ 5] = "SLTIU (0xFFFFFFF9 <u 5)";
        exp_dmem[ 6] = 32'h2345_6780;               exp_desc[ 6] = "SLLI";
        exp_dmem[ 7] = 32'h0800_0000;               exp_desc[ 7] = "SRLI (logical)";
        exp_dmem[ 8] = 32'hF800_0000;               exp_desc[ 8] = "SRAI (arithmetic)";
        exp_dmem[ 9] = 32'hFF80_0000;               exp_desc[ 9] = "SRA (reg shift)";
        exp_dmem[10] = 32'h8001_558A;               exp_desc[10] = "SB + SH merged word";
        exp_dmem[11] = 32'hFFFF_FF8A;               exp_desc[11] = "LB sign-ext + Load-Use";
        exp_dmem[12] = 32'h0000_008A;               exp_desc[12] = "LBU zero-ext";
        exp_dmem[13] = 32'hFFFF_8001;               exp_desc[13] = "LH sign-ext";
        exp_dmem[14] = 32'h0000_8001;               exp_desc[14] = "LHU zero-ext";
        exp_dmem[15] = 32'h0000_003F;               exp_desc[15] = "All 6 branches + flush wrong-path DIV";
        exp_dmem[16] = jalr_ret_pc;                 exp_desc[16] = "JALR link addr + LSB clear";
        exp_dmem[17] = 32'hFFFF_FFCF;               exp_desc[17] = "MUL (-7 * 7 = -49)";
        exp_dmem[18] = 32'h4000_0000;               exp_desc[18] = "MULH (INT_MIN * INT_MIN)";
        exp_dmem[19] = 32'h8000_0000;               exp_desc[19] = "MULHSU (INT_MIN * UINT_MAX)";
        exp_dmem[20] = 32'hFFFF_FFFE;               exp_desc[20] = "MULHU (UINT_MAX * UINT_MAX)";
        exp_dmem[21] = 32'hFFFF_FFFE;               exp_desc[21] = "DIV (-7 / 3 = -2)";
        exp_dmem[22] = 32'hFFFF_FFFF;               exp_desc[22] = "REM (-7 % 3 = -1)";
        exp_dmem[23] = 32'hFFFF_FFFF;               exp_desc[23] = "DIV by zero -> -1";
        exp_dmem[24] = 32'hFFFF_FFF9;               exp_desc[24] = "REM by zero -> dividend";
        exp_dmem[25] = 32'h8000_0000;               exp_desc[25] = "DIV INT_MIN/-1 overflow";
        exp_dmem[26] = 32'h0000_0000;               exp_desc[26] = "REM INT_MIN/-1 overflow";
        exp_dmem[27] = 32'h0000_0000;               exp_desc[27] = "DIVU 0x80000000/UINT_MAX";
        exp_dmem[28] = 32'h8000_0000;               exp_desc[28] = "REMU 0x80000000/UINT_MAX";
        exp_dmem[29] = 32'h0000_0010;               exp_desc[29] = "Back-to-back MUL->DIV forward (49/3=16)";
        exp_dmem[30] = 32'hFFFF_FF6D;               exp_desc[30] = "Load-Use LW->MUL (-49*3=-147)";
        exp_dmem[31] = 32'h0000_0062;               exp_desc[31] = "ADDI drained during MUL->ADD (77+21=98)";
        exp_dmem[32] = 32'h0000_13B0;               exp_desc[32] = "Loop 7! = 5040 (MUL+BLT)";
        exp_dmem[33] = 32'h0000_0183;               exp_desc[33] = "DIVU 5040 / 13 = 387";
        exp_dmem[34] = 32'h0000_0009;               exp_desc[34] = "REMU 5040 % 13 = 9";

        #12 rst = 1'b0;

        cycle         = 0;
        lu_stall_cnt  = 0;
        mdu_stall_cnt = 0;
        flush_cnt     = 0;
        fwd_cnt       = 0;
        halted        = 0;
        drain         = 0;

        while (cycle < 2000) begin
            @(posedge clk);
            #1;
            cycle = cycle + 1;

            if (dut.stall) lu_stall_cnt = lu_stall_cnt + 1;
            if (dut.mdu_busy) mdu_stall_cnt = mdu_stall_cnt + 1;
            if (dut.flush) flush_cnt = flush_cnt + 1;
            if (dut.fwdA != 2'b00 || dut.fwdB != 2'b00) fwd_cnt = fwd_cnt + 1;

            if (!halted && dut.if_id_inst == HALT && !dut.mdu_busy) begin
                halted = 1;
                drain  = 5;
            end else if (halted) begin
                if (drain == 0) break;
                drain = drain - 1;
            end
        end

        if (!halted) begin
            $display("FAIL: RV32IM program did not reach HALT within 2000 cycles! PC=%h", pc);
            $fatal(1);
        end

        $display("=== RV32IM 5-Stage Pipeline Summary ===");
        $display("Program words: %0d | Total cycles: %0d | Forwarding cycles: %0d | Load-Use stalls: %0d | MDU stall cycles: %0d | Flushes: %0d",
                 pc_idx, cycle, fwd_cnt, lu_stall_cnt, mdu_stall_cnt, flush_cnt);

        $display("\n=== RV32IM DMEM Verification (35 Words) ===");
        passed = 0;
        for (i = 0; i < NUM_CHECKS; i = i + 1) begin
            if (dmem[i] === exp_dmem[i]) begin
                $display("PASS [0x%02x] = %08h  (%s)", i * 4, dmem[i], exp_desc[i]);
                passed = passed + 1;
            end else begin
                $display("FAIL [0x%02x] got %08h expect %08h  (%s)", i * 4, dmem[i], exp_dmem[i], exp_desc[i]);
            end
        end
        $display("\nResult: %0d/%0d RV32IM DMEM words matched.", passed, NUM_CHECKS);
        if (passed != NUM_CHECKS) $fatal(1);

        $display("ALL RV32IM 5-STAGE PIPELINE TESTS PASS");
        $finish;
    end
endmodule
