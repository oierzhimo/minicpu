`timescale 1ns/1ps
module regfile (
    input         clk,      // 时钟
    input         rst,      // 复位（异步）
    input         we,       // 写使能
    input  [4:0]  a1, a2, a3,   // 三个 5 位寄存器编号
    input  [31:0] wd3,      // 32 位写数据
    output [31:0] rd1, rd2  // 32 位读数据
);
    reg [31:0] regs [0:31];   // 32 个 32 位寄存器（x0~x31）
    assign rd1 = (a1 == 5'd0) ? 32'd0 : regs[a1];
    assign rd2 = (a2 == 5'd0) ? 32'd0 : regs[a2];
    integer i;
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            for (i = 0; i < 32; i = i + 1)
                regs[i] <= 32'd0;
        end else if (we && (a3 != 5'd0)) begin
            regs[a3] <= wd3;
        end
    end

endmodule
