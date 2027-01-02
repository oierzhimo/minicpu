`timescale 1ns/1ps
// cpu_top.v —— 5 级流水线完整 RV32IM RISC-V miniCPU 顶层总装 (lzm)
// 对齐 docs/interface-v2.md + docs/interface-v3-addendum.md + docs/cpu_top_wiring.md
// 支持：
//   - 完整 RV32I（算术逻辑/移位/比较、LUI/AUIPC、6 条条件分支、JAL/JALR、LB/LH/LW/LBU/LHU/SB/SH/SW）
//   - 完整 RV32M（自研多周期 mdu.v：MUL/MULH/MULHSU/MULHU/DIV/DIVU/REM/REMU）
//   - 5 级流水线完整冒险处理（EX/MEM & MEM/WB 前递、WB->ID 旁路、Load-Use 停顿、分支冲刷、MDU 多周期冻结）

module cpu_top (
    input  wire        clk,
    input  wire        rst,
    // 外部 IMEM 接口（组合读：imem[pc >> 2]）
    output wire [31:0] pc,
    input  wire [31:0] inst,
    // 外部 DMEM 接口（组合读，上升沿按 mem_byte_enable 写）
    output wire [31:0] mem_address,
    output wire [31:0] mem_write_data,
    output wire        mem_write_enable,
    output wire [3:0]  mem_byte_enable,
    input  wire [31:0] mem_read_data,
    // 写回观测口（对齐官方 TOP 接口，方便 testbench 调试）
    output wire        reg_write_enable,
    output wire [4:0]  reg_write_address,
    output wire [31:0] reg_write_data
);

    // =========================================================================
    // 内部导线声明
    // =========================================================================

    // --- 冒险与多周期停顿控制信号 ---
    wire [1:0]  fwdA, fwdB;
    wire        stall;                // Load-Use 停顿（由 hazard_unit 产生）
    wire        flush;                // 分支/跳转冲刷（由 hazard_unit 产生）
    wire        mdu_busy;             // MDU 多周期执行忙标志（冻结 PC/IF_ID/ID_EX，气泡 EX_MEM）
    /* verilator lint_off UNUSEDSIGNAL */
    wire        mdu_done;             // MDU 完成单拍指示
    /* verilator lint_on UNUSEDSIGNAL */
    wire        pc_if_stall;          // 合并停顿信号 = stall || mdu_busy

    // --- IF 段 ---
    /* verilator lint_off UNUSEDSIGNAL */
    wire [31:0] if_pc_plus4;          // pc 模块输出（流水线里实际 pc+4 在 EX 段算）
    /* verilator lint_on UNUSEDSIGNAL */

    // --- IF/ID 输出（进入 ID 段）---
    wire [31:0] if_id_pc;
    wire [31:0] if_id_inst;

    // --- ID 段内部 ---
    wire [4:0]  id_rs1, id_rs2, id_rd;
    wire [2:0]  id_funct3;
    wire [31:0] id_imm;
    wire [31:0] rf_rd1, rf_rd2;       // regfile 直接读出的值
    wire [31:0] id_rd1, id_rd2;       // 经过 WB->ID 旁路后的最终值
    wire        id_reg_write, id_alu_src, id_mem_write, id_branch, id_jump, id_jalr, id_is_mdu;
    wire [1:0]  id_alu_src_a;
    wire [3:0]  id_alu_ctrl;
    wire [1:0]  id_result_src;

    // --- ID/EX 输出（进入 EX 段）---
    wire [31:0] id_ex_pc, id_ex_rd1, id_ex_rd2, id_ex_imm;
    wire [4:0]  id_ex_rs1, id_ex_rs2, id_ex_rd;
    wire [2:0]  id_ex_funct3;
    wire        id_ex_reg_write, id_ex_alu_src, id_ex_mem_write;
    wire        id_ex_branch, id_ex_jump, id_ex_jalr, id_ex_is_mdu;
    wire [1:0]  id_ex_alu_src_a;
    wire [3:0]  id_ex_alu_ctrl;
    wire [1:0]  id_ex_result_src;

    // --- EX 段内部 ---
    wire [31:0] ex_mem_fwd_val;       // 从 EX/MEM 前递回来的值（常规 alu/mdu 结果，jal/jalr 时 pc_plus4）
    wire [31:0] ex_fwd_a, ex_fwd_b;   // 经 fwd_mux 选出的最新 rs1 / rs2
    wire [31:0] ex_alu_a;             // SrcAMux 输出（ex_fwd_a / id_ex_pc / 0）
    wire [31:0] ex_alu_b;             // SrcBMux 输出（ex_fwd_b / id_ex_imm）
    wire [31:0] ex_alu_result;
    /* verilator lint_off UNUSEDSIGNAL */
    wire        ex_alu_zero;
    /* verilator lint_on UNUSEDSIGNAL */
    wire [31:0] ex_mdu_result;        // 自研 RV32M 乘除法器输出
    wire [31:0] ex_result;            // EX 段最终运算结果（MDU 或 ALU）
    wire [31:0] ex_pc_plus4;
    wire [31:0] ex_pc_target;
    reg         ex_branch_cond;       // 6 条 RV32I 条件分支判定
    wire        ex_branch_taken;
    wire        ex_pc_src;
    wire        id_ex_is_load;

    // --- EX/MEM 输出（进入 MEM 段）---
    wire [31:0] ex_mem_alu_result, ex_mem_rd2, ex_mem_pc_plus4;
    wire [4:0]  ex_mem_rd;
    wire [2:0]  ex_mem_funct3;
    wire        ex_mem_reg_write, ex_mem_mem_write;
    wire [1:0]  ex_mem_result_src;

    // --- MEM 段内部 ---
    wire [31:0] mem_load_data;        // load_ext 扩展后的读数据
    wire [31:0] mem_wb_data;          // result_mux 选出的最终写回数据

    // --- MEM/WB 输出（进入 WB 段）---
    wire [31:0] mem_wb_wb_data;
    wire [4:0]  mem_wb_rd;
    wire        mem_wb_reg_write;

    assign pc_if_stall = stall || mdu_busy;

    // =========================================================================
    // 1. IF 段 —— 取指 + IF/ID 级间寄存器
    // =========================================================================
    pc u_pc (
        .clk       (clk),
        .rst       (rst),
        .stall     (pc_if_stall),
        .pc_src    (ex_pc_src),
        .pc_target (ex_pc_target),
        .pc_out    (pc),
        .pc_plus4  (if_pc_plus4)
    );

    if_id_reg u_if_id (
        .clk      (clk),
        .rst      (rst),
        .stall    (pc_if_stall),
        .flush    (flush),
        .pc_in    (pc),
        .inst_in  (inst),
        .pc_out   (if_id_pc),
        .inst_out (if_id_inst)
    );

    // =========================================================================
    // 2. ID 段 —— 指令切片 + 译码 + 立即数 + 寄存器堆(含 WB->ID 旁路) + ID/EX
    // =========================================================================
    assign id_rs1    = if_id_inst[19:15];
    assign id_rs2    = if_id_inst[24:20];
    assign id_rd     = if_id_inst[11:7];
    assign id_funct3 = if_id_inst[14:12];

    controller u_ctrl (
        .inst       (if_id_inst),
        .reg_write  (id_reg_write),
        .alu_src    (id_alu_src),
        .alu_src_a  (id_alu_src_a),
        .alu_ctrl   (id_alu_ctrl),
        .mem_write  (id_mem_write),
        .result_src (id_result_src),
        .branch     (id_branch),
        .jump       (id_jump),
        .jalr       (id_jalr),
        .is_mdu     (id_is_mdu)
    );

    immgen u_immgen (
        .inst (if_id_inst),
        .imm  (id_imm)
    );

    regfile u_rf (
        .clk (clk),
        .rst (rst),
        .we  (mem_wb_reg_write),
        .a1  (id_rs1),
        .a2  (id_rs2),
        .a3  (mem_wb_rd),
        .wd3 (mem_wb_wb_data),
        .rd1 (rf_rd1),
        .rd2 (rf_rd2)
    );

    // WB -> ID 同拍结构冒险旁路（x0 恒 0 不旁路）
    assign id_rd1 = (mem_wb_reg_write && (mem_wb_rd != 5'd0) && (mem_wb_rd == id_rs1)) ? mem_wb_wb_data : rf_rd1;
    assign id_rd2 = (mem_wb_reg_write && (mem_wb_rd != 5'd0) && (mem_wb_rd == id_rs2)) ? mem_wb_wb_data : rf_rd2;

    id_ex_reg u_id_ex (
        .clk            (clk),
        .rst            (rst),
        .hold           (mdu_busy),
        .stall          (stall),
        .flush          (flush),
        .pc_in          (if_id_pc),
        .rd1_in         (id_rd1),
        .rd2_in         (id_rd2),
        .imm_in         (id_imm),
        .rs1_in         (id_rs1),
        .rs2_in         (id_rs2),
        .rd_in          (id_rd),
        .funct3_in      (id_funct3),
        .reg_write_in   (id_reg_write),
        .alu_src_in     (id_alu_src),
        .alu_src_a_in   (id_alu_src_a),
        .alu_ctrl_in    (id_alu_ctrl),
        .mem_write_in   (id_mem_write),
        .result_src_in  (id_result_src),
        .branch_in      (id_branch),
        .jump_in        (id_jump),
        .jalr_in        (id_jalr),
        .is_mdu_in      (id_is_mdu),
        .pc_out         (id_ex_pc),
        .rd1_out        (id_ex_rd1),
        .rd2_out        (id_ex_rd2),
        .imm_out        (id_ex_imm),
        .rs1_out        (id_ex_rs1),
        .rs2_out        (id_ex_rs2),
        .rd_out         (id_ex_rd),
        .funct3_out     (id_ex_funct3),
        .reg_write_out  (id_ex_reg_write),
        .alu_src_out    (id_ex_alu_src),
        .alu_src_a_out  (id_ex_alu_src_a),
        .alu_ctrl_out   (id_ex_alu_ctrl),
        .mem_write_out  (id_ex_mem_write),
        .result_src_out (id_ex_result_src),
        .branch_out     (id_ex_branch),
        .jump_out       (id_ex_jump),
        .jalr_out       (id_ex_jalr),
        .is_mdu_out     (id_ex_is_mdu)
    );

    // =========================================================================
    // 3. EX 段 —— 前递 + ALU + 自研 MDU + 6 路分支/JAL/JALR + hazard_unit + EX/MEM
    // =========================================================================
    assign ex_mem_fwd_val = (ex_mem_result_src == 2'b10) ? ex_mem_pc_plus4 : ex_mem_alu_result;

    fwd_mux u_fwdA (
        .orig       (id_ex_rd1),
        .ex_mem_val (ex_mem_fwd_val),
        .mem_wb_val (mem_wb_wb_data),
        .sel        (fwdA),
        .op         (ex_fwd_a)
    );

    fwd_mux u_fwdB (
        .orig       (id_ex_rd2),
        .ex_mem_val (ex_mem_fwd_val),
        .mem_wb_val (mem_wb_wb_data),
        .sel        (fwdB),
        .op         (ex_fwd_b)
    );

    // SrcAMux（常规 rs1 / AUIPC 用 PC / LUI 用 0）与 SrcBMux（rs2 / imm）
    assign ex_alu_a = (id_ex_alu_src_a == 2'b01) ? id_ex_pc :
                      (id_ex_alu_src_a == 2'b10) ? 32'd0    :
                                                   ex_fwd_a;
    assign ex_alu_b = id_ex_alu_src ? id_ex_imm : ex_fwd_b;

    alu u_alu (
        .a        (ex_alu_a),
        .b        (ex_alu_b),
        .alu_ctrl (id_ex_alu_ctrl),
        .result   (ex_alu_result),
        .zero     (ex_alu_zero)
    );

    // 自研 RV32M 多周期乘除法器（与 ALU 并联，计算期间冻结前端并向 EX/MEM 插气泡）
    mdu u_mdu (
        .clk    (clk),
        .rst    (rst),
        .valid  (id_ex_is_mdu),
        .flush  (1'b0),
        .funct3 (id_ex_funct3),
        .a      (ex_fwd_a),
        .b      (ex_fwd_b),
        .busy   (mdu_busy),
        .done   (mdu_done),
        .result (ex_mdu_result)
    );

    assign ex_result   = id_ex_is_mdu ? ex_mdu_result : ex_alu_result;
    assign ex_pc_plus4 = id_ex_pc + 32'd4;
    assign ex_pc_target = id_ex_jalr ? ((ex_fwd_a + id_ex_imm) & 32'hFFFF_FFFE)
                                     : (id_ex_pc + id_ex_imm);

    // 完整 6 条 RV32I 条件分支判定（使用前递后的最新操作数）
    always @(*) begin
        case (id_ex_funct3)
            3'b000: ex_branch_cond = (ex_fwd_a == ex_fwd_b);                    // BEQ
            3'b001: ex_branch_cond = (ex_fwd_a != ex_fwd_b);                    // BNE
            3'b100: ex_branch_cond = ($signed(ex_fwd_a) <  $signed(ex_fwd_b));  // BLT
            3'b101: ex_branch_cond = ($signed(ex_fwd_a) >= $signed(ex_fwd_b));  // BGE
            3'b110: ex_branch_cond = (ex_fwd_a <  ex_fwd_b);                    // BLTU
            3'b111: ex_branch_cond = (ex_fwd_a >= ex_fwd_b);                    // BGEU
            default: ex_branch_cond = 1'b0;
        endcase
    end

    assign ex_branch_taken = id_ex_branch && ex_branch_cond;
    assign ex_pc_src       = ex_branch_taken || id_ex_jump;
    assign id_ex_is_load   = (id_ex_result_src == 2'b01);

    hazard_unit u_hazard (
        .if_id_rs1        (id_rs1),
        .if_id_rs2        (id_rs2),
        .id_ex_rs1        (id_ex_rs1),
        .id_ex_rs2        (id_ex_rs2),
        .id_ex_rd         (id_ex_rd),
        .id_ex_is_load    (id_ex_is_load),
        .ex_mem_rd        (ex_mem_rd),
        .ex_mem_reg_write (ex_mem_reg_write),
        .mem_wb_rd        (mem_wb_rd),
        .mem_wb_reg_write (mem_wb_reg_write),
        .ex_branch_taken  (ex_branch_taken),
        .ex_jump          (id_ex_jump),
        .fwdA             (fwdA),
        .fwdB             (fwdB),
        .stall            (stall),
        .flush            (flush)
    );

    ex_mem_reg u_ex_mem (
        .clk            (clk),
        .rst            (rst),
        .flush          (mdu_busy),
        .pc_plus4_in    (ex_pc_plus4),
        .alu_result_in  (ex_result),
        .rd2_in         (ex_fwd_b),
        .rd_in          (id_ex_rd),
        .funct3_in      (id_ex_funct3),
        .reg_write_in   (id_ex_reg_write),
        .mem_write_in   (id_ex_mem_write),
        .result_src_in  (id_ex_result_src),
        .pc_plus4_out   (ex_mem_pc_plus4),
        .alu_result_out (ex_mem_alu_result),
        .rd2_out        (ex_mem_rd2),
        .rd_out         (ex_mem_rd),
        .funct3_out     (ex_mem_funct3),
        .reg_write_out  (ex_mem_reg_write),
        .mem_write_out  (ex_mem_mem_write),
        .result_src_out (ex_mem_result_src)
    );

    // =========================================================================
    // 4. MEM 段 —— mem_interface + load_ext + result_mux + MEM/WB
    // =========================================================================
    mem_interface u_mem_if (
        .alu_result       (ex_mem_alu_result),
        .rd2              (ex_mem_rd2),
        .mem_write        (ex_mem_mem_write),
        .funct3           (ex_mem_funct3),
        .mem_address      (mem_address),
        .mem_write_data   (mem_write_data),
        .mem_write_enable (mem_write_enable),
        .mem_byte_enable  (mem_byte_enable)
    );

    load_ext u_load_ext (
        .mem_read_data (mem_read_data),
        .addr_lo       (ex_mem_alu_result[1:0]),
        .funct3        (ex_mem_funct3),
        .load_data     (mem_load_data)
    );

    result_mux u_res_mux (
        .alu_result    (ex_mem_alu_result),
        .mem_read_data (mem_load_data),
        .pc_plus4      (ex_mem_pc_plus4),
        .result_src    (ex_mem_result_src),
        .wb_data       (mem_wb_data)
    );

    mem_wb_reg u_mem_wb (
        .clk           (clk),
        .rst           (rst),
        .wb_data_in    (mem_wb_data),
        .rd_in         (ex_mem_rd),
        .reg_write_in  (ex_mem_reg_write),
        .wb_data_out   (mem_wb_wb_data),
        .rd_out        (mem_wb_rd),
        .reg_write_out (mem_wb_reg_write)
    );

    // =========================================================================
    // 5. WB 观测口输出
    // =========================================================================
    assign reg_write_enable  = mem_wb_reg_write;
    assign reg_write_address = mem_wb_rd;
    assign reg_write_data    = mem_wb_wb_data;

endmodule
