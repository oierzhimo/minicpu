// MiniCPU 自包含回归测试。优先采用 v3 的字节通道和组合读语义，其余参考 v2。
// iverilog -g2012 -s tb_pipeline_v3 -o sim controller_part_pipeline_v3_test.sv && vvp sim
// 测原版时加 -DEXTERNAL_DUT 并同时编译原 .v。综合副本时定义 SYNTHESIS。
// 保留完整 CPU 的端口和五位内部操作码，不是独立的四位 controller 模块。
`timescale 1ns / 1ps
`ifndef EXTERNAL_DUT
// v3 控制器。例化时请使用命名端口。
// RV32IM 五级顺序流水线，Verilog-2001，单文件可综合。
// IF/ID/EX/MEM/WB，内部寄存器堆，外接指令、数据存储器以及异常处理逻辑。
// 所有握手在 clk 上升沿采样。reset 异步高有效，复位时所有对外请求无效。
// IF 为无未决事务的读端口：InstrReq && InstrReady 接收当拍 PC 对应的 Instr。
// 未完成的取指可能被分支/异常撤销；组合 ROM 可将 InstrReady 接 1。
// DMEM 不支持等待周期。mem_address 为字节地址，mem_read_data 当拍返回所在的对齐整字。
// 小端写入，RAM 在上升沿按 mem_write_enable 和 mem_byte_enable 更新对应字节。
// FenceReq && FenceReady 表示先前数据及 I/O 访问已完成排序。无缓冲 RAM 可接 1。
// TrapValid && TrapReady 时跳转到对齐的 TrapTarget。异常指令不退休。
// 不含 CSR、特权级切换、调试模式和中断。ECALL_CAUSE 按外部环境选择 8/9/11。
// RetireValid 表示本拍提交一条普通指令，Regwrite 表示其实际写入非零寄存器。
module controller_part_pipeline_v3 #(
    parameter [31:0] RESET_PC = 32'h00000000,
    parameter [3:0] ECALL_CAUSE = 4'd11
) (
    // v3 DMEM
    output wire [31:0] mem_address,
    mem_write_data,
    output wire        mem_write_enable,
    output wire [ 3:0] mem_byte_enable,
    input  wire [31:0] mem_read_data,
    input  wire        clk,
    reset,
    output wire [31:0] PC,
    output wire        InstrReq,
    input  wire        InstrReady,
    input  wire [31:0] Instr,

    output wire        FenceReq,
    input  wire        FenceReady,
    output wire        TrapValid,
    output wire [31:0] TrapPC,
    TrapValue,
    output wire [ 3:0] TrapCause,
    input  wire        TrapReady,
    input  wire [31:0] TrapTarget,
    output wire        RetireValid,
    Regwrite,
    output wire [31:0] RetirePC,
    RdData,
    output wire [ 4:0] Rd
);
    reg [31:0] rf[0:31];
    reg [31:0] fetch_pc;
    // 流水寄存器的 valid 位控制所有副作用。气泡中的数据无效。
    reg dv, xv, mv, wv;
    reg [31:0] dpc, di;
    reg [31:0] xpc, xi, xa, xb, ximm;
    reg [4:0] xop;
    reg xload, xstore, xbranch, xjal, xjalr, xusepc, xzero, xwe, xuseimm;
    reg xfence, xecall, xebreak, xillegal;
    reg [31:0] mpc, mresult, maddr, mdata, mtval;
    reg [4:0] mrd;
    reg [2:0] mf3;
    reg [3:0] mcause;
    reg mwe, mload, mstore, mfence, mtrap;
    reg [31:0] wpc, wdata;
    reg [4:0] wrd;
    reg wwe;

    // WB -> ID 同拍旁路。x0 不可写。
    assign RetireValid = wv && !reset;
    assign RetirePC = wpc;
    assign Regwrite = RetireValid && wwe && wrd != 0;
    assign Rd = wrd;
    assign RdData = wdata;
    integer r;
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            for (r = 0; r < 32; r = r + 1) rf[r] <= 0;
        end else if (Regwrite) rf[wrd] <= wdata;
    end
    wire [4:0] ds1 = di[19:15], ds2 = di[24:20];
    wire [31:0] da = (ds1 == 0) ? 0 : (Regwrite && wrd == ds1) ? wdata : rf[ds1];
    wire [31:0] db = (ds2 == 0) ? 0 : (Regwrite && wrd == ds2) ? wdata : rf[ds2];

    // ID：FENCE 的 pred/succ、fm 统一按更严格的全屏障执行，不译码 FENCE.I。
    wire [6:0] dop = di[6:0];
    wire dfence = (dop == 7'h0f && di[14:12] == 3'b000);
    wire decall = (di == 32'h00000073);
    wire debreak = (di == 32'h00100073);
    wire dbad, dload, dstore, dbranch, djal, djalr, dusepc, dzero, dwe, duseimm;
    wire [ 4:0] dalu;
    wire [ 2:0] dimmsel;
    wire [31:0] dimm;
    V3PipeDecoder decode (
        .Opcode(dop),
        .Funct3(di[14:12]),
        .Funct7(di[31:25]),
        .Illegal(dbad),
        .Load(dload),
        .Store(dstore),
        .Branch(dbranch),
        .Jal(djal),
        .Jalr(djalr),
        .UsePC(dusepc),
        .UseZero(dzero),
        .WritesRd(dwe),
        .ALUsrcB(duseimm),
        .Immsrc(dimmsel),
        .ALUControl(dalu)
    );
    V3PipeExtend extend_imm (
        .Imm(di),
        .ImmSrc(dimmsel),
        .ImmOut(dimm)
    );
    wire need_a = dload || dstore || dbranch || djalr || dop == 7'h33 || dop == 7'h13;
    wire need_b = dstore || dbranch || dop == 7'h33;
    wire [4:0] xrd = xi[11:7];
    wire load_use = dv && xv && xload && xrd != 0 && ((need_a && ds1 == xrd) || (need_b && ds2 == xrd));

    // EX：较新的 MEM 结果优先；加载结果经一次停顿后由 WB 旁路。
    wire [4:0] xs1 = xi[19:15], xs2 = xi[24:20];
    wire forward_m = mv && mwe && !mload && !mtrap && mrd != 0;
    wire [31:0] a = (forward_m && mrd == xs1) ? mresult : (Regwrite && wrd == xs1) ? wdata : xa;
    wire [31:0] b = (forward_m && mrd == xs2) ? mresult : (Regwrite && wrd == xs2) ? wdata : xb;
    wire [31:0] alu;
    V3PipeALU execute (
        .A (xzero ? 32'b0 : xusepc ? xpc : a),
        .B (xuseimm ? ximm : b),
        .Op(xop),
        .Y (alu)
    );
    wire [2:0] f3 = xi[14:12];
    reg take;
    always @* begin
        case (f3)
            0: take = a == b;
            1: take = a != b;
            4: take = $signed(a) < $signed(b);
            5: take = $signed(a) >= $signed(b);
            6: take = a < b;
            7: take = a >= b;
            default: take = 0;
        endcase
    end
    wire redirect = xjal || xjalr || (xbranch && take);
    wire [31:0] dest = xjalr ? (alu & 32'hfffffffe) : xpc + ximm;
    wire bad_target = redirect && |dest[1:0];
    wire bad_addr = (xload || xstore) && ((f3[1:0] == 1 && alu[0]) || (f3[1:0] == 2 && |alu[1:0]));
    wire fault = (|xpc[1:0]) || xillegal || xecall || xebreak || bad_target || bad_addr;
    wire [3:0] cause = (|xpc[1:0]) ? 4'd0 : xillegal ? 4'd2 :
                       xecall ? ECALL_CAUSE : xebreak ? 4'd3 :
                       bad_addr ? (xstore ? 4'd6 : 4'd4) : 4'd0;
    wire [31:0] tval = (|xpc[1:0]) ? xpc : xillegal ? xi : xebreak ? xpc :
                       bad_target ? dest : bad_addr ? alu : 32'b0;
    wire flush = xv && (fault || redirect);

    // MEM：访存当拍完成，屏障和异常分别握手。
    wire active = mv && !reset && !mtrap;
    wire [4:0] sh = {maddr[1:0], 3'b000};
    wire [3:0] lanes = mf3 == 0 ? 4'b0001 : mf3 == 1 ? 4'b0011 : 4'b1111;
    assign mem_address = maddr;
    assign mem_write_data = mdata << sh;
    assign mem_write_enable = active && mstore;
    assign mem_byte_enable = mem_write_enable ? lanes << maddr[1:0] : 4'b0;
    wire [31:0] lane = mem_read_data >> sh;
    reg  [31:0] loaded;
    always @* begin
        case (mf3)
            0: loaded = {{24{lane[7]}}, lane[7:0]};
            1: loaded = {{16{lane[15]}}, lane[15:0]};
            4: loaded = {24'b0, lane[7:0]};
            5: loaded = {16'b0, lane[15:0]};
            default: loaded = lane;
        endcase
    end
    assign FenceReq = active && mfence;
    assign TrapValid = mv && mtrap && !reset;
    assign TrapPC = mpc;
    assign TrapCause = mcause;
    assign TrapValue = mtval;
    wire blocked = FenceReq && !FenceReady;
    assign PC = fetch_pc;
    wire fetch_fault = |fetch_pc[1:0];
    wire fetch_enable = !reset && !blocked && !TrapValid && !flush && !load_use;
    assign InstrReq = fetch_enable && !fetch_fault;

    // 优先级：复位 > 较老的异常 > MEM 等待 > EX 冲刷 > 数据冒险 > 正常推进。
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            fetch_pc <= RESET_PC;
            dv <= 0;
            xv <= 0;
            mv <= 0;
            wv <= 0;
            xi <= 0;
            mf3 <= 0;
        end else begin
            // WB 总能消耗，等待期间绝不重复退休。
            wv <= mv && !mtrap && !blocked;
            wpc <= mpc;
            wrd <= mrd;
            wwe <= mwe;
            wdata <= mload ? loaded : mresult;
            if (TrapValid) begin
                dv  <= 0;
                xv  <= 0;
                xi  <= 0;
                mf3 <= 0;
                if (TrapReady) begin
                    fetch_pc <= TrapTarget;
                    mv <= 0;
                end
            end else if (blocked) begin
                // 阻塞时 WB 会离开流水线，将瞬时前递值保存到 EX。
                xa <= a;
                xb <= b;
            end else begin
                mv <= xv;
                mpc <= xpc;
                mrd <= xrd;
                mwe <= xwe;
                mresult <= (xjal || xjalr) ? xpc + 4 : alu;
                maddr <= alu;
                mdata <= b;
                mf3 <= xv ? f3 : 3'b0;
                mload <= xload;
                mstore <= xstore;
                mfence <= xfence;
                mtrap <= fault;
                mcause <= cause;
                mtval <= tval;
                if (flush) begin
                    dv <= 0;
                    xv <= 0;
                    xi <= 0;
                    if (!fault) fetch_pc <= dest;
                end else if (load_use) begin
                    xv <= 0;
                    xi <= 0;
                end else begin
                    xv <= dv;
                    xpc <= dpc;
                    xi <= dv ? di : 32'b0;
                    xa <= da;
                    xb <= db;
                    ximm <= dimm;
                    xop <= dalu;
                    xload <= dload;
                    xstore <= dstore;
                    xbranch <= dbranch;
                    xjal <= djal;
                    xjalr <= djalr;
                    xusepc <= dusepc;
                    xzero <= dzero;
                    xwe <= dwe;
                    xuseimm <= duseimm;
                    xfence <= dfence;
                    xecall <= decall;
                    xebreak <= debreak;
                    xillegal <= dbad && !(dfence || decall || debreak);
                    dv <= InstrReady || fetch_fault;
                    if (InstrReady || fetch_fault) begin
                        dpc <= fetch_pc;
                        di <= fetch_fault ? 32'h00000013 : Instr;
                        fetch_pc <= fetch_pc + 4;
                    end
                end
            end
        end
    end
endmodule

module V3PipeDecoder (
    input wire [6:0] Opcode,
    Funct7,
    input wire [2:0] Funct3,
    output reg Illegal,
    Load,
    Store,
    Branch,
    Jal,
    Jalr,
    UsePC,
    UseZero,
    output reg WritesRd,
    ALUsrcB,
    output reg [2:0] Immsrc,
    output reg [4:0] ALUControl
);
    localparam I = 3'd0, S = 3'd1, B = 3'd2, J = 3'd3, U = 3'd4;
    localparam ADD=5'd0, SUB=5'd1, AND_OP=5'd2, OR_OP=5'd3, XOR_OP=5'd5,
               SLT=5'd4, SLTU=5'd6, SLL=5'd7, SRL=5'd8, SRA=5'd9;
    wire op_imm = Opcode == 7'b0010011;
    always @* begin
        Illegal = 0;
        Load = 0;
        Store = 0;
        Branch = 0;
        Jal = 0;
        Jalr = 0;
        UsePC = 0;
        UseZero = 0;
        WritesRd = 0;
        ALUsrcB = 0;
        Immsrc = I;
        ALUControl = ADD;
        case (Opcode)
            7'b0110111, 7'b0010111: begin  // LUI, AUIPC
                Immsrc = U;
                ALUsrcB = 1;
                WritesRd = 1;
                UseZero = Opcode[5];
                UsePC = ~Opcode[5];
            end
            7'b1101111: begin  // JAL
                Jal = 1;
                UsePC = 1;
                ALUsrcB = 1;
                Immsrc = J;
                WritesRd = 1;
            end
            7'b1100111: begin  // JALR
                Illegal = (Funct3 != 0);
                Jalr = 1;
                ALUsrcB = 1;
                WritesRd = 1;
            end
            7'b1100011: begin
                Illegal = (Funct3[2:1] == 2'b01);
                Branch = 1;
                Immsrc = B;
                ALUControl = SUB;
            end
            7'b0000011: begin
                Illegal = (Funct3 == 3) || (Funct3 >= 6);
                Load = 1;
                ALUsrcB = 1;
                WritesRd = 1;
            end
            7'b0100011: begin
                Illegal = (Funct3 > 2);
                Store   = 1;
                Immsrc  = S;
                ALUsrcB = 1;
            end
            7'b0110011, 7'b0010011: begin
                WritesRd = 1;
                ALUsrcB  = op_imm;
                if (!op_imm && Funct7 == 7'b0000001) begin
                    ALUControl = {2'b10, Funct3};
                end else begin
                    // 非移位 I 型的高七位是立即数，不可作 funct7 检查。
                    if (!op_imm || Funct3 == 1 || Funct3 == 5)
                        Illegal=(Funct7!=0) && !(Funct7==7'h20 &&
                                (Funct3==5 || (!op_imm && Funct3==0)));
                    case (Funct3)
                        0: ALUControl = (!op_imm && Funct7[5]) ? SUB : ADD;
                        1: ALUControl = SLL;
                        2: ALUControl = SLT;
                        3: ALUControl = SLTU;
                        4: ALUControl = XOR_OP;
                        5: ALUControl = Funct7[5] ? SRA : SRL;
                        6: ALUControl = OR_OP;
                        7: ALUControl = AND_OP;
                    endcase
                end
            end
            default: Illegal = 1;  // 屏障与系统指令在外层识别
        endcase
        if (Illegal) begin
            WritesRd = 0;
            Load = 0;
            Store = 0;
            Branch = 0;
            Jal = 0;
            Jalr = 0;
        end
    end
endmodule
module V3PipeExtend (
    input  wire [31:0] Imm,
    input  wire [ 2:0] ImmSrc,
    output wire [31:0] ImmOut
);
    wire [31:0] imm_i = {{20{Imm[31]}}, Imm[31:20]};
    wire [31:0] imm_s = {{20{Imm[31]}}, Imm[31:25], Imm[11:7]};
    wire [31:0] imm_b = {{20{Imm[31]}}, Imm[7], Imm[30:25], Imm[11:8], 1'b0};
    wire [31:0] imm_j = {{12{Imm[31]}}, Imm[19:12], Imm[20], Imm[30:21], 1'b0};

    assign ImmOut = ImmSrc[2] ? {Imm[31:12], 12'b0} :
                    ImmSrc[1] ? (ImmSrc[0] ? imm_j : imm_b)
                              : (ImmSrc[0] ? imm_s : imm_i);
endmodule

// M 扩展为组合实现。高频设计可在此外加流水级或改用多周期乘除单元。
module V3PipeALU (
    input  wire [31:0] A,
    B,
    input  wire [ 4:0] Op,
    output reg  [31:0] Y
);
    // 33 位操作数统一处理有符号、混合符号和无符号高半积。
    wire signed [32:0] ma = {((Op == 17 || Op == 18) & A[31]), A};
    wire signed [32:0] mb = {((Op == 17) & B[31]), B};
    wire signed [65:0] product = ma * mb;

    // 先做无符号幅值运算，再恢复符号。INT_MIN / -1 自然得到 INT_MIN。
    wire neg_a = ~Op[0] & A[31];
    wire neg_b = ~Op[0] & B[31];
    wire [31:0] dividend = neg_a ? -A : A;
    wire [31:0] divisor = (B == 0) ? 32'd1 : neg_b ? -B : B;
    wire [31:0] quotient = dividend / divisor;
    wire [31:0] remainder = dividend % divisor;
    always @* begin
        case (Op)
            5'd0: Y = A + B;
            5'd1: Y = A - B;
            5'd2: Y = A & B;
            5'd3: Y = A | B;
            5'd5: Y = A ^ B;
            5'd4: Y = {31'b0, $signed(A) < $signed(B)};
            5'd6: Y = {31'b0, A < B};
            5'd7: Y = A << B[4:0];
            5'd8: Y = A >> B[4:0];
            5'd9: Y = $signed(A) >>> B[4:0];
            5'd16: Y = product[31:0];  // MUL
            5'd17, 5'd18, 5'd19: Y = product[63:32];  // MULH, MULHSU, MULHU
            5'd20, 5'd21:  /* DIV, DIVU */
            Y = (B == 0) ? 32'hffffffff : (neg_a ^ neg_b) ? -quotient : quotient;
            5'd22, 5'd23:  /* REM, REMU */
            Y = (B == 0) ? A : neg_a ? -remainder : remainder;
            default: Y = 32'b0;
        endcase
    end
endmodule
`endif

`ifndef SYNTHESIS
module tb_pipeline_v3;
    reg clk = 0, reset = 1, ready = 1, fence_ready = 1;
    always #5 clk = ~clk;
    reg [31:0] imem[0:255], dmem[0:255];
    wire [31:0] pc, addr, wd, rpc, data, trap_pc, trap_value;
    wire [3:0] be, cause;
    wire [4:0] rd;
    wire req, we, retire, rw, trap, fence;
    wire [31:0] instruction = imem[pc[9:2]];
    wire [31:0] read_data = dmem[addr[9:2]];
    controller_part_pipeline_v3 dut (
        .clk(clk),
        .reset(reset),
        .PC(pc),
        .InstrReq(req),
        .InstrReady(ready),
        .Instr(instruction),
        .mem_read_data(read_data),
        .mem_address(addr),
        .mem_write_enable(we),
        .mem_byte_enable(be),
        .mem_write_data(wd),
        .TrapValid(trap),
        .TrapPC(trap_pc),
        .TrapValue(trap_value),
        .TrapCause(cause),
        .TrapReady(1'b0),
        .TrapTarget(32'd0),
        .FenceReq(fence),
        .FenceReady(fence_ready),
        .RetireValid(retire),
        .RetirePC(rpc),
        .Rd(rd),
        .RdData(data),
        .Regwrite(rw)
    );

    integer checks = 0, errors = 0;
    task automatic check(input string label_text, input [31:0] got, expected);
        begin
            checks = checks + 1;
            if (got !== expected) begin
                $display("FAIL %s got=%h expected=%h t=%0t", label_text, got, expected, $time);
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
            if (dut.dv && dut.di == 32'h0000a233) check("v2 SLT control", {27'b0, dut.dalu}, 4);
            if (dut.load_use && !dut.blocked) bubbles = bubbles + 1;
            if (we === 1'b1) begin
                if (stores >= 7) $fatal(1, "unexpected store pc=%h", dut.mpc);
                check("store address", addr, store_addr[stores]);
                check("store lanes", {28'b0, be}, {28'b0, store_be[stores]});
                check("store data", wd, store_data[stores]);
                stores = stores + 1;
                for (k = 0; k < 4; k = k + 1) if (be[k]) dmem[addr[9:2]][8*k+:8] <= wd[8*k+:8];
            end else begin
                check("no stray write", {31'b0, we}, 0);
                check("inactive byte lanes", {28'b0, be}, 0);
            end
            if (retire) begin
                if (done_count >= count) $fatal(1, "unexpected retirement %h", rpc);
                check("retire PC", rpc, exp_pc[done_count]);
                check("write enable", {31'b0, rw}, {31'b0, exp_rd[done_count] != 0});
                if (rw) begin
                    check("destination", {27'b0, rd}, {27'b0, exp_rd[done_count]});
                    check($sformatf("writeback pc=%h", rpc), data, exp_val[done_count]);
                end
                done_count = done_count + 1;
            end
        end
    initial begin
        #10000;
        $fatal(1, "timeout pc=%h retired=%0d", pc, done_count);
    end

    initial begin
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
        for (i = 1; i < 32; i = i + 1) emit_ins({7'b0, i[4:0], i[4:0], 3'b000, i[4:0], 7'h33}, i[4:0], i * 2);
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

        repeat (2) @(negedge clk);
        reset = 0;
        fence_ready = 0;
        repeat (4) @(negedge clk);
        ready = 0;
        repeat (2) @(negedge clk);
        ready = 1;
        wait (fence);
        @(negedge clk);
        repeat (2) begin
            check("fence stall", {30'b0, fence, req}, 2);
            @(negedge clk);
        end
        fence_ready = 1;
        wait (trap);
        repeat (3) @(negedge clk);
        check("trap pending", {31'b0, trap}, 1);
        check("trap pc", trap_pc, n * 4);
        check("trap cause", {28'b0, cause}, 6);
        check("trap value", trap_value, 3);
        check("stores", stores, 7);
        check("retire count", done_count, count);
        check("load use cycles", bubbles, 1);
        check("x0", dut.rf[0], 0);
        check("wrong path suppressed", dut.rf[1], 32'hdeadbeef);
        check("untouched word", dmem[0], 32'h80ff7f01);
        check("x10", dut.rf[10], 32'h80000000);
        check("x11", dut.rf[11], 32'hffffffff);
        check("x12", dut.rf[12], 32'h55555555);
        for (i = 13; i < 32; i = i + 1) check("neighbor registers", dut.rf[i], 2 * i);
        // 在两个上升沿之间复位，不能靠下一次时钟清零。
        #1 reset = 1;
        #1;
        check("async reset PC", pc, 0);
        for (i = 0; i < 32; i = i + 1) check($sformatf("async x%0d", i), dut.rf[i], 0);
        check("reset requests", {27'b0, req, we, trap, fence, rw}, 0);
        if (errors != 0) $fatal(1, "%0d failures / %0d checks", errors, checks);
        $display("PASS %0d checks, %0d retired, %0d stores", checks, done_count, stores);
        $finish;
    end
endmodule
`endif
