// tb_mem_interface.sv —— mem_interface v3 testbench（含 SB/SH 字节使能）
`timescale 1ns/1ps
module tb_mem_interface;

    logic [31:0] alu_result = 0;
    logic [31:0] rd2 = 0;
    logic        mem_write = 0;
    logic [2:0]  funct3 = 0;
    wire  [31:0] mem_address, mem_write_data;
    wire         mem_write_enable;
    wire  [3:0]  mem_byte_enable;

    mem_interface dut (.alu_result(alu_result), .rd2(rd2), .mem_write(mem_write), .funct3(funct3),
                       .mem_address(mem_address), .mem_write_data(mem_write_data),
                       .mem_write_enable(mem_write_enable), .mem_byte_enable(mem_byte_enable));

    task automatic chk(input [31:0] got, input [31:0] exp, input string what);
        if (got !== exp) begin
            $display("FAIL %s: got %h expect %h", what, got, exp);
            $fatal(1);
        end else
            $display("PASS %s = %h", what, got);
    endtask

    initial begin
        // T1 基础 sw: 全部字节使能 1
        alu_result = 32'h00000040; rd2 = 32'hDEADBEEF; mem_write = 1; funct3 = 3'b010; #1;
        chk(mem_address, 32'h00000040, "T1 mem_address");
        chk(mem_write_data, 32'hDEADBEEF, "T1 sw data");
        chk({31'b0, mem_write_enable}, 32'd1, "T1 mem_write_enable");
        chk({28'b0, mem_byte_enable}, 32'hF, "T1 sw byte_enable=1111");

        // T2-T5 sb: 4 个字节位置
        rd2 = 32'h11223344; mem_write = 1; funct3 = 3'b000;
        alu_result = 32'h00000040; #1;
        chk(mem_write_data, 32'h11223344, "T2 sb a0 data"); chk({28'b0, mem_byte_enable}, 32'h1, "T2 sb a0 be");
        alu_result = 32'h00000041; #1;
        chk(mem_write_data, 32'h22334400, "T3 sb a1 data"); chk({28'b0, mem_byte_enable}, 32'h2, "T3 sb a1 be");
        alu_result = 32'h00000042; #1;
        chk(mem_write_data, 32'h33440000, "T4 sb a2 data"); chk({28'b0, mem_byte_enable}, 32'h4, "T4 sb a2 be");
        alu_result = 32'h00000043; #1;
        chk(mem_write_data, 32'h44000000, "T5 sb a3 data"); chk({28'b0, mem_byte_enable}, 32'h8, "T5 sb a3 be");

        // T6-T7 sh
        funct3 = 3'b001;
        alu_result = 32'h00000040; #1;
        chk(mem_write_data, 32'h11223344, "T6 sh a0 data"); chk({28'b0, mem_byte_enable}, 32'h3, "T6 sh a0 be");
        alu_result = 32'h00000042; #1;
        chk(mem_write_data, 32'h33440000, "T7 sh a2 data"); chk({28'b0, mem_byte_enable}, 32'hC, "T7 sh a2 be");

        // T8 mem_write=0 -> enable 0，地址仍直通
        mem_write = 0; funct3 = 3'b010; alu_result = 32'h00000044; #1;
        chk({31'b0, mem_write_enable}, 32'd0, "T8 mem_write_enable=0");
        chk(mem_address, 32'h00000044, "T8 pass-through address");

        $display("ALL MEM_INTERFACE V3 TESTS PASS");
        $finish;
    end
endmodule
