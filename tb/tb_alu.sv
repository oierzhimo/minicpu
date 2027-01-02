`timescale 1ns/1ps
module tb_alu;
    logic   [31:0]  a=0, b=0;
    logic   [3:0]   alu_ctrl=0;
    wire    [31:0]  result;
    wire            zero;
    alu dut (.a(a), .b(b), .alu_ctrl(alu_ctrl), .result(result), .zero(zero));

    task automatic chk(input [31:0] got, input [31:0] exp, input string what);
        if (got !== exp) begin
            $display("FAIL %s: got %h expect %h", what, got, exp);
            $fatal(1);
        end else
            $display("PASS %s = %h", what, got);
    endtask

    initial begin
        //add
            // T1 add
        a = 32'd51; b = 32'd5; alu_ctrl = 4'd0;#1;
        chk(result, 32'd56, "T1 add");
        chk({31'd0,zero}, 32'b0, "T1 add zero");
            // T2 add
        a = 32'hFFFF_FFF9; b = 32'd7; alu_ctrl = 4'd0;#1;
        chk(result, 32'd0, "T2 add");
        chk({31'd0,zero}, 32'b1, "T2 add zero");
            // T3 add
        a = 32'h7FFF_FFFF ; b = 32'd1; alu_ctrl = 4'd0;#1;
        chk(result, 32'h8000_0000, "T3 add");
        chk({31'd0,zero}, 32'b0, "T3 add zero");

        //sub 
            // T4 sub
        a = 32'd51; b = 32'd5; alu_ctrl = 4'd1;#1;
        chk(result, 32'd46, "T4 sub");
        chk({31'd0,zero}, 32'b0, "T4 sub zero");
            // T5 sub
        a = 32'd7; b = 32'd7; alu_ctrl = 4'd1;#1;
        chk(result, 32'd0, "T5 sub");
        chk({31'd0,zero}, 32'b1, "T5 sub zero");
            // T6 sub
        a = 32'hFFFF_FFF9; b = 32'd7; alu_ctrl = 4'd1;#1;
        chk(result, 32'hFFFF_FFF2, "T6 sub");
        chk({31'd0,zero}, 32'b0, "T6 sub zero");

        //and
            // T7 and
        a = 32'd51; b = 32'd5; alu_ctrl = 4'd2;#1;
        chk(result, 32'h0000_0001, "T7 and");
        chk({31'd0,zero}, 32'b0, "T7 and zero");

        //or 
            // T8 or
        a = 32'd51; b = 32'd5; alu_ctrl = 4'd3;#1;
        chk(result, 32'd55, "T8 or");
        chk({31'd0,zero}, 32'b0, "T8 or zero");
            // T9 or
        a = 32'd51; b = 32'hFFFF_FFF9; alu_ctrl = 4'd3;#1;
        chk(result, 32'hFFFF_FFFB, "T9 or");
        chk({31'd0,zero}, 32'b0, "T9 or zero");

        //slt
            // T10 slt
        a = 32'hFFFF_FFF9; b = 32'd7; alu_ctrl = 4'd4;#1;
        chk(result, 32'd1, "T10 slt");
        chk({31'd0,zero}, 32'b0, "T10 slt zero");
            // T11 slt
        a = 32'd7; b = 32'hFFFF_FFF9; alu_ctrl = 4'd4;#1;
        chk(result, 32'd0, "T11 slt");
        chk({31'd0,zero}, 32'b1, "T11 slt zero");
            // T12 slt
        a = 32'h8000_0000; b = 32'h7FFF_FFFF; alu_ctrl = 4'd4;#1;
        chk(result, 32'd1, "T12 slt");
        chk({31'd0,zero}, 32'b0, "T12 slt zero");

        //default
            // T13 default
        a = 32'd114514; b = 32'd1919810; alu_ctrl = 4'd15;#1;
        chk(result, 32'd0, "T13 default");
        chk({31'd0,zero}, 32'b1, "T13 default zero");

        // RV32I 扩展运算：XOR / SLTU / SLL / SRL / SRA
            // T14 xor
        a = 32'hA5A5_5A5A; b = 32'hFFFF_00FF; alu_ctrl = 4'd5; #1;
        chk(result, 32'h5A5A_5AA5, "T14 xor");
            // T15 sltu (无符号比较：0xFFFF_FFF9 > 7)
        a = 32'hFFFF_FFF9; b = 32'd7; alu_ctrl = 4'd6; #1;
        chk(result, 32'd0, "T15 sltu neg>pos");
        a = 32'd7; b = 32'hFFFF_FFF9; alu_ctrl = 4'd6; #1;
        chk(result, 32'd1, "T15 sltu pos<neg");
            // T16 sll（仅取 b[4:0]，验证高位屏蔽）
        a = 32'h0000_0001; b = 32'hFFFF_FF04; alu_ctrl = 4'd7; #1;
        chk(result, 32'h0000_0010, "T16 sll shamt mask");
            // T17 srl（逻辑右移补 0）
        a = 32'h8000_0010; b = 32'd4; alu_ctrl = 4'd8; #1;
        chk(result, 32'h0800_0001, "T17 srl logical");
            // T18 sra（算术右移负数补 1）
        a = 32'h8000_0010; b = 32'd4; alu_ctrl = 4'd9; #1;
        chk(result, 32'hF800_0001, "T18 sra arithmetic neg");
            // T19 sra（算术右移正数补 0，高位移位量掩码）
        a = 32'h4000_0010; b = 32'h0000_0404; alu_ctrl = 4'd9; #1;
        chk(result, 32'h0400_0001, "T19 sra arithmetic pos");

        $display("ALL ALU TESTS PASS");
        $finish;
    end
endmodule
