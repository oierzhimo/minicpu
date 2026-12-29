`timescale 1ns/1ps
module pc(
    input  wire clk,
    input  wire rst,// reset
    input  wire stall,// stall=1时，冻结pc
    input  wire pc_src,// pc_src=1时，pc_out=pc_target 是否跳转
    input  wire [31:0] pc_target,
    output  reg [31:0] pc_out,
    output wire [31:0] pc_plus4
);
    always @(posedge clk or posedge rst) begin
        //优先级 rst > pc_src> stall
        if(rst)pc_out <= 32'd0;
        else 
            if(pc_src) pc_out <= pc_target;
            else 
                if(!stall)pc_out <= pc_out + 32'd4;
    end
    assign pc_plus4 = pc_out + 32'd4;
endmodule
