# Makefile —— SI100B miniCPU (HDL 5-stage pipeline) 统一构建与自动化回归测试
VERILATOR := verilator
VFLAGS    := --binary --timing -Wall -Wno-fatal
VSTRICT   := --binary --timing -Wall
BUILD_DIR := /tmp/minicpu_build

# --- 1. lzm 模块化 5 级流水线（完整 RV32I + 自研多周期 RV32M MDU）---
CTRL_SRC   := $(if $(wildcard rtl/controller.v),rtl/controller.v,tb/stubs/controller.v)
IMM_SRC    := $(if $(wildcard rtl/immgen.v),rtl/immgen.v,tb/stubs/immgen.v)
HAZARD_SRC := $(if $(wildcard rtl/hazard_unit.v),rtl/hazard_unit.v,tb/stubs/hazard_unit.v)

CPU_RTL := rtl/cpu_top.v rtl/pc.v rtl/alu.v rtl/mdu.v rtl/pipeline_regs.v \
           rtl/regfile.v rtl/fwd_mux.v rtl/mem_interface.v rtl/load_ext.v rtl/result_mux.v \
           $(CTRL_SRC) $(IMM_SRC) $(HAZARD_SRC)

# --- 2. 团队 v3 差分集成工程（对齐 HDL.md 与 tb/tb_integration.sv）---
SRC   = rtl/alu.v rtl/controller_template.v rtl/fwd_mux.v rtl/load_ext.v rtl/mem_interface.v \
        rtl/pc.v rtl/pipeline_regs.v rtl/regfile.v rtl/result_mux.v cpu_top.v
FILES = $(SRC) tb/tb_integration.sv negative.py HDL.md Makefile .gitignore

.PHONY: all test test_unit test_cpu test_rv32im test_alu test_mdu test_pc test_pipeline_regs test_zxy \
        verilator icarus wave synth negative package clean

all: test

test: test_unit test_cpu test_rv32im verilator
	@echo "============================================================="
	@echo "  ALL UNIT + RV32IM (MDU) + v3 INTEGRATION TESTS PASS        "
	@echo "============================================================="

test_unit: test_alu test_mdu test_pc test_pipeline_regs test_zxy

test_alu:
	@mkdir -p $(BUILD_DIR)/alu
	$(VERILATOR) $(VSTRICT) -Mdir $(BUILD_DIR)/alu --top-module tb_alu rtl/alu.v tb/tb_alu.sv
	$(BUILD_DIR)/alu/Vtb_alu

test_mdu:
	@mkdir -p $(BUILD_DIR)/mdu
	$(VERILATOR) $(VSTRICT) -Mdir $(BUILD_DIR)/mdu --top-module tb_mdu rtl/mdu.v tb/tb_mdu.sv
	$(BUILD_DIR)/mdu/Vtb_mdu

test_pc:
	@mkdir -p $(BUILD_DIR)/pc
	$(VERILATOR) $(VSTRICT) -Mdir $(BUILD_DIR)/pc --top-module tb_pc rtl/pc.v tb/tb_pc.sv
	$(BUILD_DIR)/pc/Vtb_pc

test_pipeline_regs:
	@mkdir -p $(BUILD_DIR)/pregs
	$(VERILATOR) $(VSTRICT) -Mdir $(BUILD_DIR)/pregs --top-module tb_pipeline_regs rtl/pipeline_regs.v tb/tb_pipeline_regs.sv
	$(BUILD_DIR)/pregs/Vtb_pipeline_regs

test_zxy:
	@mkdir -p $(BUILD_DIR)/regfile $(BUILD_DIR)/result_mux $(BUILD_DIR)/fwd_mux $(BUILD_DIR)/load_ext $(BUILD_DIR)/mem_if
	$(VERILATOR) $(VFLAGS) -Mdir $(BUILD_DIR)/regfile --top-module tb_regfile rtl/regfile.v tb/tb_regfile.sv
	$(BUILD_DIR)/regfile/Vtb_regfile
	$(VERILATOR) $(VFLAGS) -Mdir $(BUILD_DIR)/result_mux --top-module tb_result_mux rtl/result_mux.v tb/tb_result_mux.sv
	$(BUILD_DIR)/result_mux/Vtb_result_mux
	$(VERILATOR) $(VFLAGS) -Mdir $(BUILD_DIR)/fwd_mux --top-module tb_fwd_mux rtl/fwd_mux.v tb/tb_fwd_mux.sv
	$(BUILD_DIR)/fwd_mux/Vtb_fwd_mux
	$(VERILATOR) $(VFLAGS) -Mdir $(BUILD_DIR)/load_ext --top-module tb_load_ext rtl/load_ext.v tb/tb_load_ext.sv
	$(BUILD_DIR)/load_ext/Vtb_load_ext
	$(VERILATOR) $(VFLAGS) -Mdir $(BUILD_DIR)/mem_if --top-module tb_mem_interface rtl/mem_interface.v tb/tb_mem_interface.sv
	$(BUILD_DIR)/mem_if/Vtb_mem_interface

test_cpu:
	@mkdir -p $(BUILD_DIR)/cpu
	@echo "[INFO] Using controller=$(CTRL_SRC) immgen=$(IMM_SRC) hazard=$(HAZARD_SRC)"
	$(VERILATOR) $(VSTRICT) -Wno-UNUSEDSIGNAL -Mdir $(BUILD_DIR)/cpu --top-module tb_cpu_top $(CPU_RTL) tb/tb_cpu_top.sv
	$(BUILD_DIR)/cpu/Vtb_cpu_top

test_rv32im:
	@mkdir -p $(BUILD_DIR)/rv32im
	@echo "[INFO] Running full RV32IM 5-stage pipeline test (self-designed MDU)"
	$(VERILATOR) $(VSTRICT) -Wno-UNUSEDSIGNAL -Mdir $(BUILD_DIR)/rv32im --top-module tb_rv32im $(CPU_RTL) tb/tb_rv32im.sv
	$(BUILD_DIR)/rv32im/Vtb_rv32im

verilator: build/obj/Vtb
	./build/obj/Vtb

build/obj/Vtb: $(SRC) tb/tb_integration.sv Makefile
	# Verilator's generated makefile rejects spaces in the build path.
	mkdir -p build/obj
	@set -eu; tmp=$$(mktemp -d /tmp/minicpu.XXXXXXXX); \
	trap 'rm -rf "$$tmp"' EXIT; \
	verilator --binary --timing -j 4 --top-module tb --Mdir "$$tmp" $(SRC) tb/tb_integration.sv; \
	cp "$$tmp/Vtb" "$@"

build/sim: $(SRC) tb/tb_integration.sv Makefile
	mkdir -p build
	iverilog -g2012 -s tb -o $@ $(SRC) tb/tb_integration.sv

icarus: build/sim
	vvp $<

wave: build/sim
	cd build && vvp sim +wave

synth:
	yosys -q -p "read_verilog $(SRC); hierarchy -check -top cpu_top; proc; opt; check -assert"

negative:
	python3 negative.py

package: $(FILES)
	mkdir -p build
	python3 -c 'import sys,zipfile; z=zipfile.ZipFile("build/MiniCPU_v3_HDL.zip","w",zipfile.ZIP_DEFLATED); [z.write(p) for p in sys.argv[1:]]; z.close()' $(FILES)

clean:
	rm -rf $(BUILD_DIR) obj_dir build/obj build/sim build/ports.vcd build/MiniCPU_v3_HDL.zip
