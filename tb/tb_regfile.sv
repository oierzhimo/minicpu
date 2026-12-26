`timescale 1ns/1ps

module tb_regfile;

    logic        clk = 0;
    logic        rst = 1;                 
    logic        we  = 0;                  
    logic [4:0]  a1 = 0, a2 = 0, a3 = 0;   
    logic [31:0] wd3 = 0;                  
    wire  [31:0] rd1, rd2;                 
    integer i;                             

    regfile dut (.clk(clk), .rst(rst), .we(we), .a1(a1), .a2(a2), .a3(a3),
                 .wd3(wd3), .rd1(rd1), .rd2(rd2));

    always #5 clk = ~clk;                  // 10ns 一个周期（上升沿在 5,15,25...ns）

    task automatic tick; @(posedge clk); #1; endtask

    task automatic chk(input [31:0] got, input [31:0] exp, input string what);
        if (got !== exp) begin
            $display("FAIL %s: got %h expect %h", what, got, exp);
            $fatal(1);
        end else $display("PASS %s = %h", what, got);
    endtask

    initial begin
        #12 rst = 0;      

        // T1 初始读：复位后所有寄存器为 0 
        a1 = 5'd0; #1; chk(rd1, 32'd0, "T1 rd1 x0");
        a1 = 5'd5; #1; chk(rd1, 32'd0, "T1 rd1 x5 (init 0)");

        // T2 写：WE=1、a3=1、wd3=1，打一拍 → 读 x1 得 1
        we = 1; a3 = 5'd1; wd3 = 32'd1; tick(); we = 0;
        a1 = 5'd1; #1; chk(rd1, 32'd1, "T2 x1 = 1");

        // T3 写 x0 无效
        we = 1; a3 = 5'd0; wd3 = 32'hFFFFFFFF; tick(); we = 0;
        a1 = 5'd0; #1; chk(rd1, 32'd0, "T3 x0 stays 0");

        // T4 WE=0 不写
        we = 0; a3 = 5'd2; wd3 = 32'd2; tick();
        a1 = 5'd2; #1; chk(rd1, 32'd0, "T4 WE=0 no write");

        // T5 写只在上升沿生效
        we = 1; a3 = 5'd2; wd3 = 32'd2;
        a1 = 5'd2; #1; chk(rd1, 32'd0, "T5 before tick: old value");
        tick(); we = 0;
        #1; chk(rd1, 32'd2, "T5 after tick: new value");

        // T6 两个读口可同时读
        we = 1; a3 = 5'd3; wd3 = 32'd4; tick(); we = 0;
        a1 = 5'd2; a2 = 5'd3; #1;
        chk(rd1, 32'd2, "T6 rd1 = x2");
        chk(rd2, 32'd4, "T6 rd2 = x3");

        // T7 覆盖写
        we = 1; a3 = 5'd1; wd3 = 32'd4; tick(); we = 0;
        a1 = 5'd1; #1; chk(rd1, 32'd4, "T7 x1 overwrite 4");

        // T8 异步 RST 立刻生效
        we = 1; a3 = 5'd3; wd3 = 32'd8; tick(); we = 0;
        rst = 1; #1; chk(rd1, 32'd0, "T8 RST immediate");
        rst = 0; a1 = 5'd1; #1; chk(rd1, 32'd0, "T8 all cleared after RST");

        // T9 全 32 个地址遍历
        for (i = 1; i < 32; i = i + 1) begin
            we = 1; a3 = i[4:0]; wd3 = 32'hA5000000 | i; tick(); we = 0;
        end
        for (i = 1; i < 32; i = i + 1) begin
            a1 = i[4:0]; #1; chk(rd1, 32'hA5000000 | i, "T9 all-reg addresses");
        end

        // T10 32 位边界/花样数据
        we=1; a3=5'd5; wd3=32'hDEADBEEF; tick(); we=0; a1=5'd5; #1; chk(rd1,32'hDEADBEEF,"T10 DEADBEEF");
        we=1; a3=5'd6; wd3=32'h80000000; tick(); we=0; a1=5'd6; #1; chk(rd1,32'h80000000,"T10 80000000");
        we=1; a3=5'd7; wd3=32'hFFFFFFFF; tick(); we=0; a1=5'd7; #1; chk(rd1,32'hFFFFFFFF,"T10 FFFFFFFF");
        we=1; a3=5'd8; wd3=32'h55555555; tick(); we=0; a1=5'd8; #1; chk(rd1,32'h55555555,"T10 55555555");

        // T11 两个读口读同一地址
        a1=5'd5; a2=5'd5; #1;
        chk(rd1,32'hDEADBEEF,"T11 rd1 same"); chk(rd2,32'hDEADBEEF,"T11 rd2 same");

        // T12 RST 清全部
        rst = 1; #1;
        for (i = 0; i < 32; i = i + 1) begin a1 = i[4:0]; #1; chk(rd1, 32'd0, "T12 all clear"); end
        rst = 0;

        // T13 写一个不波及邻居
        we = 1; a3 = 5'd10; wd3 = 32'h12345678; tick(); we = 0;
        a1 = 5'd9;  #1; chk(rd1, 32'd0, "T13 neighbor x9 untouched");
        a1 = 5'd10; #1; chk(rd1, 32'h12345678, "T13 x10 written");

        $display("ALL REGFILE TESTS PASS");
        $finish;
    end
endmodule
