`timescale 1ns/1ps
module tb_result_mux;

    logic [31:0] alu_result = 0, mem_read_data = 0, pc_plus4 = 0;
    logic [1:0]  result_src = 0;
    wire  [31:0] wb_data;

    result_mux dut(.alu_result(alu_result), .mem_read_data(mem_read_data),
                   .pc_plus4(pc_plus4), .result_src(result_src), .wb_data(wb_data));

    task automatic chk(input [31:0] got, input [31:0] exp, input string what);
        if (got !== exp) begin
            $display("FAIL %s: got %h expect %h", what, got, exp);
            $fatal(1);
        end else $display("PASS %s = %h", what, got);
    endtask

    logic [31:0] pat [0:3];
    integer j;

    initial begin
        // ---------- 基本 4 个 case（control 穷举） ----------
        alu_result = 32'd1; mem_read_data = 32'd2; pc_plus4 = 32'd4;
        result_src = 2'b00; #1; chk(wb_data, 32'd1, "00 alu_result");
        result_src = 2'b01; #1; chk(wb_data, 32'd2, "01 mem_read_data");
        result_src = 2'b10; #1; chk(wb_data, 32'd4, "10 pc_plus4");
        result_src = 2'b11; #1; chk(wb_data, 32'd0, "11 default 0");

        // ---------- 32 位边界 / 花样向量：4 pattern × 3 个有效 select ----------
        pat[0] = 32'hDEADBEEF;
        pat[1] = 32'h80000000;   // 只有最高位 -> 抓位宽
        pat[2] = 32'hFFFFFFFF;   // 全 1
        pat[3] = 32'h55555555;   // 隔位 1

        for (j = 0; j < 4; j = j + 1) begin
            alu_result    = pat[j];
            mem_read_data = ~pat[j];
            pc_plus4      = pat[j] ^ 32'hA5A5A5A5;
            result_src = 2'b00; #1; chk(wb_data, alu_result,    "32b alu_result");
            result_src = 2'b01; #1; chk(wb_data, mem_read_data, "32b mem_read_data");
            result_src = 2'b10; #1; chk(wb_data, pc_plus4,      "32b pc_plus4");
        end

        // ---------- “跟着变”：同一 select 下改输入，输出要跟着 ----------
        result_src = 2'b00; alu_result = 32'd7; #1; chk(wb_data, 32'd7, "follows input change");
        result_src = 2'b01; mem_read_data = 32'h12345678; #1; chk(wb_data, 32'h12345678, "follows mem_read_data");
        result_src = 2'b10; pc_plus4 = 32'h87654321; #1; chk(wb_data, 32'h87654321, "follows pc_plus4");

        $display("ALL RESULT_MUX TESTS PASS");
        $finish;
    end
endmodule
