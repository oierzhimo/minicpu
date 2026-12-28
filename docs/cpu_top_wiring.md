# 字节/半字访存 —— cpu_top 接线说明（zxy）

数据流（新增的两条线用 ★ 标）：

    IF/ID.inst[14:12] ---- ★funct3 ----> ID/EX.funct3 ---- ★ ----> EX/MEM.funct3
                                                            |
                      +-------------------------------------+---------------------------+
                       |                                                                 |
                       v                                                                 v
                 load_ext.funct3                                              mem_interface.funct3
                 load_ext.addr_lo = ex_mem_alu_result[1:0]
                 load_ext.mem_read_data = mem_read_data
                 load_ext.load_data ----> result_mux.mem_read_data

## 1) pipeline_regs.v: 给 ID/EX、EX/MEM 各加一个 3 位字段
（跟其它控制信号同一节奏：reset 清 0、stall 冻结、flush 清）

    // ID/EX
    id_ex_funct3 <= if_id_inst[14:12];
    // EX/MEM
    ex_mem_funct3 <= id_ex_funct3;

## 2) cpu_top.v 里：MEM 段例化 load_ext，并改 result_mux 的 mem_read_data 入口

    wire [31:0] load_data;

    load_ext u_load_ext (
        .mem_read_data (mem_read_data),             // 原来的 DMEM 读出 word（不动）
        .addr_lo       (ex_mem_alu_result[1:0]),    // 字节地址低 2 位
        .funct3        (ex_mem_funct3),
        .load_data     (load_data)
    );

    result_mux u_result_mux (
        .alu_result    (ex_mem_alu_result),
        .mem_read_data (load_data),                 // ≪ 原来是 mem_read_data，改这里
        .pc_plus4      (ex_mem_pc_plus4),
        .result_src    (ex_mem_result_src),
        .wb_data       (wb_data)
    );

    mem_interface u_mem_interface (
        .alu_result  (ex_mem_alu_result),
        .rd2         (ex_mem_rd2),
        .mem_write   (ex_mem_mem_write),
        .funct3      (ex_mem_funct3),               // ★ 新加这个端口
        .mem_address (mem_address),
        .mem_write_data (mem_write_data),
        .mem_write_enable (mem_write_enable),
        .mem_byte_enable (mem_byte_enable)
    );

## 3) tb 的 DMEM 写模型（lzm）—— 按 mem_byte_enable 逐字节写

    always @(posedge clk) if (mem_write_enable) begin
        if (mem_byte_enable[0]) dmem[mem_address[9:2]][7:0]   <= mem_write_data[7:0];
        if (mem_byte_enable[1]) dmem[mem_address[9:2]][15:8]  <= mem_write_data[15:8];
        if (mem_byte_enable[2]) dmem[mem_address[9:2]][23:16] <= mem_write_data[23:16];
        if (mem_byte_enable[3]) dmem[mem_address[9:2]][31:24] <= mem_write_data[31:24];
    end

## 4) 注意
- funct3 要跟着指令过流水：stall 冻结、flush 清掉（跟其它控制位一起）。
- 别对非 load/store 的 funct3 做解释：只有 result_src==01(load) / mem_write==1(store) 时才有意义。
- 若 result_mux 在 MEM/WB 之后才做：MEM/WB 也要带 funct3 + addr_lo（= ex_mem_alu_result[1:0]）
  或者在 MEM 段把 load_data 存进 wb_data 之前做。
