`timescale 1ns/1ps
// tb/stubs/immgen.v —— 临时联调占位版（待 yh 合入 rtl/immgen.v 后替换）
// 严格对齐 docs/interface-v2.md §1：按 opcode 提取并符号扩展 I/S/B/J 立即数

module immgen (
    input  wire [31:0] inst,
    output reg  [31:0] imm
);
    wire [6:0] opcode = inst[6:0];

    always @(*) begin
        case (opcode)
            7'b0010011, // I-type ALU
            7'b0000011: // LOAD
                imm = {{20{inst[31]}}, inst[31:20]};
            7'b0100011: // S-type STORE
                imm = {{20{inst[31]}}, inst[31:25], inst[11:7]};
            7'b1100011: // B-type BRANCH
                imm = {{19{inst[31]}}, inst[31], inst[7], inst[30:25], inst[11:8], 1'b0};
            7'b1101111: // J-type JAL
                imm = {{11{inst[31]}}, inst[31], inst[19:12], inst[20], inst[30:21], 1'b0};
            default:
                imm = 32'd0;
        endcase
    end
endmodule
