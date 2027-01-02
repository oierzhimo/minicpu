`timescale 1ns/1ps
// tb/stubs/hazard_unit.v —— 临时联调占位版（待 yh 合入 rtl/hazard_unit.v 后替换）
// 严格对齐 docs/interface-v2.md §3：前递（EX/MEM > MEM/WB，x0 不参与）、load-use stall、分支/跳转 flush

module hazard_unit (
    input  wire [4:0] if_id_rs1,
    input  wire [4:0] if_id_rs2,
    input  wire [4:0] id_ex_rs1,
    input  wire [4:0] id_ex_rs2,
    input  wire [4:0] id_ex_rd,
    input  wire       id_ex_is_load,
    input  wire [4:0] ex_mem_rd,
    input  wire       ex_mem_reg_write,
    input  wire [4:0] mem_wb_rd,
    input  wire       mem_wb_reg_write,
    input  wire       ex_branch_taken,
    input  wire       ex_jump,
    output reg  [1:0] fwdA,
    output reg  [1:0] fwdB,
    output wire       stall,
    output wire       flush
);
    // 前递 A（EX/MEM 优先于 MEM/WB；x0 不参与）
    always @(*) begin
        if (ex_mem_reg_write && (ex_mem_rd != 5'd0) && (ex_mem_rd == id_ex_rs1))
            fwdA = 2'b01;
        else if (mem_wb_reg_write && (mem_wb_rd != 5'd0) && (mem_wb_rd == id_ex_rs1))
            fwdA = 2'b10;
        else
            fwdA = 2'b00;
    end

    // 前递 B（EX/MEM 优先于 MEM/WB；x0 不参与）
    always @(*) begin
        if (ex_mem_reg_write && (ex_mem_rd != 5'd0) && (ex_mem_rd == id_ex_rs2))
            fwdB = 2'b01;
        else if (mem_wb_reg_write && (mem_wb_rd != 5'd0) && (mem_wb_rd == id_ex_rs2))
            fwdB = 2'b10;
        else
            fwdB = 2'b00;
    end

    // Load-use 冒险检测（停顿 1 拍）
    assign stall = id_ex_is_load && (id_ex_rd != 5'd0) &&
                   ((id_ex_rd == if_id_rs1) || (id_ex_rd == if_id_rs2));

    // 控制冒险冲刷
    assign flush = ex_branch_taken | ex_jump;
endmodule
