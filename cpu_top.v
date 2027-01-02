`timescale 1ns / 1ps
`default_nettype none
// v3: combinational instruction and data reads, rising-edge byte writes.
// Fault output is fail-stop: reset to restart. No external trap or fence handshake.
module cpu_top (
    input wire clk,
    rst,
    output wire [31:0] pc_out,
    input wire [31:0] inst,
    output wire [31:0] mem_address,
    mem_write_data,
    output wire mem_write_enable,
    output wire [3:0] mem_byte_enable,
    input wire [31:0] mem_read_data,
    output reg fault,
    output reg [31:0] fault_pc,
    output wire reg_write,
    output wire [4:0] rd,
    output wire [31:0] wb_data
);
  wire [31:0] di, dp, imm, r1, r2, xp, xa, xb, xi, a, b, ma, mb, mp, mval;
  wire [4:0] s1 = di[19:15], s2 = di[24:20];
  wire [4:0] xs1, xs2, xrd, mrd;
  wire [2:0] mode, xf, mf;
  wire [4:0] op;
  wire illegal, ld, st, br, j, jr, usepc, usezero, wr, src;
  wire xwr, xsrc, xst, xbr, xjump, mwr, mst, ww;
  wire [3:0] xc;
  wire [1:0] xr, mr;
  reg [4:0] xop;
  reg xpcsel, xzero, xjr, xillegal;
  wire [31:0] next_pc;
  wire stall, flush, redirect, bad;
  pc u_pc (
      .clk(clk),
      .rst(rst),
      .stall(stall | fault | bad),
      .pc_src(redirect && !fault && !bad),
      .pc_target(next_pc),
      .pc_out(pc_out),
      .pc_plus4()
  );
  if_id_reg fd (
      .clk(clk),
      .rst(rst),
      .stall(stall),
      .flush(flush),
      .pc_in(pc_out),
      .inst_in(inst),
      .inst_out(di),
      .pc_out(dp)
  );
  V3PipeDecoder decode (
      .Opcode(di[6:0]),
      .Funct7(di[31:25]),
      .Funct3(di[14:12]),
      .Illegal(illegal),
      .Load(ld),
      .Store(st),
      .Branch(br),
      .Jal(j),
      .Jalr(jr),
      .UsePC(usepc),
      .UseZero(usezero),
      .WritesRd(wr),
      .ALUsrcB(src),
      .Immsrc(mode),
      .ALUControl(op)
  );
  V3PipeExtend extend_i (
      .Imm(di),
      .ImmSrc(mode),
      .ImmOut(imm)
  );
  assign reg_write = ww && rd != 0 && !rst;
  regfile rf (
      .clk(clk),
      .rst(rst),
      .we (reg_write),
      .a1 (s1),
      .a2 (s2),
      .a3 (rd),
      .wd3(wb_data),
      .rd1(r1),
      .rd2(r2)
  );
  // ID reads on the same edge as WB. Forward before capturing in ID/EX.
  wire [31:0] da = reg_write && rd == s1 ? wb_data : r1;
  wire [31:0] db = reg_write && rd == s2 ? wb_data : r2;
  wire need_b = br || st || di[6:0] == 7'h33;
  wire need_a = need_b || ld || jr || di[6:0] == 7'h13;
  assign stall = xwr && xr == 1 && xrd != 0 && ((need_a && s1 == xrd) || (need_b && s2 == xrd));
  assign flush = redirect || bad || fault;
  // Track valid separately because instruction 0 is illegal but reset bubbles also contain 0.
  reg dv;
  always @(posedge clk or posedge rst) begin
    if (rst) begin
      dv <= 0;
      fault <= 0;
      fault_pc <= 0;
    end else begin
      if (flush) dv <= 0;
      else if (!stall) dv <= 1;
      if (bad && !fault) begin
        fault <= 1;
        fault_pc <= xp;
      end
    end
  end
  always @(posedge clk or posedge rst) begin
    if (rst) begin
      xop <= 0;
      xpcsel <= 0;
      xzero <= 0;
      xjr <= 0;
      xillegal <= 0;
    end else if (stall || flush) begin
      xop <= 0;
      xpcsel <= 0;
      xzero <= 0;
      xjr <= 0;
      xillegal <= 0;
    end else begin
      xop <= op;
      xpcsel <= usepc;
      xzero <= usezero;
      xjr <= jr;
      // A plain FENCE is a no-op on this unbuffered bus.
      xillegal <= dv && illegal && !(di[6:0] == 7'h0f && di[14:12] == 0);
    end
  end
  // Only map base operations to the 4-bit ALU. Keep full extended op in parallel.
  wire [3:0] base_ctrl = op == 5 ? 4'd4 : op < 4 ? op[3:0] : 4'd0;
  id_ex_reg dx (
      .clk(clk),
      .rst(rst),
      .hold(1'b0),
      .stall(stall),
      .flush(flush),
      .pc_in(dp),
      .rd1_in(da),
      .rd2_in(db),
      .imm_in(imm),
      .rs1_in(s1),
      .rs2_in(s2),
      .rd_in(di[11:7]),
      .funct3_in(di[14:12]),
      .reg_write_in(wr),
      .alu_src_in(src),
      .alu_src_a_in(2'd0),
      .alu_ctrl_in(base_ctrl),
      .mem_write_in(st),
      .result_src_in(ld ? 2'd1 : (j || jr) ? 2'd2 : 2'd0),
      .branch_in(br),
      .jump_in(j || jr),
      .jalr_in(1'b0),
      .is_mdu_in(1'b0),
      .pc_out(xp),
      .rd1_out(xa),
      .rd2_out(xb),
      .imm_out(xi),
      .rs1_out(xs1),
      .rs2_out(xs2),
      .rd_out(xrd),
      .funct3_out(xf),
      .reg_write_out(xwr),
      .alu_src_out(xsrc),
      .alu_src_a_out(),
      .alu_ctrl_out(xc),
      .mem_write_out(xst),
      .result_src_out(xr),
      .branch_out(xbr),
      .jump_out(xjump),
      .jalr_out(),
      .is_mdu_out()
  );
  wire [1:0] fa = mwr && mrd != 0 && mrd == xs1 ? 1 : reg_write && rd == xs1 ? 2 : 0;
  wire [1:0] fb = mwr && mrd != 0 && mrd == xs2 ? 1 : reg_write && rd == xs2 ? 2 : 0;
  fwd_mux f1 (
      .orig(xa),
      .ex_mem_val(mval),
      .mem_wb_val(wb_data),
      .sel(fa),
      .op(a)
  );
  fwd_mux f2 (
      .orig(xb),
      .ex_mem_val(mval),
      .mem_wb_val(wb_data),
      .sel(fb),
      .op(b)
  );
  wire [31:0] aa = xzero ? 0 : xpcsel ? xp : a, ab = xsrc ? xi : b;
  wire [31:0] base, extra;
  wire zero;
  alu basic (
      .a(aa),
      .b(ab),
      .alu_ctrl(xc),
      .result(base),
      .zero(zero)
  );
  V3PipeALU extended (
      .A (aa),
      .B (ab),
      .Op(xop),
      .Y (extra)
  );
  wire [31:0] y = (xop < 4 || xop == 5) ? base : extra;
  wire take = xf == 0 ? zero : xf == 1 ? !zero : xf == 4 ? $signed(
      a
  ) < $signed(
      b
  ) : xf == 5 ? $signed(
      a
  ) >= $signed(
      b
  ) : xf == 6 ? a < b : a >= b;
  assign redirect = xjump || (xbr && take);
  assign next_pc = xjr ? (y & 32'hfffffffe) : xp + xi;
  assign bad=xillegal || (redirect && |next_pc[1:0]) ||
 ((xst || xr==1) && ((xf[1:0]==1 && y[0]) || (xf[1:0]==2 && |y[1:0])));
  ex_mem_reg xm (
      .clk(clk),
      .rst(rst),
      .flush(1'b0),
      .alu_result_in(y),
      .rd2_in(b),
      .rd_in(xrd),
      .reg_write_in(xwr && !bad && !fault),
      .mem_write_in(xst && !bad && !fault),
      .result_src_in(xr),
      .pc_plus4_in(xp + 32'd4),
      .funct3_in(xf),
      .alu_result_out(ma),
      .rd2_out(mb),
      .rd_out(mrd),
      .reg_write_out(mwr),
      .mem_write_out(mst),
      .result_src_out(mr),
      .pc_plus4_out(mp),
      .funct3_out(mf)
  );
  wire [3:0] lanes;
  mem_interface bus (
      .alu_result(ma),
      .rd2(mb),
      .mem_write(mst && !rst),
      .funct3(mf),
      .mem_address(mem_address),
      .mem_write_data(mem_write_data),
      .mem_write_enable(mem_write_enable),
      .mem_byte_enable(lanes)
  );
  assign mem_byte_enable = mem_write_enable ? lanes : 4'b0;
  wire [31:0] loaded;
  load_ext ext (
      .mem_read_data(mem_read_data),
      .addr_lo(ma[1:0]),
      .funct3(mf),
      .load_data(loaded)
  );
  result_mux mux (
      .alu_result(ma),
      .mem_read_data(loaded),
      .pc_plus4(mp),
      .result_src(mr),
      .wb_data(mval)
  );
  mem_wb_reg mw (
      .clk(clk),
      .rst(rst),
      .wb_data_in(mval),
      .rd_in(mrd),
      .reg_write_in(mwr),
      .wb_data_out(wb_data),
      .rd_out(rd),
      .reg_write_out(ww)
  );
endmodule
`default_nettype wire
