// mem_interface.v —— zxy · 访存接口 v3（含字节/半字访存）
// 基础版：mem_byte_enable 恒 4'b1111。v3：funct3 决定大小与字节使能，
// 且把 mem_write_data 挪到目标字节通道（小端：第 i 个字节 = bits[8i+7:8i]）。
`timescale 1ns/1ps
module mem_interface (
    input  [31:0] alu_result,
    input  [31:0] rd2,
    input         mem_write,
    input  [2:0]  funct3,          // 指令 inst[14:12]（store: 000=SB 001=SH 010=SW）
    output [31:0] mem_address,
    output [31:0] mem_write_data,
    output        mem_write_enable,
    output [3:0]  mem_byte_enable
);
    wire [1:0]  a_lo = alu_result[1:0];

    // sb: rd2 低 8 位 << 8*a_lo；sh: 低 16 位 << 8*a_lo；sw: 原样（a_lo=0）
    wire [31:0] wdata_shift = rd2 << {a_lo, 3'b000};

    reg [3:0] be;
    always @(*) begin
        case (funct3)
            3'b000:  be = 4'b0001 << a_lo;   // SB：1 个字节
            3'b001:  be = 4'b0011 << a_lo;   // SH：2 个字节
            default: be = 4'b1111;           // SW：4 个字节
        endcase
    end

    assign mem_address      = alu_result;
    assign mem_write_data   = wdata_shift;
    assign mem_write_enable = mem_write;
    assign mem_byte_enable  = be;
endmodule
