# MiniCPU v3 HDL 工程

在 Linux 上解压后进入含 Makefile 的目录，执行 `make test`。默认使用 Verilator 编译并运行 tb/tb_integration.sv。任何差异都会报告期望值、实测值和现场信息，并以非零状态退出。

本机验证版本为 Verilator 5.032、GNU Make 4.4.1、G++ 15.2.0。其余命令按需安装 Icarus Verilog 13.0 devel、Yosys 0.50+56、Python 3.14.4（仅标准库）。不需要下载外部测试向量。

预期输出包含以下两行。

```text
directed: retired=110 stores=7 load-use=1
PASS checks=50832 cycles=6755 stores=1642 stalls=59 runs=33
```

- `make icarus` 用 Icarus 运行同一套自检。
- `make wave` 用 Icarus 生成波形，执行 `gtkwave build/ports.vcd` 查看。
- `make synth` 用 Yosys 检查层次和结构，不含布局布线与时序分析。
- `make negative` 用 Python 和 Icarus 对临时副本注入六种接线错误，检查是否被拦截。
- `make package` 按 Makefile 中的 FILES 清单重建 build/MiniCPU_v3_HDL.zip，即使已生成波形也不会打包。该包仅对应手册第 5 节的 HDL 工程部分。报告、自写汇编测试材料和其他提交文件需另行汇总。
- `make clean` 清除本工程的构建产物和生成的压缩包。

## 硬件接口

综合顶层选 cpu_top。clk 上升沿推进，rst 异步高有效。pc_out 为字节地址，inst 由组合 ROM 返回。mem_address 为原始字节地址，mem_read_data 组合返回所在的对齐 32 位字。上升沿仅在 mem_write_enable 有效时按 mem_byte_enable 写对应字节，低地址对应低字节。无 ready 或延迟读支持。reg_write、rd、wb_data 观察非零寄存器写回。

保留包内全部 RTL。顶层复用 V3PipeDecoder、V3PipeExtend、V3PipeALU，基础运算走独立 alu，SLT 从内部 5 映射到 4，XOR 等扩展运算保留五位控制。WB 到 ID 同拍旁路，EX 前递优先 MEM。load-use 冻结 PC 与 IF/ID，ID/EX 插气泡。mem_interface 空闲时仍输出掩码，顶层在非写周期将其归零。

无缓冲存储器上普通 FENCE 按空操作处理。非法指令、系统调用、非对齐访问或错误跳转目标置 fault，fault_pc 指向出错指令。较老指令继续排空，复位后恢复。没有实现原单体核的外部异常应答、等待协议或中断。

## 验证范围

tb/tb_integration.sv 的定向程序来自先前的控制器测试，显式检查 110 条退休指令的参考 PC、实际写回和 7 笔存储。另有固定种子的 32 组各 200 条计算和访存指令。两套独立 RAM 逐拍分别接收总装核与原单体核的写入，末尾比较全部 256 个字和 32 个寄存器。参考核 MemReady、InstrReady、FenceReady 固定为 1。参考核复位为同步，额外单独检查总装核的异步复位。

两个模拟器执行同一套测试。参考核与总装核共享译码和扩展运算模块，差分测试无法排除共有错误。检查次数含每拍重复检查，不代表独立指令数量。
