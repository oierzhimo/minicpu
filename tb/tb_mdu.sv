`timescale 1ns/1ps
// tb_mdu.sv —— 自研 RV32M 乘除法单元 (rtl/mdu.v) 全面验证测试平台
// 覆盖：
//   1. 8 条指令（MUL/MULH/MULHSU/MULHU/DIV/DIVU/REM/REMU）定向与边界用例
//   2. 除零、有符号溢出 INT_MIN/-1、无符号同名边界、全符号组合
//   3. 电平保持 valid + 运行期间篡改输入（验证操作数锁存防前递排空破坏）
//   4. 背靠背连续发起（零空闲气泡）与中途 flush 取消恢复测试
//   5. 2000 组随机向量与 64 位参考模型全自动对拍

module tb_mdu;
    logic        clk = 1'b0;
    logic        rst = 1'b0;
    logic        valid = 1'b0;
    logic        flush = 1'b0;
    logic [2:0]  funct3 = 3'd0;
    logic [31:0] a = 32'd0;
    logic [31:0] b = 32'd0;

    wire         busy;
    wire         done;
    wire  [31:0] result;

    mdu dut (
        .clk    (clk),
        .rst    (rst),
        .valid  (valid),
        .flush  (flush),
        .funct3 (funct3),
        .a      (a),
        .b      (b),
        .busy   (busy),
        .done   (done),
        .result (result)
    );

    initial forever #5 clk = ~clk;

    localparam [2:0] F3_MUL    = 3'b000;
    localparam [2:0] F3_MULH   = 3'b001;
    localparam [2:0] F3_MULHSU = 3'b010;
    localparam [2:0] F3_MULHU  = 3'b011;
    localparam [2:0] F3_DIV    = 3'b100;
    localparam [2:0] F3_DIVU   = 3'b101;
    localparam [2:0] F3_REM    = 3'b110;
    localparam [2:0] F3_REMU   = 3'b111;

    int pass_cnt = 0;

    // -------------------------------------------------------------------------
    // 参考黄金模型（严格遵循 RISC-V RV32M 规范）
    // -------------------------------------------------------------------------
    function automatic logic [31:0] golden_mdu(
        input logic [2:0]  f3,
        input logic [31:0] op_a,
        input logic [31:0] op_b
    );
        logic signed [63:0] sa, sb;
        logic        [63:0] ua, ub, prod64;
        logic signed [31:0] sa32, sb32;
        begin
            sa     = {{32{op_a[31]}}, op_a};
            sb     = {{32{op_b[31]}}, op_b};
            ua     = {32'd0, op_a};
            ub     = {32'd0, op_b};
            sa32   = $signed(op_a);
            sb32   = $signed(op_b);
            prod64 = 64'd0;

            case (f3)
                F3_MUL: begin
                    prod64     = ua * ub;
                    golden_mdu = prod64[31:0];
                end
                F3_MULH: begin
                    prod64     = 64'(sa * sb);
                    golden_mdu = prod64[63:32];
                end
                F3_MULHSU: begin
                    prod64     = 64'(sa * $signed(ub)); // ub[63:32]=0，按正数参与 64 位有符号乘
                    golden_mdu = prod64[63:32];
                end
                F3_MULHU: begin
                    prod64     = ua * ub;
                    golden_mdu = prod64[63:32];
                end
                F3_DIV: begin
                    if (op_b == 32'd0)
                        golden_mdu = 32'hFFFF_FFFF;
                    else if (op_a == 32'h8000_0000 && op_b == 32'hFFFF_FFFF)
                        golden_mdu = 32'h8000_0000;
                    else
                        golden_mdu = sa32 / sb32;
                end
                F3_DIVU: begin
                    if (op_b == 32'd0)
                        golden_mdu = 32'hFFFF_FFFF;
                    else
                        golden_mdu = op_a / op_b;
                end
                F3_REM: begin
                    if (op_b == 32'd0)
                        golden_mdu = op_a;
                    else if (op_a == 32'h8000_0000 && op_b == 32'hFFFF_FFFF)
                        golden_mdu = 32'd0;
                    else
                        golden_mdu = sa32 % sb32;
                end
                F3_REMU: begin
                    if (op_b == 32'd0)
                        golden_mdu = op_a;
                    else
                        golden_mdu = op_a % op_b;
                end
            endcase
        end
    endfunction

    // -------------------------------------------------------------------------
    // 通用执行任务：模拟流水线 EX 段电平保持 valid 直到 done=1，并校验周期数与结果
    // -------------------------------------------------------------------------
    task automatic run_and_check(
        input logic [2:0]  f3,
        input logic [31:0] op_a,
        input logic [31:0] op_b,
        input int          exp_cycles,
        input bit          corrupt_during_run,
        input string       tag,
        input bit          verbose
    );
        logic [31:0] exp;
        int cyc;
        begin
            exp = golden_mdu(f3, op_a, op_b);

            @(negedge clk);
            valid  = 1'b1;
            flush  = 1'b0;
            funct3 = f3;
            a      = op_a;
            b      = op_b;
            #1;

            if (!busy || done) begin
                $display("FAIL [%s] start handshake: busy=%b done=%b (expect 1, 0)", tag, busy, done);
                $fatal(1);
            end

            cyc = 0;
            while (!done) begin
                @(posedge clk);
                cyc++;
                if (cyc > 40) begin
                    $display("FAIL [%s] timeout waiting for done!", tag);
                    $fatal(1);
                end
                @(negedge clk);
                // 验证操作数锁存：即使 EX/MEM 排空后输入端变化，也不影响正在执行的运算
                if (corrupt_during_run && cyc == 2 && !done) begin
                    a      = 32'hDEAD_BEEF;
                    b      = 32'hCAFE_BABE;
                    funct3 = ~f3;
                end
            end

            if (busy !== 1'b0) begin
                $display("FAIL [%s] busy should be 0 when done=1, got busy=%b", tag, busy);
                $fatal(1);
            end
            if (cyc !== exp_cycles) begin
                $display("FAIL [%s] cycle count mismatch: got %0d expect %0d", tag, cyc, exp_cycles);
                $fatal(1);
            end
            if (result !== exp) begin
                $display("FAIL [%s] f3=%03b a=%h b=%h: got %h expect %h",
                         tag, f3, op_a, op_b, result, exp);
                $fatal(1);
            end

            pass_cnt++;
            if (verbose)
                $display("PASS [%s] f3=%03b a=%h b=%h => %h (%0d cyc)",
                         tag, f3, op_a, op_b, result, cyc);

            // 模拟 EX 段在 done 拍上升沿放行后撤回 valid
            @(posedge clk);
            @(negedge clk);
            valid = 1'b0;
        end
    endtask

    // -------------------------------------------------------------------------
    // 背靠背连续发起测试（零空闲间隔）
    // -------------------------------------------------------------------------
    task automatic test_back_to_back();
        logic [31:0] exp1, exp2;
        int cyc;
        begin
            exp1 = golden_mdu(F3_MUL, 32'd12345, 32'd6789);
            exp2 = golden_mdu(F3_DIV, 32'hFFFF_FF9C, 32'd7); // -100 / 7 = -14

            // 第 1 条指令：MUL
            @(negedge clk);
            valid = 1'b1; flush = 1'b0; funct3 = F3_MUL; a = 32'd12345; b = 32'd6789;
            cyc = 0;
            while (!done) begin
                @(posedge clk);
                cyc++;
                @(negedge clk);
            end
            if (result !== exp1 || cyc !== 33) begin
                $display("FAIL [B2B-1] got %h (%0d cyc) expect %h (33 cyc)", result, cyc, exp1);
                $fatal(1);
            end

            // 第 1 条在 done 拍上升沿提交，紧接着下一拍直接切换为第 2 条指令（valid 始终为 1）
            @(posedge clk);
            @(negedge clk);
            funct3 = F3_DIV; a = 32'hFFFF_FF9C; b = 32'd7;
            #1;
            if (!busy || done) begin
                $display("FAIL [B2B-2] expected immediate restart: busy=%b done=%b", busy, done);
                $fatal(1);
            end

            cyc = 0;
            while (!done) begin
                @(posedge clk);
                cyc++;
                @(negedge clk);
            end
            if (result !== exp2 || cyc !== 33) begin
                $display("FAIL [B2B-2] got %h (%0d cyc) expect %h (33 cyc)", result, cyc, exp2);
                $fatal(1);
            end

            @(posedge clk);
            @(negedge clk);
            valid = 1'b0;
            pass_cnt += 2;
            $display("PASS [B2B] back-to-back MUL -> DIV zero-bubble transition verified");
        end
    endtask

    // -------------------------------------------------------------------------
    // 中途 flush 取消测试
    // -------------------------------------------------------------------------
    task automatic test_mid_flush();
        begin
            @(negedge clk);
            valid = 1'b1; flush = 1'b0; funct3 = F3_DIV; a = 32'd999999; b = 32'd13;
            repeat (10) @(posedge clk);

            // 运行至第 10 拍时拉高 flush
            @(negedge clk);
            flush = 1'b1;
            #1;
            if (busy !== 1'b0 || done !== 1'b0) begin
                $display("FAIL [FLUSH] busy=%b done=%b should both be 0 when flush=1", busy, done);
                $fatal(1);
            end
            @(posedge clk);
            @(negedge clk);
            flush = 1'b0;
            valid = 1'b0;
            #1;
            if (busy !== 1'b0 || done !== 1'b0) begin
                $display("FAIL [FLUSH] did not return to IDLE cleanly: busy=%b done=%b", busy, done);
                $fatal(1);
            end

            // flush 之后立刻跑一条正常 MUL，确认无残留状态污染
            run_and_check(F3_MULH, 32'h8000_0000, 32'h7FFF_FFFF, 33, 1'b0, "POST-FLUSH MULH", 1'b1);
            pass_cnt++;
            $display("PASS [FLUSH] mid-run flush & clean recovery verified");
        end
    endtask

    // -------------------------------------------------------------------------
    // 主测试流程
    // -------------------------------------------------------------------------
    logic [31:0] corners [0:11];
    logic [31:0] rng_state;

    function automatic logic [31:0] next_rand();
        begin
            // 确定性 xorshift32，确保跨平台复现一致
            rng_state = rng_state ^ (rng_state << 13);
            rng_state = rng_state ^ (rng_state >> 17);
            rng_state = rng_state ^ (rng_state << 5);
            return rng_state;
        end
    endfunction

    initial begin
        corners[0]  = 32'h0000_0000;
        corners[1]  = 32'h0000_0001;
        corners[2]  = 32'hFFFF_FFFF; // -1 / UINT_MAX
        corners[3]  = 32'h7FFF_FFFF; // INT_MAX
        corners[4]  = 32'h8000_0000; // INT_MIN
        corners[5]  = 32'h8000_0001;
        corners[6]  = 32'hFFFF_FFFE; // -2
        corners[7]  = 32'h0000_0002;
        corners[8]  = 32'h1234_5678;
        corners[9]  = 32'h9ABC_DEF0;
        corners[10] = 32'h0001_0000;
        corners[11] = 32'hFFFF_0000;

        // 异步复位检查
        rst = 1'b1;
        #12;
        if (busy !== 1'b0 || done !== 1'b0 || result !== 32'd0) begin
            $display("FAIL [RST] unexpected reset output: busy=%b done=%b result=%h", busy, done, result);
            $fatal(1);
        end
        rst = 1'b0;

        $display("=== 1. Directed Multiplication Tests (Shift-AND-Add) ===");
        run_and_check(F3_MUL,    32'd51,          32'd5,          33, 1'b1, "MUL pos*pos (latch chk)", 1'b1);
        run_and_check(F3_MUL,    32'hFFFF_FFF9,   32'd7,          33, 1'b0, "MUL neg*pos",             1'b1);
        run_and_check(F3_MUL,    32'hFFFF_FFF9,   32'hFFFF_FFFB,  33, 1'b0, "MUL neg*neg",             1'b1);
        run_and_check(F3_MUL,    32'h8000_0000,   32'h8000_0000,  33, 1'b0, "MUL INT_MIN*INT_MIN",     1'b1);
        run_and_check(F3_MULH,   32'h7FFF_FFFF,   32'h7FFF_FFFF,  33, 1'b0, "MULH INT_MAX*INT_MAX",    1'b1);
        run_and_check(F3_MULH,   32'h8000_0000,   32'h8000_0000,  33, 1'b0, "MULH INT_MIN*INT_MIN",    1'b1);
        run_and_check(F3_MULH,   32'h8000_0000,   32'hFFFF_FFFF,  33, 1'b0, "MULH INT_MIN*-1",         1'b1);
        run_and_check(F3_MULH,   32'h8000_0000,   32'd0,          33, 1'b0, "MULH INT_MIN*0",          1'b1);
        run_and_check(F3_MULHSU, 32'hFFFF_FFFF,   32'hFFFF_FFFF,  33, 1'b1, "MULHSU -1*UINT_MAX",      1'b1);
        run_and_check(F3_MULHSU, 32'h8000_0000,   32'hFFFF_FFFF,  33, 1'b0, "MULHSU INT_MIN*UINT_MAX", 1'b1);
        run_and_check(F3_MULHSU, 32'h7FFF_FFFF,   32'hFFFF_FFFF,  33, 1'b0, "MULHSU INT_MAX*UINT_MAX", 1'b1);
        run_and_check(F3_MULHU,  32'hFFFF_FFFF,   32'hFFFF_FFFF,  33, 1'b0, "MULHU UINT_MAX*UINT_MAX", 1'b1);

        $display("=== 2. Directed Division/Remainder & RISC-V Corner Tests ===");
        run_and_check(F3_DIV,    32'd7,           32'd3,          33, 1'b1, "DIV +7/+3 (latch chk)",   1'b1);
        run_and_check(F3_DIV,    32'hFFFF_FFF9,   32'd3,          33, 1'b0, "DIV -7/+3",               1'b1);
        run_and_check(F3_DIV,    32'd7,           32'hFFFF_FFFD,  33, 1'b0, "DIV +7/-3",               1'b1);
        run_and_check(F3_DIV,    32'hFFFF_FFF9,   32'hFFFF_FFFD,  33, 1'b0, "DIV -7/-3",               1'b1);
        run_and_check(F3_REM,    32'hFFFF_FFF9,   32'd3,          33, 1'b0, "REM -7/+3",               1'b1);
        run_and_check(F3_REM,    32'd7,           32'hFFFF_FFFD,  33, 1'b0, "REM +7/-3",               1'b1);
        run_and_check(F3_REM,    32'hFFFF_FFF9,   32'hFFFF_FFFD,  33, 1'b0, "REM -7/-3",               1'b1);
        // RISC-V 除零边界（1 拍直出）
        run_and_check(F3_DIV,    32'd12345,       32'd0,           1, 1'b0, "DIV by zero",             1'b1);
        run_and_check(F3_DIVU,   32'h8000_0000,   32'd0,           1, 1'b0, "DIVU by zero",            1'b1);
        run_and_check(F3_REM,    32'hFFFF_FF9C,   32'd0,           1, 1'b0, "REM by zero",             1'b1);
        run_and_check(F3_REMU,   32'hDEAD_BEEF,   32'd0,           1, 1'b0, "REMU by zero",            1'b1);
        // RISC-V 有符号溢出边界（1 拍直出）与无符号非溢出对比
        run_and_check(F3_DIV,    32'h8000_0000,   32'hFFFF_FFFF,   1, 1'b0, "DIV INT_MIN/-1 overflow", 1'b1);
        run_and_check(F3_REM,    32'h8000_0000,   32'hFFFF_FFFF,   1, 1'b0, "REM INT_MIN/-1 overflow", 1'b1);
        run_and_check(F3_DIVU,   32'h8000_0000,   32'hFFFF_FFFF,  33, 1'b0, "DIVU 0x80000000/UINTMAX", 1'b1);
        run_and_check(F3_REMU,   32'h8000_0000,   32'hFFFF_FFFF,  33, 1'b0, "REMU 0x80000000/UINTMAX", 1'b1);
        // 极端 MSB=1 余数与被除数测试
        run_and_check(F3_DIV,    32'h8000_0000,   32'd1,          33, 1'b0, "DIV INT_MIN/1",           1'b1);
        run_and_check(F3_DIV,    32'h8000_0000,   32'hFFFF_FFFE,  33, 1'b0, "DIV INT_MIN/-2",          1'b1);
        run_and_check(F3_REMU,   32'h8000_0000,   32'h8000_0001,  33, 1'b0, "REMU MSB=1 remainder",    1'b1);
        run_and_check(F3_DIVU,   32'hFFFF_FFFF,   32'd1,          33, 1'b0, "DIVU UINT_MAX/1",         1'b1);
        run_and_check(F3_DIVU,   32'hFFFF_FFFF,   32'hFFFF_FFFF,  33, 1'b0, "DIVU UINT_MAX/UINT_MAX",  1'b1);

        $display("=== 3. Pipeline Handshake Tests (Back-to-Back & Mid-Run Flush) ===");
        test_back_to_back();
        test_mid_flush();

        $display("=== 4. Exhaustive Corner Matrix (12x12 x 8 ops = 1152 cases) ===");
        for (int op = 0; op < 8; op++) begin
            for (int i = 0; i < 12; i++) begin
                for (int j = 0; j < 12; j++) begin
                    logic [2:0]  f3_c;
                    logic [31:0] ca, cb;
                    int          ecyc;
                    f3_c = op[2:0];
                    ca   = corners[i];
                    cb   = corners[j];
                    if (f3_c[2] && ((cb == 32'd0) ||
                        ((f3_c == F3_DIV || f3_c == F3_REM) && ca == 32'h8000_0000 && cb == 32'hFFFF_FFFF)))
                        ecyc = 1;
                    else
                        ecyc = 33;
                    run_and_check(f3_c, ca, cb, ecyc, 1'b0, "CORNER", 1'b0);
                end
            end
        end
        $display("PASS [CORNER MATRIX] 1152/1152 corner cases matched");

        $display("=== 5. Randomized Differential Tests (2000 cases) ===");
        rng_state = 32'h2026_0510;
        for (int k = 0; k < 2000; k++) begin
            logic [2:0]  f3_r;
            logic [31:0] ra, rb;
            int          ecyc;
            f3_r = k[2:0];
            ra   = next_rand();
            rb   = next_rand();
            if (f3_r[2] && ((rb == 32'd0) ||
                ((f3_r == F3_DIV || f3_r == F3_REM) && ra == 32'h8000_0000 && rb == 32'hFFFF_FFFF)))
                ecyc = 1;
            else
                ecyc = 33;
            run_and_check(f3_r, ra, rb, ecyc, 1'b0, "RAND", 1'b0);
        end
        $display("PASS [RANDOM] 2000/2000 random cases matched");

        $display("Total checks passed: %0d", pass_cnt);
        $display("ALL MDU TESTS PASS");
        $finish;
    end
endmodule
