`timescale 1ns/1ps
module tb_fwd_mux;
    logic [31:0] orig = 0, ex_mem_val = 0, mem_wb_val = 0;
    logic [1:0]  sel = 0;
    wire  [31:0] op;

    fwd_mux dut(.orig(orig), .ex_mem_val(ex_mem_val), .mem_wb_val(mem_wb_val),
                .sel(sel), .op(op));

    task automatic chk(input [31:0] got, input [31:0] exp, input string what);
        if (got !== exp) begin $display("FAIL %s: got %h expect %h", what, got, exp); $fatal(1); end
        else $display("PASS %s = %h", what, got);
    endtask

    logic [31:0] pat [0:3];
    integer j;

    initial begin
        orig = 32'd1; ex_mem_val = 32'd2; mem_wb_val = 32'd4;
        sel = 2'b00; #1; chk(op, 32'd1, "00 orig");
        sel = 2'b01; #1; chk(op, 32'd2, "01 ex_mem");
        sel = 2'b10; #1; chk(op, 32'd4, "10 mem_wb");
        sel = 2'b11; #1; chk(op, 32'd1, "11 default orig");

        pat[0] = 32'hDEADBEEF; pat[1] = 32'h80000000;
        pat[2] = 32'hFFFFFFFF; pat[3] = 32'h55555555;
        for (j = 0; j < 4; j = j + 1) begin
            orig       = pat[j];
            ex_mem_val = ~pat[j];
            mem_wb_val = pat[j] ^ 32'hA5A5A5A5;
            sel = 2'b00; #1; chk(op, orig,       "32b orig");
            sel = 2'b01; #1; chk(op, ex_mem_val, "32b ex_mem");
            sel = 2'b10; #1; chk(op, mem_wb_val, "32b mem_wb");
        end

        $display("ALL FWD_MUX TESTS PASS");
        $finish;
    end
endmodule
