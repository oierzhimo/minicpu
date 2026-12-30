`timescale 1ns/1ps
/* verilator lint_off DECLFILENAME */

module if_id_reg(
    input  wire clk,
    input  wire rst,// reset
    input  wire stall,// stall=1时，冻结pc
    input  wire flush,
    input  wire [31:0] pc_in,
    input  wire [31:0] inst_in,
    output  reg [31:0] inst_out,
    output  reg [31:0] pc_out
);
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            pc_out   <= 32'd0;
            inst_out <= 32'd0;
        end 
        else 
            if (flush) begin
                pc_out   <= 32'd0;    // 冲刷：把错误路径的指令清成 0（气泡）
                inst_out <= 32'd0;
            end 
            else 
                if (!stall) begin
                    pc_out   <= pc_in;    // 正常推进到下一拍
                    inst_out <= inst_in;
                end
    end
endmodule

module id_ex_reg(
    input  wire clk,
    input  wire rst,
    input  wire stall,
    input  wire flush,


    input  wire [31:0] pc_in,
    input  wire [31:0] rd1_in,
    input  wire [31:0] rd2_in,
    input  wire [31:0] imm_in,
    input  wire [4:0] rs1_in,
    input  wire [4:0] rs2_in,
    input  wire [4:0] rd_in,
    input  wire [2:0] funct3_in,

    input  wire reg_write_in,
    input  wire alu_src_in,
    input  wire [3:0] alu_ctrl_in,
    input  wire mem_write_in,
    input  wire [1:0] result_src_in,
    input  wire branch_in,
    input  wire jump_in,



    output  reg [31:0] pc_out,
    output  reg [31:0] rd1_out,
    output  reg [31:0] rd2_out,
    output  reg [31:0] imm_out,
    output  reg [4:0] rs1_out,
    output  reg [4:0] rs2_out,
    output  reg [4:0] rd_out,
    output  reg [2:0] funct3_out,

    output  reg reg_write_out,
    output  reg alu_src_out,
    output  reg [3:0] alu_ctrl_out,
    output  reg mem_write_out,
    output  reg [1:0] result_src_out,
    output  reg branch_out,
    output  reg jump_out

);
    always @(posedge clk or posedge rst) begin
        if(rst)begin
            pc_out <= 32'd0;
            rd1_out <= 32'd0;
            rd2_out <= 32'd0;
            imm_out <= 32'd0;
            rs1_out <= 5'd0;
            rs2_out <= 5'd0;
            rd_out <= 5'd0;
            funct3_out <= 3'd0;
            reg_write_out <= 1'b0;
            alu_src_out <= 1'b0;
            alu_ctrl_out <= 4'd0;
            mem_write_out <= 1'b0;
            result_src_out <= 2'd0;
            branch_out <= 1'b0;
            jump_out <= 1'b0;
        end
        else 
            if(flush || stall) begin
                pc_out <= 32'd0;
                rd1_out <= 32'd0;
                rd2_out <= 32'd0;
                imm_out <= 32'd0;
                rs1_out <= 5'd0;
                rs2_out <= 5'd0;
                rd_out <= 5'd0;
                funct3_out <= 3'd0;
                reg_write_out <= 1'b0;
                alu_src_out <= 1'b0;
                alu_ctrl_out <= 4'd0;
                mem_write_out <= 1'b0;
                result_src_out <= 2'd0;
                branch_out <= 1'b0;
                jump_out <= 1'b0;
            end
            else begin
                pc_out <= pc_in;
                rd1_out <= rd1_in;
                rd2_out <= rd2_in;
                imm_out <= imm_in;
                rs1_out <= rs1_in;
                rs2_out <= rs2_in;
                rd_out <= rd_in;
                funct3_out <= funct3_in;
                reg_write_out <= reg_write_in;
                alu_src_out <= alu_src_in;
                alu_ctrl_out <= alu_ctrl_in;
                mem_write_out <= mem_write_in;
                result_src_out <= result_src_in;
                branch_out <= branch_in;
                jump_out <= jump_in;
            end
    end
endmodule

module ex_mem_reg(
    input  wire clk,
    input  wire rst,

    input  wire [31:0] alu_result_in,
    input  wire [31:0] rd2_in,
    input  wire [4:0] rd_in,
    input  wire reg_write_in,
    input  wire mem_write_in,
    input  wire [1:0] result_src_in,
    input  wire [31:0] pc_plus4_in,
    input  wire [2:0] funct3_in,

    output reg [31:0] alu_result_out,
    output reg [31:0] rd2_out,
    output reg [4:0] rd_out,
    output reg reg_write_out,
    output reg mem_write_out,
    output reg [1:0] result_src_out,
    output reg [31:0] pc_plus4_out,
    output reg [2:0] funct3_out

);
    always @(posedge clk or posedge rst) begin
        if(rst)begin
            alu_result_out <= 32'd0;
            rd2_out <= 32'd0;
            rd_out <= 5'd0;
            reg_write_out <= 1'b0;
            mem_write_out <= 1'b0;
            result_src_out <= 2'd0;
            pc_plus4_out <= 32'd0;
            funct3_out <= 3'd0;
        end
        else begin
            alu_result_out <= alu_result_in;
            rd2_out <= rd2_in;
            rd_out <= rd_in;
            reg_write_out <= reg_write_in;
            mem_write_out <= mem_write_in;
            result_src_out <= result_src_in;
            pc_plus4_out <= pc_plus4_in;
            funct3_out <= funct3_in;
        end 
    end
endmodule

module mem_wb_reg(
    input  wire clk,
    input  wire rst,

    input  wire [31:0] wb_data_in,
    input  wire [4:0] rd_in,
    input  wire reg_write_in,

    output reg [31:0] wb_data_out,
    output reg [4:0] rd_out,
    output reg reg_write_out

);
    always @(posedge clk or posedge rst) begin
        if(rst)begin
            wb_data_out <= 32'd0;
            rd_out <= 5'd0;
            reg_write_out <= 1'b0;
        end
        else begin
            wb_data_out <= wb_data_in;
            rd_out <= rd_in;
            reg_write_out <= reg_write_in;
        end 
    end
endmodule
