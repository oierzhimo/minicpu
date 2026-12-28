`timescale 1ns/1ps
module alu(
    input  wire [31:0] a,b,
    input  wire [3:0] alu_ctrl,
    output  reg [31:0] result,
    output wire  zero
);
    always @(*) begin
        case (alu_ctrl)
            4'd0: result = a + b;            // add
            4'd1: result = a - b;            // sub
            4'd2: result = a & b;            // and
            4'd3: result = a | b;            // or
            4'd4: result = $signed(a) < $signed(b) ?  32'd1 : 32'd0; // slt
            default: result = 32'd0;         // 不会用到，别生 lat
        endcase
    end
    assign zero = (result == 32'd0); 
endmodule
