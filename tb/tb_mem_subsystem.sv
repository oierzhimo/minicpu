// tb_mem_subsystem.sv —— MEM 段端到端：mem_interface v3 + load_ext + 256x32 DMEM 模型
// 不依赖 lzm 的 cpu_top，可先自行验证 sb/sh/lb/lh/lbu/lhu
`timescale 1ns/1ps
module tb_mem_subsystem;

    logic [31:0] alu_result = 0;
    logic [31:0] rd2 = 0;
    logic        mem_write = 0;
    logic [2:0]  funct3 = 3'b010;

    wire  [31:0] mem_address, mem_write_data;
    wire         mem_write_enable;
    wire  [3:0]  mem_byte_enable;
    wire  [31:0] mem_read_data;
    wire  [31:0] load_data;

    logic [31:0] dmem [0:255];
    logic clk = 0;
    always #5 clk = ~clk;

    assign mem_read_data = dmem[mem_address[9:2]];

    mem_interface u_mi (
        .alu_result(alu_result), .rd2(rd2), .mem_write(mem_write), .funct3(funct3),
        .mem_address(mem_address), .mem_write_data(mem_write_data),
        .mem_write_enable(mem_write_enable), .mem_byte_enable(mem_byte_enable)
    );

    load_ext u_le (
        .mem_read_data(mem_read_data), .addr_lo(mem_address[1:0]),
        .funct3(funct3), .load_data(load_data)
    );

    always @(posedge clk) if (mem_write_enable) begin
        if (mem_byte_enable[0]) dmem[mem_address[9:2]][7:0]   <= mem_write_data[7:0];
        if (mem_byte_enable[1]) dmem[mem_address[9:2]][15:8]  <= mem_write_data[15:8];
        if (mem_byte_enable[2]) dmem[mem_address[9:2]][23:16] <= mem_write_data[23:16];
        if (mem_byte_enable[3]) dmem[mem_address[9:2]][31:24] <= mem_write_data[31:24];
    end

    task automatic chk(input [31:0] got, input [31:0] exp, input string what);
        if (got !== exp) begin
            $display("FAIL %s: got %h expect %h", what, got, exp);
            $fatal(1);
        end else
            $display("PASS %s = %h", what, got);
    endtask

    task automatic tick; @(posedge clk); #1; endtask

    task automatic sw32(input [31:0] a, input [31:0] v);
        alu_result = a; rd2 = v; funct3 = 3'b010; mem_write = 1; tick(); mem_write = 0; #1;
    endtask

    integer i;
    initial begin
        for (i = 0; i < 256; i = i + 1) dmem[i] = 0;

        // T1: SW 整字
        sw32(32'h40, 32'h11223344);
        chk(dmem[16], 32'h11223344, "T1 SW dmem[16]");
        chk(mem_address, 32'h40, "T1 addr");

        // T2: 读字节（LB）-- 0x44 / 0x33 / 0x22 / 0x11
        alu_result = 32'h40; funct3 = 3'b000; #1; chk(load_data, 32'h00000044, "T2 LB 40");
        alu_result = 32'h41; #1; chk(load_data, 32'h00000033, "T2 LB 41");
        alu_result = 32'h42; #1; chk(load_data, 32'h00000022, "T2 LB 42");
        alu_result = 32'h43; #1; chk(load_data, 32'h00000011, "T2 LB 43");

        // T3: SB 0x41 <- 0xAA  (0x11223344 -> 0x1122AA44)
        alu_result = 32'h41; rd2 = 32'h000000AA; funct3 = 3'b000; mem_write = 1; tick(); mem_write = 0;
        chk(dmem[16], 32'h1122AA44, "T3 SB dmem[16]");
        alu_result = 32'h41; funct3 = 3'b000; #1; chk(load_data, 32'hFFFFFFAA, "T3 LB after SB");

        // T4: SH 0x42 <- 0xBEEF  (0x1122AA44 -> 0xBEEFAA44)
        alu_result = 32'h42; rd2 = 32'h0000BEEF; funct3 = 3'b001; mem_write = 1; tick(); mem_write = 0;
        chk(dmem[16], 32'hBEEFAA44, "T4 SH dmem[16]");
        alu_result = 32'h42; funct3 = 3'b001; #1; chk(load_data, 32'hFFFFBEEF, "T4 LH sign");
        alu_result = 32'h42; funct3 = 3'b101; #1; chk(load_data, 32'h0000BEEF, "T4 LHU");

        // T5: SB 0x40 <- 0xFF  (0xBEEFAA44 -> 0xBEEFAAFF)
        alu_result = 32'h40; rd2 = 32'h000000FF; funct3 = 3'b000; mem_write = 1; tick(); mem_write = 0;
        chk(dmem[16], 32'hBEEFAAFF, "T5 SB dmem[16]");
        alu_result = 32'h40; funct3 = 3'b000; #1; chk(load_data, 32'hFFFFFFFF, "T5 LB sign");
        alu_result = 32'h40; funct3 = 3'b100; #1; chk(load_data, 32'h000000FF, "T5 LBU");

        // T6: SH 0x40 <- 0x8000 (0xBEEFAAFF -> 0xBEEF8000)
        alu_result = 32'h40; rd2 = 32'h00008000; funct3 = 3'b001; mem_write = 1; tick(); mem_write = 0;
        chk(dmem[16], 32'hBEEF8000, "T6 SH dmem[16]");
        alu_result = 32'h40; funct3 = 3'b001; #1; chk(load_data, 32'hFFFF8000, "T6 LH sign");
        alu_result = 32'h40; funct3 = 3'b101; #1; chk(load_data, 32'h00008000, "T6 LHU");

        // T7: LW 整字
        alu_result = 32'h40; funct3 = 3'b010; #1; chk(load_data, 32'hBEEF8000, "T7 LW");

        // T8: 别的字没被写坏
        chk(dmem[17], 32'h00000000, "T8 neighbor untouched");

        $display("ALL MEM_SUBSYSTEM TESTS PASS");
        $finish;
    end
endmodule
