module tb_load_ext;
    logic [31:0] mem_read_data = 0;
    logic [1:0]  addr_lo = 0;
    logic [2:0]  funct3 = 0;
    wire  [31:0] load_data;

    load_ext dut (.mem_read_data(mem_read_data), .addr_lo(addr_lo),
                  .funct3(funct3), .load_data(load_data));

    task automatic chk(input [31:0] got, input [31:0] exp, input string what);
        if (got !== exp) begin
            $display("FAIL %s: got %h expect %h", what, got, exp); $fatal(1);
        end else $display("PASS %s = %h", what, got);
    endtask

    task automatic t(input [31:0] w, input [1:0] a, input [2:0] f,
                     input [31:0] e, input string n);
        mem_read_data = w; addr_lo = a; funct3 = f; #1; chk(load_data, e, n);
    endtask

    initial begin
        // LBU ×4
        t(32'h80FF7F01, 2'd0, 3'b100, 32'h00000001, "LBU a0");
        t(32'h80FF7F01, 2'd1, 3'b100, 32'h0000007F, "LBU a1");
        t(32'h80FF7F01, 2'd2, 3'b100, 32'h000000FF, "LBU a2");
        t(32'h80FF7F01, 2'd3, 3'b100, 32'h00000080, "LBU a3");

        // LH ×2：低 half 0x7F01（正）/ 高 half 0x80FF（负）
        t(32'h80FF7F01, 2'd0, 3'b001, 32'h00007F01, "LH  a0");
        t(32'h80FF7F01, 2'd2, 3'b001, 32'hFFFF80FF, "LH  a2 sign");

        // LHU ×2
        t(32'h80FF7F01, 2'd0, 3'b101, 32'h00007F01, "LHU a0");
        t(32'h80FF7F01, 2'd2, 3'b101, 32'h000080FF, "LHU a2");

        // LW ×1
        t(32'h80FF7F01, 2'd0, 3'b010, 32'h80FF7F01, "LW");

        // 正 half（bit15=0），保险设置
        t(32'h00007FFF, 2'd0, 3'b001, 32'h00007FFF, "LH  +7FFF");
        t(32'h00007FFF, 2'd0, 3'b101, 32'h00007FFF, "LHU +7FFF");
        $display("ALL LOAD_EXT TESTS PASS");
        $finish;
    end
endmodule
