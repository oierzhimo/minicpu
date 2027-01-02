# SI100B 2026 Spring — RISC-V miniCPU

SI100B EE Part Project by **lzm**, **zxy**, and **yh**.

实现 13 条 RV32I 子集指令（`add`, `addi`, `sub`, `and`, `andi`, `or`, `ori`, `slt`, `slti`, `lw`, `sw`, `bne`, `jal`）的单周期 RISC-V 处理器（Logisim-evolution）及配套 Python 汇编器。

---

## 目录结构

```text
minicpu/
├── README.md               # 本说明：分工、接口契约与测试方式
├── docs/                   # 课程官方手册与 Project Lecture PDF
├── templates/              # 官方原始模板（只读参考，勿直接修改）
├── assembler/              # Python 汇编器（Gradescope 20 分）
│   ├── assembler.py        # 提交文件
│   └── tests/              # 4 组官方测试汇编、期望机器码与自测脚本
├── cpu/                    # Logisim 处理器（Gradescope 30 分）
│   ├── miniCPU.circ        # 最终总装提交文件（含 TOP 与 testbench）
│   └── modules/            # 三人独立开发与自测的子电路（避免合并冲突）
│       ├── alu.circ        # lzm: ALU (+ SrcBMux)
│       ├── pc.circ         # lzm: PC + PCPlus4Adder + PCTargetAdder + PCMux
│       ├── regfile.circ    # zxy: 32x32 Register File (+ ResultMux / 访存接口)
│       └── controller.circ # yh:  Controller + Immediate Extender
├── tests/                  # 整机自动化测试脚本（导出并校验 DMEM）
└── report/                 # LaTeX 报告与答辩 PPT
```

---

## 组内分工

| 成员 | 硬件子电路（`cpu/modules/`） | 软件 / 协作任务 |
|---|---|---|
| **lzm** | `alu.circ`（ALU + `SrcBMux`）<br>`pc.circ`（PC、`PC+4`、`PC+ImmExt`、`PCMux`） | 整机 `TOP` 总装联调、自动化测试、文档/答辩统筹 |
| **zxy** | `regfile.circ`（32×32 Register File，`x0` 恒 0）<br>访存接口与写回通路（`memAddress`/`memWriteData`/`memWriteEnable`/`memByteEnable0~3`/`memReadData`、`ResultMux`） | 边界测试用例设计（`x0` 不可写、负偏移、边界值等） |
| **yh** | `controller.circ`（Controller + Immediate Extender） | `assembler/assembler.py`（Python 汇编器，20 分） |

> **给 zxy 的重要提示**：在官方模板 `cpu/miniCPU.circ` 中，**IMEM（ROM）和 DMEM（RAM）已经内置在 `testbench` 电路里**，`TOP` 内部不需要自建 RAM/ROM，而是通过 `TOP` 预留的接口 Tunnel 与外部内存交互。`TOP` 内部红框标注 `DON'T TOUCH!` 的接口区请勿改动。

---

## 硬件接口契约（三人统一约定）

严格对齐 `docs/SI100B-MiniCPU-2026SP.pdf` 第 3 章，确保总装零返工：

### 1. `TOP` 外部接口 Tunnel（官方模板已预置）
- **输入**：`clk` (1), `rst` (1, 异步复位), `inst` (32), `memReadData` (32)
- **输出**：`PC` (32), `memWriteEnable` (1), `memAddress` (32), `memWriteData` (32), `regWriteEnable` (1), `regWriteAddress` (5), `regWriteData` (32), `memByteEnable0`~`memByteEnable3` (各 1-bit；基础 `sw` 均置为 `1`)

### 2. ALU（lzm）
- **输入**：`SrcA` (32), `SrcB` (32), `ALUControl` (3)
- **输出**：`ALUResult` (32), `Zero` (1, 当 `ALUResult == 0` 时为 `1`)
- **`ALUControl[2:0]` 编码**：
  - `000`: Add (`SrcA + SrcB`)
  - `001`: Sub (`SrcA - SrcB`)
  - `010`: And (`SrcA & SrcB`)
  - `011`: Or (`SrcA | SrcB`)
  - `101`: Slt（有符号比较：`SrcA < SrcB ? 1 : 0`）

### 3. Register File（zxy）
- **输入**：`CLK` (1), `RST` (1, 异步), `WE` (1), `A1` (5, `inst[19:15]`), `A2` (5, `inst[24:20]`), `A3` (5, `inst[11:7]`), `WD3` (32)
- **输出**：`RD1` (32), `RD2` (32)
- **行为**：组合逻辑读，上升沿写；**`x0` 永远读出 `0` 且忽略写入**。
- **`ResultMux`（`ResultSrc[1:0]`）**：`00` → `ALUResult`，`01` → `memReadData`，`10` → `PCPlus4`。

### 4. Immediate Extender & Controller（yh）
- **Immediate Extender**：输入 `Instr` (32), `ImmSrc` (2)；输出 `ImmExt` (32, 符号扩展)
  - `ImmSrc[1:0]`：`00` = I-type，`01` = S-type，`10` = B-type（含末尾 `0`），`11` = J-type（含末尾 `0`）
- **Controller**：输入 `op` (`inst[6:0]`), `funct3` (`inst[14:12]`), `funct7` (`inst[31:25]`), `Zero` (1)
  - 输出：`PCSrc` (1), `ResultSrc` (2), `MemWrite` (1), `ALUControl` (3), `ALUSrcB` (1), `ImmSrc` (2), `RegWrite` (1)
  - **关键防坑**：
    1. `bne` 在 **`Zero == 0`**（即 `rs1 != rs2`）时跳转（`PCSrc = 1`）。
    2. `addi x5, x0, 0x400` 的 `inst[31:25]` 恰好形似 `funct7 = 0100000`，译码器必须先看 `op`，**不能**对 I-type 误判 `sub`。

---

## 协作规范

1. **避免 `.circ` XML 合并冲突**：三人分别在 `cpu/modules/` 下编辑自己的子电路文件并独立测试；不要同时修改 `cpu/miniCPU.circ`，由 **lzm** 统一合入 `TOP`。
2. **分支建议**：各自在 `feat/alu`、`feat/memory`、`feat/controller-asm` 开发，测通后合并回 `main`。

---

## 本地测试方法

### 1. 测试 Python 汇编器
```bash
python assembler/tests/run_tests.py
```

### 2. 测试 Logisim miniCPU（校验 DMEM 前 30 个 word）
```bash
python tests/check_dmem.py
```
（自动调用 `logisim-evolution --toplevel-circuit testbench --tty table --save dmem.img cpu/miniCPU.circ` 并逐项比对期望值。）

## HDL 整机联调

在仓库根目录运行 `make test`。依赖、波形和源码打包见 [HDL.md](HDL.md)。
