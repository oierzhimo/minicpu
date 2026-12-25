`timescale 1ns/1ps
module tb_regfile;
    logic clk = 0, rst = 1, we = 0;
    logic [4:0] a1 = 0, a2 = 0, a3 = 0;
    logic [31:0] wd3 = 0;
    wire  [31:0] rd1, rd2;

    regfile dut(.clk(clk), .rst(rst), .we(we),
                .a1(a1), .a2(a2), .a3(a3), .wd3(wd3), .rd1(rd1), .rd2(rd2));

    always #5 clk = ~clk;                 // 10ns 周期
    task automatic tick; @(posedge clk); #1; endtask
    task automatic chk(input [31:0] got, input [31:0] exp, input string what);
        if (got !== exp) begin $display("FAIL %s: got %h expect %h", what, got, exp); $fatal(1); end
        else $display("PASS %s = %h", what, got);
    endtask

    initial begin
        #12 rst = 0;
        a1=5'd0; #1; chk(rd1,32'd0,"T1 rd1 x0");
        a1=5'd5; #1; chk(rd1,32'd0,"T1 rd1 x5 init 0");
        we=1; a3=5'd1; wd3=32'd1; tick(); we=0; a1=5'd1; #1; chk(rd1,32'd1,"T2 x1=1");
        we=1; a3=5'd0; wd3=32'hFFFFFFFF; tick(); we=0; a1=5'd0; #1; chk(rd1,32'd0,"T3 x0 stays 0");
        we=0; a3=5'd2; wd3=32'd2; tick(); a1=5'd2; #1; chk(rd1,32'd0,"T4 WE=0 no write");
        we=1; a3=5'd2; wd3=32'd2; a1=5'd2; #1; chk(rd1,32'd0,"T5 before tick old");
        tick(); we=0; #1; chk(rd1,32'd2,"T5 after tick new");
        we=1; a3=5'd3; wd3=32'd4; tick(); we=0; a1=5'd2; a2=5'd3; #1;
        chk(rd1,32'd2,"T6 rd1 x2"); chk(rd2,32'd4,"T6 rd2 x3");
        we=1; a3=5'd1; wd3=32'd4; tick(); we=0; a1=5'd1; #1; chk(rd1,32'd4,"T7 overwrite");
        we=1; a3=5'd3; wd3=32'd8; tick(); we=0;
        rst=1; #1; chk(rd1,32'd0,"T8 RST immediate");
        rst=0; a1=5'd1; #1; chk(rd1,32'd0,"T8 cleared");
        $display("ALL REGFILE TESTS PASS"); $finish;
    end
endmodule