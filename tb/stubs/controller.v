`timescale 1ns/1ps
// tb/stubs/controller.v —— 临时联调占位版（待 yh 合入 rtl/controller.v 后替换）
// 严格对齐 docs/interface-v2.md §0 & §1，支持基础 13 条 + 字节/半字 load/store opcode

module controller (
    input  wire [31:0] inst,
    output reg         reg_write,
    output reg         alu_src,
    output reg  [3:0]  alu_ctrl,
    output reg         mem_write,
    output reg  [1:0]  result_src,
    output reg         branch,
    output reg         jump
);
    wire [6:0] opcode = inst[6:0];
    wire [2:0] funct3 = inst[14:12];
    /* verilator lint_off UNUSEDSIGNAL */
    wire [6:0] funct7 = inst[31:25];
    /* verilator lint_on UNUSEDSIGNAL */

    localparam [6:0] OP_R      = 7'b0110011;
    localparam [6:0] OP_I_ALU  = 7'b0010011;
    localparam [6:0] OP_LOAD   = 7'b0000011;
    localparam [6:0] OP_STORE  = 7'b0100011;
    localparam [6:0] OP_BRANCH = 7'b1100011;
    localparam [6:0] OP_JAL    = 7'b1101111;

    always @(*) begin
        // 默认全部置 0（含气泡 32'd0 与 halt 0x00100073）
        reg_write  = 1'b0;
        alu_src    = 1'b0;
        alu_ctrl   = 4'd0;
        mem_write  = 1'b0;
        result_src = 2'b00;
        branch     = 1'b0;
        jump       = 1'b0;

        case (opcode)
            OP_R: begin
                reg_write  = 1'b1;
                alu_src    = 1'b0;
                result_src = 2'b00;
                case (funct3)
                    3'b000: alu_ctrl = funct7[5] ? 4'd1 : 4'd0; // SUB : ADD
                    3'b111: alu_ctrl = 4'd2;                    // AND
                    3'b110: alu_ctrl = 4'd3;                    // OR
                    3'b010: alu_ctrl = 4'd4;                    // SLT
                    default: alu_ctrl = 4'd0;
                endcase
            end
            OP_I_ALU: begin
                // 注意：I-type 不看 funct7[5]，防止 addi x5, x0, 0x400 误判成 SUB
                reg_write  = 1'b1;
                alu_src    = 1'b1;
                result_src = 2'b00;
                case (funct3)
                    3'b000: alu_ctrl = 4'd0; // ADDI
                    3'b111: alu_ctrl = 4'd2; // ANDI
                    3'b110: alu_ctrl = 4'd3; // ORI
                    3'b010: alu_ctrl = 4'd4; // SLTI
                    default: alu_ctrl = 4'd0;
                endcase
            end
            OP_LOAD: begin
                reg_write  = 1'b1;
                alu_src    = 1'b1;
                alu_ctrl   = 4'd0;
                result_src = 2'b01;
            end
            OP_STORE: begin
                mem_write  = 1'b1;
                alu_src    = 1'b1;
                alu_ctrl   = 4'd0;
            end
            OP_BRANCH: begin
                branch     = 1'b1;
                alu_src    = 1'b0;
                alu_ctrl   = 4'd1; // SUB 比较 rs1 - rs2
            end
            OP_JAL: begin
                reg_write  = 1'b1;
                jump       = 1'b1;
                result_src = 2'b10;
            end
            default: begin
                // 保持全 0
            end
        endcase
    end
endmodule
