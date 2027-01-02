`timescale 1ns/1ps
// tb_cpu_top.sv —— 5 级流水线整机集成测试 (lzm)
// 加载官方 73 条标准测试机器码（04_standard_comments.expected.txt），
// 跑完并自动比对全部 30 个 DMEM 期望值，同时输出流水线重叠/冒险统计日志。

module tb_cpu_top;
    logic        clk = 0;
    logic        rst = 1;

    wire [31:0]  pc;
    wire [31:0]  inst;
    wire [31:0]  mem_address;
    wire [31:0]  mem_write_data;
    wire         mem_write_enable;
    wire [3:0]   mem_byte_enable;
    wire [31:0]  mem_read_data;
    wire         reg_write_enable;
    wire [4:0]   reg_write_address;
    wire [31:0]  reg_write_data;

    // IMEM & DMEM 模型（各 256 words = 1KB，对齐官方模板与 docs/cpu_top_wiring.md）
    reg [31:0] imem [0:255];
    reg [31:0] dmem [0:255];

    assign inst          = imem[pc[9:2]];
    assign mem_read_data = dmem[mem_address[9:2]];

    always @(posedge clk) begin
        if (mem_write_enable) begin
            if (mem_byte_enable[0]) dmem[mem_address[9:2]][7:0]   <= mem_write_data[7:0];
            if (mem_byte_enable[1]) dmem[mem_address[9:2]][15:8]  <= mem_write_data[15:8];
            if (mem_byte_enable[2]) dmem[mem_address[9:2]][23:16] <= mem_write_data[23:16];
            if (mem_byte_enable[3]) dmem[mem_address[9:2]][31:24] <= mem_write_data[31:24];
        end
    end

    cpu_top dut (
        .clk               (clk),
        .rst               (rst),
        .pc                (pc),
        .inst              (inst),
        .mem_address       (mem_address),
        .mem_write_data    (mem_write_data),
        .mem_write_enable  (mem_write_enable),
        .mem_byte_enable   (mem_byte_enable),
        .mem_read_data     (mem_read_data),
        .reg_write_enable  (reg_write_enable),
        .reg_write_address (reg_write_address),
        .reg_write_data    (reg_write_data)
    );

    /* verilator lint_off BLKSEQ */
    always #5 clk = ~clk;
    /* verilator lint_on BLKSEQ */

    // 官方 30 个期望 DMEM word（与 tests/check_dmem.py 逐项一致）
    localparam int NUM_CHECKS = 30;
    logic [31:0] exp_dmem [0:NUM_CHECKS-1];
    string       exp_desc [0:NUM_CHECKS-1];

    integer i;
    int cycle;
    int stall_cnt;
    int flush_cnt;
    int fwd_cnt;
    bit halted;
    int drain;
    int passed;

    initial begin
        // 初始化存储器
        for (i = 0; i < 256; i = i + 1) begin
            imem[i] = 32'h0000_0013; // NOP
            dmem[i] = 32'd0;
        end
        $readmemh("assembler/tests/04_standard_comments.expected.txt", imem);

        // 初始化 30 个期望 DMEM 校验项
        exp_dmem[ 0] = 32'h00000029; exp_desc[ 0] = "addi: 51 + (-10) = 41";
        exp_dmem[ 1] = 32'hffffffff; exp_desc[ 1] = "addi: -1";
        exp_dmem[ 2] = 32'h00000400; exp_desc[ 2] = "addi: imm 0x400 (funct7 trap)";
        exp_dmem[ 3] = 32'h00000000; exp_desc[ 3] = "addi: -7 + 7 = 0";
        exp_dmem[ 4] = 32'hfffffeff; exp_desc[ 4] = "sw: -257";
        exp_dmem[ 5] = 32'h00000011; exp_desc[ 5] = "sw: 17";
        exp_dmem[ 6] = 32'hfffffffb; exp_desc[ 6] = "sw: -5";
        exp_dmem[ 7] = 32'h00000123; exp_desc[ 7] = "sw: 0x123";
        exp_dmem[ 8] = 32'h00000038; exp_desc[ 8] = "add: 51 + 5 = 56";
        exp_dmem[ 9] = 32'h00000000; exp_desc[ 9] = "add: -7 + 7 = 0";
        exp_dmem[10] = 32'h0000002e; exp_desc[10] = "sub: 51 - 5 = 46";
        exp_dmem[11] = 32'hfffffff2; exp_desc[11] = "sub: -7 - 7 = -14";
        exp_dmem[12] = 32'h00000001; exp_desc[12] = "and: 51 & 5 = 1";
        exp_dmem[13] = 32'h00000033; exp_desc[13] = "and: 0xfffffeff & 51";
        exp_dmem[14] = 32'h00000003; exp_desc[14] = "andi: 51 & 3 = 3";
        exp_dmem[15] = 32'h000000ff; exp_desc[15] = "andi: 0xfffffeff & 0x0ff";
        exp_dmem[16] = 32'h00000037; exp_desc[16] = "or: 51 | 5 = 55";
        exp_dmem[17] = 32'hfffffffb; exp_desc[17] = "or: 51 | -7";
        exp_dmem[18] = 32'h00000335; exp_desc[18] = "ori: 5 | 0x330";
        exp_dmem[19] = 32'hffffffff; exp_desc[19] = "ori: 0 | -1";
        exp_dmem[20] = 32'h00000001; exp_desc[20] = "slt: -7 < 7";
        exp_dmem[21] = 32'h00000000; exp_desc[21] = "slt: 7 < -7";
        exp_dmem[22] = 32'h00000001; exp_desc[22] = "slti: -7 < 0";
        exp_dmem[23] = 32'h00000000; exp_desc[23] = "slti: 1 < 0";
        exp_dmem[24] = 32'hfffffeff; exp_desc[24] = "lw: from 0x10 (load-use)";
        exp_dmem[25] = 32'hfffffffb; exp_desc[25] = "lw: from 0x18 (load-use)";
        exp_dmem[26] = 32'h00000001; exp_desc[26] = "bne: taken (flush)";
        exp_dmem[27] = 32'h00000000; exp_desc[27] = "bne: not taken";
        exp_dmem[28] = 32'h0000010c; exp_desc[28] = "jal: first link address";
        exp_dmem[29] = 32'h00000118; exp_desc[29] = "jal: second link address";

        // 释放异步复位
        #12 rst = 0;

        cycle     = 0;
        stall_cnt = 0;
        flush_cnt = 0;
        fwd_cnt   = 0;
        halted    = 0;
        drain     = 0;

        $display("=== 5-Stage Pipeline Execution Trace (sample / hazard events) ===");
        while (cycle < 400) begin
            @(posedge clk);
            #1;
            cycle = cycle + 1;

            if (dut.stall) stall_cnt = stall_cnt + 1;
            if (dut.flush) flush_cnt = flush_cnt + 1;
            if (dut.fwdA != 2'b00 || dut.fwdB != 2'b00) fwd_cnt = fwd_cnt + 1;

            // 打印前 10 拍重叠执行，以及所有 stall/flush 关键冒险周期
            if (cycle <= 10 || dut.stall || dut.flush) begin
                $display("cyc=%03d | IF_pc=%03h ID_pc=%03h EX_pc=%03h | stall=%b flush=%b fwdA=%b fwdB=%b | WB(we=%b x%02d=%08h)",
                         cycle, pc, dut.if_id_pc, dut.id_ex_pc,
                         dut.stall, dut.flush, dut.fwdA, dut.fwdB,
                         reg_write_enable, reg_write_address, reg_write_data);
            end

            // 当 halt 标记 0x00100073 进入 ID 段（未被冲刷）时，再排空 4 拍让前序 sw 写完 DMEM
            if (!halted && dut.if_id_inst == 32'h0010_0073) begin
                halted = 1;
                drain  = 4;
            end else if (halted) begin
                if (drain == 0) break;
                drain = drain - 1;
            end
        end

        if (!halted) begin
            $display("FAIL: CPU did not reach halt marker 0x00100073 within 400 cycles!");
            $fatal(1);
        end

        $display("\n=== Pipeline Summary ===");
        $display("Total cycles: %0d | Forwarding cycles: %0d | Load-Use stalls: %0d | Branch/Jump flushes: %0d",
                 cycle, fwd_cnt, stall_cnt, flush_cnt);

        $display("\n=== DMEM Verification (30 Official Words) ===");
        passed = 0;
        for (i = 0; i < NUM_CHECKS; i = i + 1) begin
            if (dmem[i] === exp_dmem[i]) begin
                $display("PASS [0x%02x] = %08h  (%s)", i * 4, dmem[i], exp_desc[i]);
                passed = passed + 1;
            end else begin
                $display("FAIL [0x%02x] got %08h expect %08h  (%s)", i * 4, dmem[i], exp_dmem[i], exp_desc[i]);
            end
        end

        $display("\nResult: %0d/%0d DMEM words matched.", passed, NUM_CHECKS);
        if (passed != NUM_CHECKS) begin
            $fatal(1);
        end
        $display("ALL CPU_TOP 5-STAGE PIPELINE TESTS PASS");
        $finish;
    end
endmodule
