`timescale 1ns/1ps
// mdu.v —— 自研 RV32M 多周期乘除法单元 (lzm)
// 支持全部 8 条 RV32M 指令（按 inst[14:12] funct3 编码）：
//   3'b000 = MUL    3'b001 = MULH   3'b010 = MULHSU   3'b011 = MULHU
//   3'b100 = DIV    3'b101 = DIVU   3'b110 = REM      3'b111 = REMU
//
// 核心实现（完全不使用 Verilog 内置 * / % 运算符）：
//   1. 乘法器：模拟 Logisim 手算乘法 —— 被乘数每拍左移 1 位，与乘数当前位按位与
//      生成部分积（partial_prod = mul_a & {64{mul_b[0]}}），32 拍累加得 64 位积；
//      借助符号-绝对值预处理与结果符号修正，一套 32 位移位按位与乘法通路覆盖全部 4 条乘法指令。
//   2. 除法器：32 拍无符号恢复余数（Restoring）移位-减法除法器，同时产生商与余数；
//      前置处理 RISC-V 规范规定的除零（商=-1，余=a）与有符号溢出（INT_MIN/-1）边界（1 拍直出）。
//   3. 流水线握手：在 S_IDLE -> S_RUN 边沿锁存 a/b/funct3，避免 EX/MEM 排空导致前递值变化；
//      busy 与 done 均为无组合环信号，可直接接入 cpu_top.v 冻结 PC/IF_ID/ID_EX。

module mdu (
    input  wire        clk,
    input  wire        rst,     // 异步高有效复位（对齐 interface-v2.md）
    input  wire        valid,   // EX 段存在 RV32M 指令（支持电平保持或单拍脉冲）
    input  wire        flush,   // 冲刷当前运算，立刻回到 IDLE
    input  wire [2:0]  funct3,  // RV32M 操作码（inst[14:12]）
    input  wire [31:0] a,       // 操作数 1（已前递的 rs1）
    input  wire [31:0] b,       // 操作数 2（已前递的 rs2）
    output wire        busy,    // 1 = 运算未完成（供流水线拉高 mdu_stall）
    output wire        done,    // 1 = 本拍 result 有效（流水线本拍放行写入 EX/MEM）
    output wire [31:0] result   // 32 位运算结果
);

    // =========================================================================
    // 1. 状态机编码与内部寄存器
    // =========================================================================
    localparam [1:0] S_IDLE = 2'd0;
    localparam [1:0] S_RUN  = 2'd1;
    localparam [1:0] S_DONE = 2'd2;

    reg [1:0]  state;
    reg [4:0]  cnt;          // 0..31 共 32 拍迭代计数

    // 锁存的指令属性与符号控制
    reg [2:0]  funct3_r;
    reg        is_div_r;
    reg        prod_neg_r;   // 乘法最终 64 位积是否取负
    reg        quot_neg_r;   // 除法最终商是否取负
    reg        rem_neg_r;    // 除法最终余数是否取负

    // 乘法器工作寄存器（模拟手算：移位 + 按位与 + 累加）
    reg [63:0] mul_a;        // 被乘数（初始 {32'd0, |a|}，每拍左移 1 位）
    reg [31:0] mul_b;        // 乘数  （初始 |b|，每拍右移 1 位）
    reg [63:0] mul_acc;      // 64 位部分积累加器

    // 除法器工作寄存器（32 拍恢复余数移位减法）
    reg [31:0] div_rem;      // 当前余数寄存器
    reg [31:0] div_quot;     // 初始装入被除数 |a|，每拍左移并从最低位移入新商位
    reg [31:0] div_divisor;  // 除数 |b|

    // 最终结果寄存器
    reg [31:0] result_reg;

    // =========================================================================
    // 2. 启动阶段的组合预处理（符号判断、取绝对值、RISC-V 特殊边界检测）
    // =========================================================================
    wire is_div_in    = funct3[2];
    wire mul_a_signed = (funct3 == 3'b001) || (funct3 == 3'b010); // MULH, MULHSU
    wire mul_b_signed = (funct3 == 3'b001);                       // MULH
    wire div_signed   = (funct3 == 3'b100) || (funct3 == 3'b110); // DIV, REM

    wire a_neg_in     = (is_div_in ? div_signed : mul_a_signed) && a[31];
    wire b_neg_in     = (is_div_in ? div_signed : mul_b_signed) && b[31];

    // 注：对于 -2^31 (32'h8000_0000)，~a + 1 = 32'h8000_0000，作为无符号数恰好等于 +2^31
    wire [31:0] a_mag_in = a_neg_in ? (~a + 32'd1) : a;
    wire [31:0] b_mag_in = b_neg_in ? (~b + 32'd1) : b;

    wire div_by_zero_in  = is_div_in && (b == 32'd0);
    wire div_overflow_in = is_div_in && div_signed && (a == 32'h8000_0000) && (b == 32'hFFFF_FFFF);

    // =========================================================================
    // 3. 乘法器单拍组合数据通路（模拟 Logisim 手算：移位 + 按位与 + 累加）
    // =========================================================================
    wire [63:0] mul_partial  = mul_a & {64{mul_b[0]}};
    wire [63:0] mul_acc_next = mul_acc + mul_partial;
    wire [63:0] mul_final    = prod_neg_r ? (~mul_acc_next + 64'd1) : mul_acc_next;
    wire [31:0] mul_res_out  = (funct3_r == 3'b000) ? mul_final[31:0] : mul_final[63:32];

    // =========================================================================
    // 4. 除法器单拍组合数据通路（32 位无符号恢复余数移位减法）
    // =========================================================================
    wire [32:0] div_rem_shift = {div_rem, div_quot[31]};
    wire [32:0] div_diff      = div_rem_shift - {1'b0, div_divisor};
    // div_diff[32] == 1 表示不够减（借位），商当前位补 0 并恢复为 div_rem_shift
    // div_diff[32] == 0 表示够减，商当前位补 1 并更新余数为 div_diff
    wire [31:0] div_rem_next  = div_diff[32] ? div_rem_shift[31:0] : div_diff[31:0];
    wire [31:0] div_quot_next = {div_quot[30:0], ~div_diff[32]};

    wire [31:0] div_quot_final = quot_neg_r ? (~div_quot_next + 32'd1) : div_quot_next;
    wire [31:0] div_rem_final  = rem_neg_r  ? (~div_rem_next  + 32'd1) : div_rem_next;
    wire [31:0] div_res_out    = funct3_r[1] ? div_rem_final : div_quot_final;

    // =========================================================================
    // 5. 状态机与迭代时序逻辑
    // =========================================================================
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state       <= S_IDLE;
            cnt         <= 5'd0;
            funct3_r    <= 3'd0;
            is_div_r    <= 1'b0;
            prod_neg_r  <= 1'b0;
            quot_neg_r  <= 1'b0;
            rem_neg_r   <= 1'b0;
            mul_a       <= 64'd0;
            mul_b       <= 32'd0;
            mul_acc     <= 64'd0;
            div_rem     <= 32'd0;
            div_quot    <= 32'd0;
            div_divisor <= 32'd0;
            result_reg  <= 32'd0;
        end else if (flush) begin
            state <= S_IDLE;
            cnt   <= 5'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (valid) begin
                        funct3_r   <= funct3;
                        is_div_r   <= is_div_in;
                        prod_neg_r <= a_neg_in ^ b_neg_in;
                        quot_neg_r <= a_neg_in ^ b_neg_in;
                        rem_neg_r  <= a_neg_in;
                        cnt        <= 5'd0;

                        if (div_by_zero_in) begin
                            // RISC-V 规范：除 0 不触发异常；DIV/DIVU 返回 -1，REM/REMU 返回被除数 a
                            result_reg <= funct3[1] ? a : 32'hFFFF_FFFF;
                            state      <= S_DONE;
                        end else if (div_overflow_in) begin
                            // RISC-V 规范：(-2^31) / (-1) 溢出；DIV 返回 -2^31，REM 返回 0
                            result_reg <= funct3[1] ? 32'd0 : 32'h8000_0000;
                            state      <= S_DONE;
                        end else if (!is_div_in) begin
                            // 装载乘法器（模拟手算移位按位与）
                            mul_a   <= {32'd0, a_mag_in};
                            mul_b   <= b_mag_in;
                            mul_acc <= 64'd0;
                            state   <= S_RUN;
                        end else begin
                            // 装载除法器（恢复余数移位减法）
                            div_rem     <= 32'd0;
                            div_quot    <= a_mag_in;
                            div_divisor <= b_mag_in;
                            state       <= S_RUN;
                        end
                    end
                end

                S_RUN: begin
                    if (!is_div_r) begin
                        mul_acc <= mul_acc_next;
                        mul_a   <= {mul_a[62:0], 1'b0};
                        mul_b   <= {1'b0, mul_b[31:1]};
                    end else begin
                        div_rem  <= div_rem_next;
                        div_quot <= div_quot_next;
                    end

                    if (cnt == 5'd31) begin
                        result_reg <= is_div_r ? div_res_out : mul_res_out;
                        state      <= S_DONE;
                        cnt        <= 5'd0;
                    end else begin
                        cnt <= cnt + 5'd1;
                    end
                end

                S_DONE: begin
                    // 结果已在本拍输出，上升沿后回到 IDLE，支持下一拍背靠背接收新 MDU 指令
                    state <= S_IDLE;
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

    // =========================================================================
    // 6. 输出信号（无组合环）
    // =========================================================================
    assign done   = (state == S_DONE) && !flush;
    assign busy   = !flush && ((state == S_RUN) || (valid && (state == S_IDLE)));
    assign result = result_reg;

endmodule
