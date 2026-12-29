`timescale 1ns/1ps
module tb_pc;
    logic  clk=0;
    logic rst=0;// reset
    logic stall=0;// stall=1时，冻结pc
    logic pc_src=0;// pc_src=1时，pc_out=pc_target 是否跳转
    logic [31:0] pc_target=32'd0;// pc_src=1时，pc_out=pc_target
    wire [31:0] pc_out;
    wire [31:0] pc_plus4;
    
    pc dut (.clk(clk), .rst(rst), .stall(stall), .pc_src(pc_src), .pc_target(pc_target), .pc_out(pc_out), .pc_plus4(pc_plus4));
    
    task automatic chk(input [31:0] got, input [31:0] exp, input string what);
        if (got !== exp) begin
            $display("FAIL %s: got %h expect %h", what, got, exp);
            $fatal(1);
        end else
            $display("PASS %s = %h", what, got);
    endtask

    /* verilator lint_off BLKSEQ */
    always #5 clk = ~clk;
    /* verilator lint_on BLKSEQ */

    task automatic tick;
        @(posedge clk); #1;
    endtask

    //优先级 rst > pc_src> stall

    initial begin
        //T1 reset

        rst = 1; stall = 0; pc_src = 0; pc_target = 32'h00000040; #1;
        chk(pc_out, 32'd0, "T1 pc=0");
        chk(pc_plus4, 32'd4, "T1 pc_plus4");
        rst = 0; 

        //T2 顺序递增
        rst = 0; stall = 0; pc_src = 0;
        tick(); chk(pc_out, 32'h00000004, "T2 pc_out=0x04");
        tick(); chk(pc_out, 32'h00000008, "T2 pc_out=0x08");
        tick(); chk(pc_out, 32'h0000000C, "T2 pc_out=0x0C");

        //T3 stall=1
        rst = 0; stall = 1; pc_src = 0; pc_target = 32'h00000040; #1;
        tick(); chk(pc_out, 32'h0000000C, "T3 pc_out=0x0C");
        tick(); chk(pc_out, 32'h0000000C, "T3 pc_out=0x0C");
        stall = 0; tick(); chk(pc_out, 32'h00000010, "T3 pc_out=0x10");

        //T4 pc_src=1
        rst = 0; stall = 0; pc_src = 1; pc_target = 32'h10C; #1;
        tick();
        chk(pc_out, 32'h10C, "T4 pc_src=1 pc_out");
        chk(pc_plus4, 32'h110, "T4 pc_src=1 pc_plus4");

        //T5 优先级 pc_src>stall
        rst = 0; stall = 1; pc_src = 1; pc_target = 32'h40; #1;
        tick(); chk(pc_out, 32'h40, "T5 pc_src=1 stall=1 pc_out");
        chk(pc_plus4, 32'h44, "T5 pc_src=1 stall=1 pc_plus4");
        stall = 0; pc_src = 0; tick(); chk(pc_out, 32'h44, "T5 pc_src=0 stall=0 pc_out");
        chk(pc_plus4, 32'h48, "T5 pc_src=0 stall=0 pc_plus4");

        //T6 异步复位
        rst = 1; #1;
        chk(pc_out, 32'd0, "T6 arync reset pc_out");
        chk(pc_plus4, 32'd4, "T6 arync reset pc_plus4");

        $display("ALL PC TESTS PASS");
        $finish;
    end
       
endmodule

