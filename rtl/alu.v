`timescale 1ns/1ps
// alu.v —— 32 位 RV32I 全功能算术逻辑单元 (lzm)
// alu_ctrl[3:0] 编码（严格兼容 docs/interface-v2.md 0~4，扩展 5~9 覆盖完整 RV32I）：
//   0 = ADD    1 = SUB    2 = AND    3 = OR     4 = SLT
//   5 = XOR    6 = SLTU   7 = SLL    8 = SRL    9 = SRA

module alu (
    input  wire [31:0] a,
    input  wire [31:0] b,
    input  wire [3:0]  alu_ctrl,
    output reg  [31:0] result,
    output wire        zero
);
    always @(*) begin
        case (alu_ctrl)
            4'd0: result = a + b;                                    // ADD
            4'd1: result = a - b;                                    // SUB
            4'd2: result = a & b;                                    // AND
            4'd3: result = a | b;                                    // OR
            4'd4: result = ($signed(a) < $signed(b)) ? 32'd1 : 32'd0; // SLT
            4'd5: result = a ^ b;                                    // XOR
            4'd6: result = (a < b) ? 32'd1 : 32'd0;                  // SLTU
            4'd7: result = a << b[4:0];                              // SLL
            4'd8: result = a >> b[4:0];                              // SRL
            4'd9: result = $signed(a) >>> b[4:0];                    // SRA
            default: result = 32'd0;                                 // 防 Latch
        endcase
    end
    assign zero = (result == 32'd0);
endmodule
