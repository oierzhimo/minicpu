# SI100B miniCPU — 接口约定 v2（HDL · 5 级流水线）

> 状态：**提案**（默认采纳：发出后 18:00 前无异议即冻结）
> 作者：zxy · 修改接口须群里知会并更新本文件
> 原则：**只定接口，不定对方内部实现**。

## 0. 通用约定

- 时钟：`posedge clk`；复位：**异步、高有效**（`always @(posedge clk or posedge rst)`）。
- 所有控制信号高有效（除非注明）；位宽写作 `[N]` = N bit，`[N:0]` = N+1 bit。
- 命名：全小写、`_` 分隔；跨级信号加前缀（`if_id_`、`id_ex_`、`ex_mem_`、`mem_wb_`）。
- 组合用 `assign` / `always @(*)`；时序用 `always @(posedge clk or posedge rst)` + **`<=`**。
- **x0 恒 0**：regfile 读时 `(a==0)?0:regs[a]`；写时 `a3!=0` 才写。

### 控制码表（全组必须一致）

| 信号 | 编码 |
|---|---|
| `alu_ctrl[3:0]` | 0=ADD 1=SUB 2=AND 3=OR 4=SLT |
| `result_src[1:0]` | 00=ALUResult 01=memReadData 10=PCPlus4 |
| `fwdA[1:0]` / `fwdB[1:0]` | 00=ID/EX 原值；01=EX/MEM 的 ALU 结果；10=MEM/WB 的 wb_data |

---

## 1. v1 模块接口（**不变**，已完成）

### regfile（zxy）
| 端口 | 方向 | 位宽 | 说明 |
|---|---|---|---|
| clk, rst, we | in | 1 | 时钟 / 异步复位 / 写使能 |
| a1, a2 | in | 5 | 两个读地址 |
| a3 | in | 5 | 写地址 |
| wd3 | in | 32 | 写数据 |
| rd1, rd2 | out | 32 | 两个读数据 |

### alu（lzm）
| 端口 | 方向 | 位宽 | 说明 |
|---|---|---|---|
| a, b | in | 32 | 两个操作数 |
| alu_ctrl | in | 4 | 见控制码表 |
| result | out | 32 | 结果 |
| zero | out | 1 | result==0 |

### immgen（yh）：`inst[32]` → `imm[32]`
### controller（yh）
| 端口 | dir | w | 说明 |
|---|---|---|---|
| inst | in | 32 | 指令 |
| reg_write | out | 1 | 写寄存器 |
| alu_src | out | 1 | 0=rs2，1=imm |
| alu_ctrl | out | 4 | 见码表 |
| mem_write | out | 1 | sw |
| result_src | out | 2 | 见码表 |
| branch | out | 1 | bne |
| jump | out | 1 | jal |

### result_mux（zxy）
| 端口 | 方向 | 位宽 | 说明 |
|---|---|---|---|
| alu_result, mem_read_data, pc_plus4 | in | 32 | |
| result_src | in | 2 |
| wb_data | out | 32 |

### mem_interface（zxy）
| 端口 | 方向 | 位宽 | 说明 |
|---|---|---|---|
| alu_result, rd2 | in | 32 | |
| mem_write | in | 1 |
| mem_address, mem_write_data | out | 32 |
| mem_write_enable | out | 1 |
| mem_byte_enable | out | 4 | 基础版恒 `4'b1111` |

---

## 2. 流水线寄存器（`pipeline_regs.v`，lzm）——**字段表**

4 组独立寄存器（共用 `clk, rst`；`stall` 冻结、`flush` 清控制）：

| 级间 | 字段 |
|---|---|
| **IF/ID** | `pc[31:0]`, `inst[31:0]` |
| **ID/EX** | `pc[31:0]`, `rs1[4:0]`, `rs2[4:0]`, `rd[4:0]`, `rd1[31:0]`, `rd2[31:0]`, `imm[31:0]`；控制：`reg_write, alu_src, alu_ctrl[3:0], mem_write, result_src[1:0], branch, jump` |
| **EX/MEM** | `alu_result[31:0]`, `rd2[31:0]`, `rd[4:0]`, `pc_plus4[31:0]`；控制：`reg_write, mem_write, result_src[1:0]` |
| **MEM/WB** | `wb_data[31:0]`, `rd[4:0]`, `reg_write` |

- `stall=1`：冻结 PC / IF/ID / ID/EX（并向 ID/EX 插气泡＝控制位清 0）。
- `flush=1`：清 IF/ID、ID/EX 的**控制信号**（转移去错路径的指令不得写回）。
- 控制信号要**跟着指令走过各级**；`pc_plus4` 一路带到 WB（jal 用）。

## 3. `hazard_unit.v`（yh）

| 端口 | dir | w | 说明 |
|---|---|---|---|
| `if_id_rs1`, `if_id_rs2` | in | 5 | ID 段当前指令的两个源号（判 load-use） |
| `id_ex_rs1`, `id_ex_rs2` | in | 5 | EX 段指令源号（选前递） |
| `id_ex_rd` | in | 5 | EX 段目标号 |
| `id_ex_is_load` | in | 1 | EX 段是 lw（= result_src==01） |
| `ex_mem_rd`, `ex_mem_reg_write` | in | 5,1 | EX/MEM 段 |
| `mem_wb_rd`, `mem_wb_reg_write` | in | 5,1 | MEM/WB 段 |
| `ex_branch_taken`, `ex_jump` | in | 1,1 | EX 段判定的分支/跳转 |
| **`fwdA`, `fwdB`** | out | 2 | 前递选择（见码表） |
| **`stall`** | out | 1 | 冻结信号 |
| **`flush`** | out | 1 | 冲刷信号 |

规则（记说法）：
- 前递：`ex_mem_reg_write && ex_mem_rd!=0 && ex_mem_rd==id_ex_rs1` → fwdA=01；
  else `mem_wb_reg_write && mem_wb_rd!=0 && ==` → fwdA=10；else 00。fwdB 同（用 rs2）。**x0 不参与**。
- load-use：`id_ex_is_load && id_ex_rd!=0 && (id_ex_rd==if_id_rs1 || ==if_id_rs2)` → `stall=1`（停 1 拍）。
- `flush = ex_branch_taken | ex_jump`。

## 4. `fwd_mux.v`（zxy）

单个 3 选 1（套两份：A 口用 `fwdA`，B 口用 `fwdB`）：

| 端口 | dir | w | 说明 |
|---|---|---|---|
| `orig` | in | 32 | ID/EX 送来的原寄存器值 |
| `ex_mem_val` | in | 32 | EX/MEM 的 alu_result |
| `mem_wb_val` | in | 32 | MEM/WB 的 wb_data |
| `sel` | in | 2 | = fwdA / fwdB（00/01/10 见码表） |
| `op` | out | 32 | 送 ALU 的操作数 |

## 5. 五段职责（名字固定）

- **IF**：`pc`（上升沿更新）；`inst = imem[pc>>2]`（tb 模型）。
- **ID**：controller → 控制、immgen → imm、regfile 读（a1=rs1,a2=rs2）。
- **EX**：alu；**分支比较（用前递后的数）**；`pc_plus4 = id_ex_pc+4`、`pc_target=id_ex_pc+id_ex_imm`；`branch_taken = id_ex_branch && !alu_zero`；`jump` 同样改 PC。
- **MEM**：mem_interface → mem_address/mem_write_data/mem_write_enable/mem_byte_enable；DMEM 读回 mem_read_data。
- **WB**：result_mux → wb_data → regfile(wd3, a3=mem_wb_rd, we=mem_wb_reg_write)。

## 6. 文件归属（v2）

| 谁 | 文件 |
|---|---|
| **zxy** | regfile.v, result_mux.v, mem_interface.v, **fwd_mux.v** |
| **yh** | controller.v, immgen.v, **hazard_unit.v**, assembler |
| **lzm** | cpu_top.v, pc.v, alu.v, **pipeline_regs.v**, tb, Makefile |

## 7. 打法

1. 单周期 13 条已过（基准）。
2. 改 5 级、**先只做 stall 版** → +10。
3. 再加前递 + 分支冲刷 → +20。
