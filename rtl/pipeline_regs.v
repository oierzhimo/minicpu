`timescale 1ns/1ps
/* verilator lint_off DECLFILENAME */
// pipeline_regs.v —— 5 级流水线四组级间寄存器 (lzm)
// 支持完整 RV32I + RV32M 多周期 MDU 停顿：
//   - IF/ID:  stall 冻结，flush 清零（优先级 rst > flush > stall）
//   - ID/EX:  hold 冻结 EX 段（MDU 多周期计算期间），stall/flush 同步插气泡（优先级 rst > hold > flush/stall）
//   - EX/MEM: flush 同步插气泡（MDU 计算期间防止提前提交），其余正常推进
//   - MEM/WB: 正常推进（允许前序指令在 MDU 停顿期间顺利排空写回）

module if_id_reg (
    input  wire        clk,
    input  wire        rst,     // 异步高有效复位
    input  wire        stall,   // stall=1 时冻结 IF/ID
    input  wire        flush,   // flush=1 时同步清零插气泡
    input  wire [31:0] pc_in,
    input  wire [31:0] inst_in,
    output reg  [31:0] inst_out,
    output reg  [31:0] pc_out
);
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            pc_out   <= 32'd0;
            inst_out <= 32'd0;
        end else if (flush) begin
            pc_out   <= 32'd0;
            inst_out <= 32'd0;
        end else if (!stall) begin
            pc_out   <= pc_in;
            inst_out <= inst_in;
        end
    end
endmodule

module id_ex_reg (
    input  wire        clk,
    input  wire        rst,
    input  wire        hold,         // hold=1 时保持当前 EX 指令不动（MDU 多周期执行）
    input  wire        stall,        // Load-Use 停顿：同步清零插入气泡
    input  wire        flush,        // 分支/跳转冲刷：同步清零插入气泡

    input  wire [31:0] pc_in,
    input  wire [31:0] rd1_in,
    input  wire [31:0] rd2_in,
    input  wire [31:0] imm_in,
    input  wire [4:0]  rs1_in,
    input  wire [4:0]  rs2_in,
    input  wire [4:0]  rd_in,
    input  wire [2:0]  funct3_in,

    input  wire        reg_write_in,
    input  wire        alu_src_in,
    input  wire [1:0]  alu_src_a_in,
    input  wire [3:0]  alu_ctrl_in,
    input  wire        mem_write_in,
    input  wire [1:0]  result_src_in,
    input  wire        branch_in,
    input  wire        jump_in,
    input  wire        jalr_in,
    input  wire        is_mdu_in,

    output reg  [31:0] pc_out,
    output reg  [31:0] rd1_out,
    output reg  [31:0] rd2_out,
    output reg  [31:0] imm_out,
    output reg  [4:0]  rs1_out,
    output reg  [4:0]  rs2_out,
    output reg  [4:0]  rd_out,
    output reg  [2:0]  funct3_out,

    output reg         reg_write_out,
    output reg         alu_src_out,
    output reg  [1:0]  alu_src_a_out,
    output reg  [3:0]  alu_ctrl_out,
    output reg         mem_write_out,
    output reg  [1:0]  result_src_out,
    output reg         branch_out,
    output reg         jump_out,
    output reg         jalr_out,
    output reg         is_mdu_out
);
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            pc_out         <= 32'd0;
            rd1_out        <= 32'd0;
            rd2_out        <= 32'd0;
            imm_out        <= 32'd0;
            rs1_out        <= 5'd0;
            rs2_out        <= 5'd0;
            rd_out         <= 5'd0;
            funct3_out     <= 3'd0;
            reg_write_out  <= 1'b0;
            alu_src_out    <= 1'b0;
            alu_src_a_out  <= 2'd0;
            alu_ctrl_out   <= 4'd0;
            mem_write_out  <= 1'b0;
            result_src_out <= 2'd0;
            branch_out     <= 1'b0;
            jump_out       <= 1'b0;
            jalr_out       <= 1'b0;
            is_mdu_out     <= 1'b0;
        end else if (hold) begin
            // 保持原值，等待 EX 段多周期 MDU 完成
        end else if (flush || stall) begin
            pc_out         <= 32'd0;
            rd1_out        <= 32'd0;
            rd2_out        <= 32'd0;
            imm_out        <= 32'd0;
            rs1_out        <= 5'd0;
            rs2_out        <= 5'd0;
            rd_out         <= 5'd0;
            funct3_out     <= 3'd0;
            reg_write_out  <= 1'b0;
            alu_src_out    <= 1'b0;
            alu_src_a_out  <= 2'd0;
            alu_ctrl_out   <= 4'd0;
            mem_write_out  <= 1'b0;
            result_src_out <= 2'd0;
            branch_out     <= 1'b0;
            jump_out       <= 1'b0;
            jalr_out       <= 1'b0;
            is_mdu_out     <= 1'b0;
        end else begin
            pc_out         <= pc_in;
            rd1_out        <= rd1_in;
            rd2_out        <= rd2_in;
            imm_out        <= imm_in;
            rs1_out        <= rs1_in;
            rs2_out        <= rs2_in;
            rd_out         <= rd_in;
            funct3_out     <= funct3_in;
            reg_write_out  <= reg_write_in;
            alu_src_out    <= alu_src_in;
            alu_src_a_out  <= alu_src_a_in;
            alu_ctrl_out   <= alu_ctrl_in;
            mem_write_out  <= mem_write_in;
            result_src_out <= result_src_in;
            branch_out     <= branch_in;
            jump_out       <= jump_in;
            jalr_out       <= jalr_in;
            is_mdu_out     <= is_mdu_in;
        end
    end
endmodule

module ex_mem_reg (
    input  wire        clk,
    input  wire        rst,
    input  wire        flush,        // MDU 多周期执行期间向 EX/MEM 插入气泡

    input  wire [31:0] alu_result_in,
    input  wire [31:0] rd2_in,
    input  wire [4:0]  rd_in,
    input  wire        reg_write_in,
    input  wire        mem_write_in,
    input  wire [1:0]  result_src_in,
    input  wire [31:0] pc_plus4_in,
    input  wire [2:0]  funct3_in,

    output reg  [31:0] alu_result_out,
    output reg  [31:0] rd2_out,
    output reg  [4:0]  rd_out,
    output reg         reg_write_out,
    output reg         mem_write_out,
    output reg  [1:0]  result_src_out,
    output reg  [31:0] pc_plus4_out,
    output reg  [2:0]  funct3_out
);
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            alu_result_out <= 32'd0;
            rd2_out        <= 32'd0;
            rd_out         <= 5'd0;
            reg_write_out  <= 1'b0;
            mem_write_out  <= 1'b0;
            result_src_out <= 2'd0;
            pc_plus4_out   <= 32'd0;
            funct3_out     <= 3'd0;
        end else if (flush) begin
            alu_result_out <= 32'd0;
            rd2_out        <= 32'd0;
            rd_out         <= 5'd0;
            reg_write_out  <= 1'b0;
            mem_write_out  <= 1'b0;
            result_src_out <= 2'd0;
            pc_plus4_out   <= 32'd0;
            funct3_out     <= 3'd0;
        end else begin
            alu_result_out <= alu_result_in;
            rd2_out        <= rd2_in;
            rd_out         <= rd_in;
            reg_write_out  <= reg_write_in;
            mem_write_out  <= mem_write_in;
            result_src_out <= result_src_in;
            pc_plus4_out   <= pc_plus4_in;
            funct3_out     <= funct3_in;
        end
    end
endmodule

module mem_wb_reg (
    input  wire        clk,
    input  wire        rst,

    input  wire [31:0] wb_data_in,
    input  wire [4:0]  rd_in,
    input  wire        reg_write_in,

    output reg  [31:0] wb_data_out,
    output reg  [4:0]  rd_out,
    output reg         reg_write_out
);
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            wb_data_out   <= 32'd0;
            rd_out        <= 5'd0;
            reg_write_out <= 1'b0;
        end else begin
            wb_data_out   <= wb_data_in;
            rd_out        <= rd_in;
            reg_write_out <= reg_write_in;
        end
    end
endmodule
