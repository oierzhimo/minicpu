`timescale 1ns/1ps
// tb/stubs/immgen.v —— 完整 RV32I 立即数生成器（I / S / B / U / J 型）

module immgen (
    input  wire [31:0] inst,
    output reg  [31:0] imm
);
    wire [6:0] opcode = inst[6:0];

    always @(*) begin
        case (opcode)
            7'b0010011, // I-type ALU (含移位立即数)
            7'b0000011, // LOAD
            7'b1100111: // JALR
                imm = {{20{inst[31]}}, inst[31:20]};
            7'b0100011: // S-type STORE
                imm = {{20{inst[31]}}, inst[31:25], inst[11:7]};
            7'b1100011: // B-type BRANCH
                imm = {{19{inst[31]}}, inst[31], inst[7], inst[30:25], inst[11:8], 1'b0};
            7'b0110111, // U-type LUI
            7'b0010111: // U-type AUIPC
                imm = {inst[31:12], 12'd0};
            7'b1101111: // J-type JAL
                imm = {{11{inst[31]}}, inst[31], inst[19:12], inst[20], inst[30:21], 1'b0};
            default:
                imm = 32'd0;
        endcase
    end
endmodule
