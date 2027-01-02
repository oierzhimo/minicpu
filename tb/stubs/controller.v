`timescale 1ns/1ps
// tb/stubs/controller.v —— 完整 RV32I + RV32M 译码控制器
// 对齐 docs/interface-v2.md 并向后兼容扩展：
//   - alu_src_a[1:0]: 00=rs1, 01=pc(AUIPC), 10=0(LUI)
//   - jalr:           1=JALR (跳转目标为 (rs1+imm)&~1)
//   - is_mdu:         1=RV32M 乘除法指令 (opcode=0110011, funct7=0000001)

module controller (
    input  wire [31:0] inst,
    output reg         reg_write,
    output reg         alu_src,
    output reg  [1:0]  alu_src_a,
    output reg  [3:0]  alu_ctrl,
    output reg         mem_write,
    output reg  [1:0]  result_src,
    output reg         branch,
    output reg         jump,
    output reg         jalr,
    output reg         is_mdu
);
    wire [6:0] opcode = inst[6:0];
    wire [2:0] funct3 = inst[14:12];
    wire [6:0] funct7 = inst[31:25];

    localparam [6:0] OP_R      = 7'b0110011;
    localparam [6:0] OP_I_ALU  = 7'b0010011;
    localparam [6:0] OP_LOAD   = 7'b0000011;
    localparam [6:0] OP_STORE  = 7'b0100011;
    localparam [6:0] OP_BRANCH = 7'b1100011;
    localparam [6:0] OP_JAL    = 7'b1101111;
    localparam [6:0] OP_JALR   = 7'b1100111;
    localparam [6:0] OP_LUI    = 7'b0110111;
    localparam [6:0] OP_AUIPC  = 7'b0010111;

    always @(*) begin
        // 默认全部置 0（含气泡 32'd0 与 halt 0x00100073）
        reg_write  = 1'b0;
        alu_src    = 1'b0;
        alu_src_a  = 2'b00;
        alu_ctrl   = 4'd0;
        mem_write  = 1'b0;
        result_src = 2'b00;
        branch     = 1'b0;
        jump       = 1'b0;
        jalr       = 1'b0;
        is_mdu     = 1'b0;

        case (opcode)
            OP_R: begin
                reg_write  = 1'b1;
                alu_src    = 1'b0;
                result_src = 2'b00;
                if (funct7 == 7'b0000001) begin
                    // RV32M：MUL/MULH/MULHSU/MULHU/DIV/DIVU/REM/REMU，由 EX 段 mdu 按 funct3 执行
                    is_mdu = 1'b1;
                end else begin
                    case (funct3)
                        3'b000: alu_ctrl = funct7[5] ? 4'd1 : 4'd0; // SUB : ADD
                        3'b001: alu_ctrl = 4'd7;                    // SLL
                        3'b010: alu_ctrl = 4'd4;                    // SLT
                        3'b011: alu_ctrl = 4'd6;                    // SLTU
                        3'b100: alu_ctrl = 4'd5;                    // XOR
                        3'b101: alu_ctrl = funct7[5] ? 4'd9 : 4'd8; // SRA : SRL
                        3'b110: alu_ctrl = 4'd3;                    // OR
                        3'b111: alu_ctrl = 4'd2;                    // AND
                        default: alu_ctrl = 4'd0;
                    endcase
                end
            end

            OP_I_ALU: begin
                // 注意：ADDI 不看 funct7[5]，防止 addi x5, x0, 0x400 误判成 SUB
                reg_write  = 1'b1;
                alu_src    = 1'b1;
                result_src = 2'b00;
                case (funct3)
                    3'b000: alu_ctrl = 4'd0;                    // ADDI
                    3'b001: alu_ctrl = 4'd7;                    // SLLI
                    3'b010: alu_ctrl = 4'd4;                    // SLTI
                    3'b011: alu_ctrl = 4'd6;                    // SLTIU
                    3'b100: alu_ctrl = 4'd5;                    // XORI
                    3'b101: alu_ctrl = funct7[5] ? 4'd9 : 4'd8; // SRAI : SRLI
                    3'b110: alu_ctrl = 4'd3;                    // ORI
                    3'b111: alu_ctrl = 4'd2;                    // ANDI
                    default: alu_ctrl = 4'd0;
                endcase
            end

            OP_LOAD: begin
                // LB / LH / LW / LBU / LHU（具体字节/半字扩展由 MEM 段 load_ext 按 funct3 处理）
                reg_write  = 1'b1;
                alu_src    = 1'b1;
                alu_ctrl   = 4'd0;
                result_src = 2'b01;
            end

            OP_STORE: begin
                // SB / SH / SW（具体字节使能与移位由 MEM 段 mem_interface 按 funct3 处理）
                mem_write  = 1'b1;
                alu_src    = 1'b1;
                alu_ctrl   = 4'd0;
            end

            OP_BRANCH: begin
                // BEQ / BNE / BLT / BGE / BLTU / BGEU（EX 段按 funct3 直接比较前递后的 rs1/rs2）
                branch     = 1'b1;
                alu_src    = 1'b0;
                alu_ctrl   = 4'd1;
            end

            OP_JAL: begin
                reg_write  = 1'b1;
                jump       = 1'b1;
                result_src = 2'b10;
            end

            OP_JALR: begin
                reg_write  = 1'b1;
                jump       = 1'b1;
                jalr       = 1'b1;
                result_src = 2'b10;
            end

            OP_LUI: begin
                reg_write  = 1'b1;
                alu_src_a  = 2'b10; // 0 + imm
                alu_src    = 1'b1;
                alu_ctrl   = 4'd0;
                result_src = 2'b00;
            end

            OP_AUIPC: begin
                reg_write  = 1'b1;
                alu_src_a  = 2'b01; // pc + imm
                alu_src    = 1'b1;
                alu_ctrl   = 4'd0;
                result_src = 2'b00;
            end

            default: begin
                // 保持全 0
            end
        endcase
    end
endmodule
