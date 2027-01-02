`timescale 1ns/1ps
module tb_pipeline_regs;
    logic clk = 0;
    logic rst = 1;

    // 1. IF/ID
    logic        if_stall = 0, if_flush = 0;
    logic [31:0] if_pc_in = 0, if_inst_in = 0;
    wire  [31:0] if_pc_out, if_inst_out;

    if_id_reg u_if_id (
        .clk(clk), .rst(rst), .stall(if_stall), .flush(if_flush),
        .pc_in(if_pc_in), .inst_in(if_inst_in),
        .pc_out(if_pc_out), .inst_out(if_inst_out)
    );

    // 2. ID/EX
    logic        id_hold = 0, id_stall = 0, id_flush = 0;
    logic [31:0] id_pc_in = 0, id_rd1_in = 0, id_rd2_in = 0, id_imm_in = 0;
    logic [4:0]  id_rs1_in = 0, id_rs2_in = 0, id_rd_in = 0;
    logic [2:0]  id_funct3_in = 0;
    logic        id_rw_in = 0, id_asrc_in = 0, id_mw_in = 0, id_br_in = 0, id_jp_in = 0;
    logic        id_jalr_in = 0, id_mdu_in = 0;
    logic [1:0]  id_asrca_in = 0;
    logic [3:0]  id_actrl_in = 0;
    logic [1:0]  id_rsrc_in = 0;
    wire  [31:0] id_pc_out, id_rd1_out, id_rd2_out, id_imm_out;
    wire  [4:0]  id_rs1_out, id_rs2_out, id_rd_out;
    wire  [2:0]  id_funct3_out;
    wire         id_rw_out, id_asrc_out, id_mw_out, id_br_out, id_jp_out;
    wire         id_jalr_out, id_mdu_out;
    wire  [1:0]  id_asrca_out;
    wire  [3:0]  id_actrl_out;
    wire  [1:0]  id_rsrc_out;

    id_ex_reg u_id_ex (
        .clk(clk), .rst(rst), .hold(id_hold), .stall(id_stall), .flush(id_flush),
        .pc_in(id_pc_in), .rd1_in(id_rd1_in), .rd2_in(id_rd2_in), .imm_in(id_imm_in),
        .rs1_in(id_rs1_in), .rs2_in(id_rs2_in), .rd_in(id_rd_in), .funct3_in(id_funct3_in),
        .reg_write_in(id_rw_in), .alu_src_in(id_asrc_in), .alu_src_a_in(id_asrca_in),
        .alu_ctrl_in(id_actrl_in), .mem_write_in(id_mw_in), .result_src_in(id_rsrc_in),
        .branch_in(id_br_in), .jump_in(id_jp_in), .jalr_in(id_jalr_in), .is_mdu_in(id_mdu_in),
        .pc_out(id_pc_out), .rd1_out(id_rd1_out), .rd2_out(id_rd2_out), .imm_out(id_imm_out),
        .rs1_out(id_rs1_out), .rs2_out(id_rs2_out), .rd_out(id_rd_out), .funct3_out(id_funct3_out),
        .reg_write_out(id_rw_out), .alu_src_out(id_asrc_out), .alu_src_a_out(id_asrca_out),
        .alu_ctrl_out(id_actrl_out), .mem_write_out(id_mw_out), .result_src_out(id_rsrc_out),
        .branch_out(id_br_out), .jump_out(id_jp_out), .jalr_out(id_jalr_out), .is_mdu_out(id_mdu_out)
    );

    // 3. EX/MEM
    logic        ex_flush = 0;
    logic [31:0] ex_alu_in = 0, ex_rd2_in = 0, ex_pc4_in = 0;
    logic [4:0]  ex_rd_in = 0;
    logic [2:0]  ex_funct3_in = 0;
    logic        ex_rw_in = 0, ex_mw_in = 0;
    logic [1:0]  ex_rsrc_in = 0;
    wire  [31:0] ex_alu_out, ex_rd2_out, ex_pc4_out;
    wire  [4:0]  ex_rd_out;
    wire  [2:0]  ex_funct3_out;
    wire         ex_rw_out, ex_mw_out;
    wire  [1:0]  ex_rsrc_out;

    ex_mem_reg u_ex_mem (
        .clk(clk), .rst(rst), .flush(ex_flush),
        .alu_result_in(ex_alu_in), .rd2_in(ex_rd2_in), .rd_in(ex_rd_in),
        .reg_write_in(ex_rw_in), .mem_write_in(ex_mw_in), .result_src_in(ex_rsrc_in),
        .pc_plus4_in(ex_pc4_in), .funct3_in(ex_funct3_in),
        .alu_result_out(ex_alu_out), .rd2_out(ex_rd2_out), .rd_out(ex_rd_out),
        .reg_write_out(ex_rw_out), .mem_write_out(ex_mw_out), .result_src_out(ex_rsrc_out),
        .pc_plus4_out(ex_pc4_out), .funct3_out(ex_funct3_out)
    );

    // 4. MEM/WB
    logic [31:0] mem_wb_in = 0;
    logic [4:0]  mem_rd_in = 0;
    logic        mem_rw_in = 0;
    wire  [31:0] mem_wb_out;
    wire  [4:0]  mem_rd_out;
    wire         mem_rw_out;

    mem_wb_reg u_mem_wb (
        .clk(clk), .rst(rst),
        .wb_data_in(mem_wb_in), .rd_in(mem_rd_in), .reg_write_in(mem_rw_in),
        .wb_data_out(mem_wb_out), .rd_out(mem_rd_out), .reg_write_out(mem_rw_out)
    );

    initial forever #5 clk = ~clk;

    task automatic tick;
        @(posedge clk); #1;
    endtask

    task automatic chk(input [31:0] got, input [31:0] exp, input string what);
        if (got !== exp) begin
            $display("FAIL %s: got %h expect %h", what, got, exp);
            $fatal(1);
        end else
            $display("PASS %s = %h", what, got);
    endtask

    initial begin
        // T1 异步复位全清零
        #1;
        chk(if_pc_out,   32'd0, "T1 IF/ID pc rst");
        chk(if_inst_out, 32'd0, "T1 IF/ID inst rst");
        chk(id_pc_out,   32'd0, "T1 ID/EX pc rst");
        chk(ex_alu_out,  32'd0, "T1 EX/MEM alu rst");
        chk(mem_wb_out,  32'd0, "T1 MEM/WB wb rst");
        tick(); rst = 0;

        // T2 IF/ID: 正常锁存 -> stall 冻结 -> flush 优先冲刷
        if_pc_in = 32'h0000_0004; if_inst_in = 32'h0330_0913;
        tick();
        chk(if_pc_out,   32'h0000_0004, "T2 IF/ID latch pc");
        chk(if_inst_out, 32'h0330_0913, "T2 IF/ID latch inst");

        if_stall = 1; if_pc_in = 32'h0000_0008; if_inst_in = 32'h0050_0993;
        tick();
        chk(if_pc_out,   32'h0000_0004, "T2 IF/ID stall holds pc");
        chk(if_inst_out, 32'h0330_0913, "T2 IF/ID stall holds inst");

        if_flush = 1; // flush 优先于 stall
        tick();
        chk(if_pc_out,   32'd0, "T2 IF/ID flush clears pc");
        chk(if_inst_out, 32'd0, "T2 IF/ID flush clears inst");
        if_stall = 0; if_flush = 0;

        // T3 ID/EX: 全字段锁存（含 RV32IM 新增控制位）-> hold 冻结 -> stall 插气泡 -> flush 插气泡
        id_pc_in     = 32'h0000_0020;
        id_rd1_in    = 32'h0000_0033;
        id_rd2_in    = 32'hDEAD_BEEF;
        id_imm_in    = 32'hFFFF_FFF6;
        id_rs1_in    = 5'd18; id_rs2_in = 5'd19; id_rd_in = 5'd5;
        id_funct3_in = 3'b010;
        id_rw_in     = 1'b1; id_asrc_in = 1'b1; id_asrca_in = 2'b10; id_actrl_in = 4'd9;
        id_mw_in     = 1'b1; id_rsrc_in = 2'b01; id_br_in = 1'b1; id_jp_in = 1'b1;
        id_jalr_in   = 1'b1; id_mdu_in  = 1'b1;
        tick();
        chk(id_pc_out,  32'h0000_0020, "T3 ID/EX pc");
        chk(id_rd1_out, 32'h0000_0033, "T3 ID/EX rd1");
        chk(id_rd2_out, 32'hDEAD_BEEF, "T3 ID/EX rd2");
        chk(id_imm_out, 32'hFFFF_FFF6, "T3 ID/EX imm");
        chk({14'd0, id_rs1_out, id_rs2_out, id_rd_out, id_funct3_out},
            {14'd0, 5'd18, 5'd19, 5'd5, 3'b010}, "T3 ID/EX regs+funct3");
        chk({17'd0, id_rw_out, id_asrc_out, id_asrca_out, id_actrl_out, id_mw_out, id_rsrc_out, id_br_out, id_jp_out, id_jalr_out, id_mdu_out},
            {17'd0, 1'b1, 1'b1, 2'b10, 4'd9, 1'b1, 2'b01, 1'b1, 1'b1, 1'b1, 1'b1}, "T3 ID/EX ctrl+rv32im");

        // hold=1 冻结（MDU 停顿期间保持原值，忽略输入改变与 stall）
        id_hold = 1; id_stall = 1; id_pc_in = 32'h9999_9999; id_mdu_in = 1'b0;
        tick();
        chk(id_pc_out, 32'h0000_0020, "T3 ID/EX hold freezes pc");
        chk({31'd0, id_mdu_out}, 32'd1, "T3 ID/EX hold freezes is_mdu");
        id_hold = 0; id_stall = 0; id_pc_in = 32'h0000_0020; id_mdu_in = 1'b1;

        // stall 同步插气泡（时钟前保持原值，tick 后全清 0）
        id_stall = 1; #1;
        chk({31'd0, id_rw_out}, 32'd1, "T3 ID/EX stall is synchronous");
        tick();
        chk({17'd0, id_rw_out, id_asrc_out, id_asrca_out, id_actrl_out, id_mw_out, id_rsrc_out, id_br_out, id_jp_out, id_jalr_out, id_mdu_out},
            32'd0, "T3 ID/EX stall bubble clears ctrl");
        chk({24'd0, id_rd_out, id_funct3_out}, 32'd0, "T3 ID/EX stall bubble clears rd+funct3");
        id_stall = 0;

        // 重新锁存后测 flush 冲刷
        tick();
        chk({31'd0, id_rw_out}, 32'd1, "T3 ID/EX reload before flush");
        id_flush = 1;
        tick();
        chk({17'd0, id_rw_out, id_asrc_out, id_asrca_out, id_actrl_out, id_mw_out, id_rsrc_out, id_br_out, id_jp_out, id_jalr_out, id_mdu_out},
            32'd0, "T3 ID/EX flush clears ctrl");
        id_flush = 0;

        // T4 EX/MEM 正常传递 + flush 插气泡（MDU 停顿用）
        ex_alu_in    = 32'h0000_0040;
        ex_rd2_in    = 32'h1234_5678;
        ex_pc4_in    = 32'h0000_010C;
        ex_rd_in     = 5'd10;
        ex_funct3_in = 3'b001;
        ex_rw_in     = 1'b1; ex_mw_in = 1'b1; ex_rsrc_in = 2'b10;
        tick();
        chk(ex_alu_out, 32'h0000_0040, "T4 EX/MEM alu_result");
        chk(ex_rd2_out, 32'h1234_5678, "T4 EX/MEM rd2");
        chk(ex_pc4_out, 32'h0000_010C, "T4 EX/MEM pc_plus4");
        chk({20'd0, ex_rd_out, ex_funct3_out, ex_rw_out, ex_mw_out, ex_rsrc_out},
            {20'd0, 5'd10, 3'b001, 1'b1, 1'b1, 2'b10}, "T4 EX/MEM ctrl+funct3");

        ex_flush = 1;
        tick();
        chk(ex_alu_out, 32'd0, "T4 EX/MEM flush clears alu_result");
        chk({20'd0, ex_rd_out, ex_funct3_out, ex_rw_out, ex_mw_out, ex_rsrc_out},
            32'd0, "T4 EX/MEM flush clears ctrl");
        ex_flush = 0;

        // T5 MEM/WB 正常传递
        mem_wb_in = 32'hCAFE_BABE;
        mem_rd_in = 5'd15;
        mem_rw_in = 1'b1;
        tick();
        chk(mem_wb_out, 32'hCAFE_BABE, "T5 MEM/WB wb_data");
        chk({26'd0, mem_rd_out, mem_rw_out}, {26'd0, 5'd15, 1'b1}, "T5 MEM/WB rd+rw");

        // T6 运行中异步复位立刻清零（不等时钟）
        rst = 1; #1;
        chk(ex_alu_out, 32'd0, "T6 async rst EX/MEM");
        chk(mem_wb_out, 32'd0, "T6 async rst MEM/WB");
        rst = 0;

        $display("ALL PIPELINE_REGS TESTS PASS");
        $finish;
    end
endmodule
