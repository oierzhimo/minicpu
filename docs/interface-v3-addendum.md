# SI100B miniCPU — 接口 v3 增补：字节 / 半字访存（RV32I 扩展）

> 作者：zxy · 日期：2026-12-26 · 需全组确认后生效
> 目标：LB / LH / LBU / LHU / SB / SH（原有 LW / SW 不变）
> 依据：课程 PDF §3.1「实现字节和半字访存时，需要正确配合 memByteEnable0–3 与非对齐的 memAddress；
> 读出时 lb/lh 做符号扩展，lbu/lhu 做零扩展」

## 1. 新增模块 load_ext.v（zxy）

| 端口 | dir | w | 说明 |
|---|---|---|---|
| mem_read_data | in | 32 | DMEM 读出的对齐 word |
| addr_lo | in | 2 | 字节地址低 2 位 = alu_result[1:0] |
| funct3 | in | 3 | 指令 inst[14:12]：000=LB 001=LH 010=LW 100=LBU 101=LHU |
| load_data | out | 32 | 选择对应字节/半字并符号/零扩展后的结果 |

- 放在 **MEM 段**：load_ext(mem_read_data, ex_mem_alu_result[1:0], ex_mem_funct3) → load_data，
  把 load_data 当 result_mux 的 mem_read_data 入口用（result_src=01 的所有 load 都走）。
- 小端：byte i 在 bits [8i+7:8i]；half 用 addr_lo[1] 选低/高 16 位。

## 2. mem_interface.v 升 v3：新增 funct3[2:0] 输入

| 端口 | dir | w | 说明 |
|---|---|---|---|
| funct3 | in | 3 | 指令 inst[14:12]（store: 000=SB 001=SH 010=SW） |

输出语义（其余端口不变）：
- mem_byte_enable = 4'b0001 << alu_result[1:0]（SB）
- mem_byte_enable = 4'b0011 << alu_result[1:0]（SH；合法 addr 低 2 位 0 或 2）
- mem_byte_enable = 4'b1111（SW，与基础版一致）
- mem_write_data = rd2 << 8*alu_result[1:0]（把低 8/16 位挪到目标字节通道；SW 时 low2=0 原样）
- mem_address = alu_result（仍是字节地址，可非字对齐）

## 3. 流水线字段（lzm）

- **ID/EX** 增加 funct3[2:0]（= inst[14:12]，原样带过）
- **EX/MEM** 增加 funct3[2:0]（= id_ex_funct3）
- 若 result_mux 在 MEM/WB 之后才做：**MEM/WB** 还要带 funct3[2:0] 和 addr_lo[1:0]
  （= ex_mem_alu_result[1:0]）。若按 v2 的「MEM 段算 wb_data」就只需 EX/MEM 的 funct3。

## 4. controller（yh）只需按 opcode 解（不需要新控制信号）

- 所有 LOAD（opcode 0000011）→ result_src=01, reg_write=1, alu_src=1, mem_write=0
- 所有 STORE（opcode 0100011）→ mem_write=1, reg_write=0, alu_src=1
- 具体是 byte/half 由 funct3 一路带到 MEM 段判定（controller 不译 funct3 也行）
- 新增 4 条 I 型 load：lb/lh/lbu/lhu（funct3 000/001/100/101）、2 条 S 型 store：sb/sh（000/001）

## 5. testbench 的 DMEM 模型要按 byte enable 写（lzm）

基础版 tb 的
always @(posedge clk) if (mem_write_enable) dmem[mem_address[9:2]] <= mem_write_data;
要改成（每个字节独立写）：

~~~verilog
always @(posedge clk) if (mem_write_enable) begin
    if (mem_byte_enable[0]) dmem[mem_address[9:2]][7:0]   <= mem_write_data[7:0];
    if (mem_byte_enable[1]) dmem[mem_address[9:2]][15:8]  <= mem_write_data[15:8];
    if (mem_byte_enable[2]) dmem[mem_address[9:2]][23:16] <= mem_write_data[23:16];
    if (mem_byte_enable[3]) dmem[mem_address[9:2]][31:24] <= mem_write_data[31:24];
end
~~~

（读仍是组合的 mem_read_data = dmem[mem_address[9:2]]，不动。）

## 6. 新增文件/验证（zxy）

- rtl/load_ext.v、rtl/mem_interface.v（v3 覆盖）
- tb/tb_load_ext.sv（15 条 PASS：LB×4、LBU×4、LH×2、LHU×2、LW、LH/LHU +7FFF）
- tb/tb_mem_interface.sv（v3：SW/SB×4/SH×2/mem_write=0，共 18 条 PASS）
- 命令示例：
  - verilator --binary --timing -Wall -Wno-fatal --top-module tb_load_ext load_ext.v tb_load_ext.sv
  - verilator --binary --timing -Wall -Wno-fatal --top-module tb_mem_interface mem_interface.v tb_mem_interface.sv
