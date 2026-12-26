`timescale 1ns/1ps
module tb_mem_interface;
    logic [31:0] alu_result = 0, rd2 = 0;
    logic        mem_write = 0;
    wire  [31:0] mem_address, mem_write_data;
    wire         mem_write_enable;
    wire  [3:0]  mem_byte_enable;

    mem_interface dut(
        .alu_result(alu_result), .rd2(rd2), .mem_write(mem_write),
        .mem_address(mem_address), .mem_write_data(mem_write_data),
        .mem_write_enable(mem_write_enable), .mem_byte_enable(mem_byte_enable)
    );

    task automatic chk(input [31:0] got, input [31:0] exp, input string what);
        if (got !== exp) begin $display("FAIL %s: got %h expect %h", what, got, exp); $fatal(1); end
        else $display("PASS %s = %h", what, got);
    endtask

    initial begin
        alu_result = 32'h00000040; rd2 = 32'h12345678; mem_write = 1; #1;
        chk(mem_address,      32'h00000040, "mem_address = alu_result");
        chk(mem_write_data,   32'h12345678, "mem_write_data = rd2");
        chk(mem_write_enable, 32'd1,        "mem_write_enable = 1");
        chk(mem_byte_enable,  32'h0000000F, "mem_byte_enable = 1111");
        mem_write = 0; #1;
        chk(mem_write_enable, 32'd0, "mem_write_enable = 0 (mem_write=0)");
        alu_result = 32'h00000080; #1;
        chk(mem_address, 32'h00000080, "mem_address follows alu_result");
        $display("ALL MEM_INTERFACE TESTS PASS");
        $finish;
    end
endmodule
