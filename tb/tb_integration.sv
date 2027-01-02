`timescale 1ns / 1ps
module tb;
  reg clk = 0, reset = 1;
  always #5 clk = ~clk;
  reg [31:0] imem[0:255], dmem[0:255], gold[0:255];
  wire [31:0] pc, addr, wd, data, fp, gpc, ga, gd, gv, gfp, rpc;
  wire [4:0] rd, gr;
  wire [3:0] be, gb, gcause;
  wire we, rw, fault, gwe, grw, trap, retire;
  cpu_top dut (
      .clk(clk),
      .rst(reset),
      .pc_out(pc),
      .inst(imem[pc[9:2]]),
      .mem_address(addr),
      .mem_write_data(wd),
      .mem_write_enable(we),
      .mem_byte_enable(be),
      .mem_read_data(dmem[addr[9:2]]),
      .reg_write(rw),
      .rd(rd),
      .wb_data(data),
      .fault(fault),
      .fault_pc(fp)
  );
  // The archive's monolithic core is a simulation reference only.
  controller_part_pipeline_v3 model (
      .clk(clk),
      .reset(reset),
      .PC(gpc),
      .Instr(imem[gpc[9:2]]),
      .InstrReady(1'b1),
      .InstrReq(),
      .MemReady(1'b1),
      .MemReadData(gold[ga[9:2]]),
      .MemRead(),
      .MemWrite(),
      .MemAddr(),
      .MemWriteData(),
      .MemWstrb(),
      .mem_address(ga),
      .mem_write_data(gd),
      .mem_write_enable(gwe),
      .mem_byte_enable(gb),
      .FenceReady(1'b1),
      .FenceReq(),
      .TrapReady(1'b0),
      .TrapTarget(32'b0),
      .TrapValid(trap),
      .TrapPC(gfp),
      .TrapCause(gcause),
      .TrapValue(),
      .Regwrite(grw),
      .Rd(gr),
      .RdData(gv),
      .RetirePC(rpc),
      .RetireValid(retire)
  );
  integer checks = 0, errors = 0, trial, cycles = 0, writes = 0, all_stalls = 0;
  task automatic check(input string label_text, input [31:0] got, expected);
    begin
      checks = checks + 1;
      if (got !== expected) begin
        $display("FAIL %s got=%h expected=%h trial=%0d cycle=%0d pc=%h rd=x%0d addr=%h t=%0t",
                 label_text, got, expected, trial, cycles, pc, rd, addr, $time);
        errors = errors + 1;
      end
    end
  endtask

  // 预先列出应当退休的指令和写回值，错路径指令只填 ROM。
  integer n, count, done_count, stores, bubbles, i, k;
  reg [31:0] exp_pc[0:255], exp_val[0:255];
  reg [4:0] exp_rd[0:255];
  task automatic emit_ins(input [31:0] ins, input [4:0] dest, input [31:0] val);
    begin
      imem[n] = ins;
      exp_pc[count] = n * 4;
      exp_rd[count] = dest;
      exp_val[count] = val;
      count = count + 1;
      n = n + 1;
    end
  endtask
  task automatic load(input [2:0] f, input [11:0] off, input [31:0] val);
    emit_ins({off, 5'd0, f, 5'd8, 7'h03}, 8, val);
  endtask
  task automatic store_ins(input [2:0] f, input [11:0] off);
    emit_ins({off[11:5], 5'd1, 5'd0, f, off[4:0], 7'h23}, 0, 0);
  endtask
  reg [31:0] store_addr[0:6], store_data[0:6];
  reg [3:0] store_be[0:6];
  always @(posedge clk)
    if (!reset) begin
      cycles = cycles + 1;
      if (dut.stall) begin
        bubbles = bubbles + 1;
        all_stalls = all_stalls + 1;
      end
      check("fault", {31'b0, fault}, {31'b0, trap});
      if (!fault) check("pc", pc, gpc);
      check("write enables", {30'b0, rw, we}, {30'b0, grw, gwe});
      check("byte mask", {28'b0, be}, {28'b0, gb});
      if (rw) begin
        check("rd", {27'b0, rd}, {27'b0, gr});
        check("wb", data, gv);
      end
      if (we) begin
        check("address", addr, ga);
        check("store data", wd, gd);
        if (trial == 0) begin
          if (stores >= 7) $fatal(1, "unexpected store");
          check("known addr", addr, store_addr[stores]);
          check("known data", wd, store_data[stores]);
          check("known mask", {28'b0, be}, {28'b0, store_be[stores]});
        end
        stores = stores + 1;
        writes = writes + 1;
      end
      for (k = 0; k < 4; k = k + 1) begin
        if (we && be[k]) dmem[addr[9:2]][8*k+:8] <= wd[8*k+:8];
        if (gwe && gb[k]) gold[ga[9:2]][8*k+:8] <= gd[8*k+:8];
      end
      if (retire && trial == 0) begin
        if (done_count >= count) $fatal(1, "extra retire");
        check("expected PC", rpc, exp_pc[done_count]);
        check("expected write", {31'b0, rw}, {31'b0, exp_rd[done_count] != 0});
        if (rw) begin
          check("expected rd", {27'b0, rd}, {27'b0, exp_rd[done_count]});
          check("expected data", data, exp_val[done_count]);
        end
        done_count = done_count + 1;
      end
      if (errors != 0) $fatal(1, "trial %0d cycle %0d pc %h", trial, cycles, pc);
    end
  initial begin
    #200000;
    $fatal(1, "timeout");
  end
  reg [31:0] seed = 32'hac308175;
  reg [11:0] off;
  reg [ 2:0] f;
  initial begin
    if ($test$plusargs("wave")) begin
      $dumpfile("ports.vcd");
      $dumpvars(0, tb);
    end
    trial = 0;
    n = 0;
    count = 0;
    done_count = 0;
    stores = 0;
    bubbles = 0;
    for (i = 0; i < 256; i = i + 1) begin
      imem[i] = 32'h00000013;
      dmem[i] = 32'h11223344;
    end
    dmem[0] = 32'h80ff7f01;
    dmem[1] = 32'h7fff8000;
    // 写遍非零寄存器，再从两个源口同时读同一地址。x0 不可写。
    for (i = 1; i < 32; i = i + 1) emit_ins({7'b0, i[4:0], 5'd0, 3'b000, i[4:0], 7'h13}, i[4:0], i);
    for (i = 1; i < 32; i = i + 1)
    emit_ins({7'b0, i[4:0], i[4:0], 3'b000, i[4:0], 7'h33}, i[4:0], i * 2);
    emit_ins(32'h80000537, 10, 32'h80000000);
    emit_ins(32'hfff00593, 11, 32'hffffffff);
    emit_ins(32'h55555637, 12, 32'h55555000);
    emit_ins(32'h55560613, 12, 32'h55555555);
    // 各个字节偏移、半字上下通道、符号边界与整字读取。
    load(0, 0, 1);
    load(0, 1, 127);
    load(0, 2, -1);
    load(0, 3, -128);
    load(4, 0, 1);
    load(4, 1, 127);
    load(4, 2, 255);
    load(4, 3, 128);
    load(1, 0, 32'h7f01);
    load(1, 2, 32'hffff80ff);
    load(5, 0, 32'h7f01);
    load(5, 2, 32'h80ff);
    load(2, 0, 32'h80ff7f01);
    load(1, 6, 32767);
    load(5, 6, 32767);
    load(1, 4, -32768);
    load(5, 4, 32768);
    emit_ins(32'h00140493, 9, 32769);  // addi x9,x8,1，load-use
    emit_ins(32'hdeadc0b7, 1, 32'hdeadc000);  // lui x1,0xdeadc
    emit_ins(32'heef08093, 1, 32'hdeadbeef);  // addi x1,x1,-273
    // 分散写入不同的字，便于检查未选中字节原值。
    store_addr[0] = 16;
    store_addr[1] = 21;
    store_addr[2] = 26;
    store_addr[3] = 31;
    store_addr[4] = 32;
    store_addr[5] = 38;
    store_addr[6] = 40;
    store_be[0]   = 1;
    store_be[1]   = 2;
    store_be[2]   = 4;
    store_be[3]   = 8;
    store_be[4]   = 3;
    store_be[5]   = 12;
    store_be[6]   = 15;
    store_data[0] = 32'hdeadbeef;
    store_data[1] = 32'hadbeef00;
    store_data[2] = 32'hbeef0000;
    store_data[3] = 32'hef000000;
    store_data[4] = 32'hdeadbeef;
    store_data[5] = 32'hbeef0000;
    store_data[6] = 32'hdeadbeef;
    store_ins(0, 16);
    store_ins(0, 21);
    store_ins(0, 26);
    store_ins(0, 31);
    store_ins(1, 32);
    store_ins(1, 38);
    store_ins(2, 40);
    load(2, 16, 32'h112233ef);
    load(2, 20, 32'h1122ef44);
    load(2, 24, 32'h11ef3344);
    load(2, 28, 32'hef223344);
    load(2, 32, 32'h1122beef);
    load(2, 36, 32'hbeef3344);
    load(2, 40, 32'hdeadbeef);
    emit_ins(32'hfff00013, 0, 0);  // x0 写保护
    emit_ins(32'h00100113, 2, 1);
    emit_ins(32'h00110113, 2, 2);
    emit_ins(32'h002101b3, 3, 4);  // 两路前递，较新的 x2 优先
    emit_ins(32'h0000a233, 4, 1);  // slt x4,x1,x0
    emit_ins(32'h003142b3, 5, 6);  // xor x5,x2,x3
    emit_ins(32'h00029463, 0, 0);  // bne x5,x0,+8
    imem[n] = 32'h00102023;
    n = n + 1;  // 被冲刷的 sw
    emit_ins(32'h0080036f, 6, n * 4 + 4);  // jal x6,+8
    imem[n] = 32'hfff00093;
    n = n + 1;  // 被冲刷的 addi
    emit_ins(32'h0000000f, 0, 0);  // fence
    load(0, 3, -128);
    imem[n]   = 32'h001011a3;  // sh x1,3(x0)，非自然对齐，不能写入
    imem[n+1] = 32'h00102023;
    for (trial = 0; trial <= 32; trial = trial + 1) begin
      if (trial != 0) begin
        n = 200;
        stores = 0;
        bubbles = 0;
        for (i = 0; i < n; i = i + 1) begin
          seed = seed * 32'd1664525 + 32'd1013904223;
          off = {4'd0, seed[23:16]};
          f = seed[14:12];
          case (seed[31:29])
            0, 1: imem[i] = {seed[31:20], seed[19:15], 3'd0, seed[11:7], 7'h13};
            2: imem[i] = {7'd0, seed[24:15], f, seed[11:7], 7'h33};
            3: imem[i] = {7'd1, seed[24:15], f, seed[11:7], 7'h33};
            4, 5: begin
              if (f == 3 || f > 5) f = 2;
              if (f[1:0] == 1) off[0] = 0;
              if (f == 2) off[1:0] = 0;
              imem[i] = {off, 5'd0, f, seed[11:7], 7'h03};
            end
            default: begin
              if (f > 2) f = 0;
              if (f == 1) off[0] = 0;
              if (f == 2) off[1:0] = 0;
              imem[i] = {off[11:5], seed[9:5], 5'd0, f, off[4:0], 7'h23};
            end
          endcase
          dmem[i] = seed;
        end
        imem[n]   = trial % 2 == 0 ? 32'h00000000 : 32'h00102083;
        imem[n+1] = 32'h00102023;
      end
      for (i = 0; i < 256; i = i + 1) gold[i] = dmem[i];
      repeat (2) @(negedge clk);
      reset = 0;
      wait (fault);
      repeat (4) @(negedge clk);
      check("fault address", fp, n * 4);
      check("reference fault", fp, gfp);
      check("reference cause", {28'b0, gcause}, trial == 0 ? 6 : trial % 2 == 0 ? 2 : 4);
      if (trial == 0) begin
        check("store count", stores, 7);
        check("load-use", bubbles, 1);
        check("retired", done_count, count);
        $display("directed: retired=%0d stores=%0d load-use=%0d", done_count, stores, bubbles);
      end
      for (i = 0; i < 32; i = i + 1) check($sformatf("rf[%0d]", i), dut.rf.regs[i], model.rf[i]);
      for (i = 0; i < 256; i = i + 1) check($sformatf("ram[byte 0x%h]", i*4), dmem[i], gold[i]);
      #1 reset = 1;
      #1;
      check("async PC", pc, 0);
      check("reset", {29'd0, fault, rw, we}, 0);
      for (i = 0; i < 32; i = i + 1) check($sformatf("async rf[%0d]", i), dut.rf.regs[i], 0);
      if (errors != 0) $fatal(1, "failed trial %0d", trial);
    end
    $display("PASS checks=%0d cycles=%0d stores=%0d stalls=%0d runs=%0d", checks, cycles, writes,
             all_stalls, trial);
    $finish;
  end
endmodule
