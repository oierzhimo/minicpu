SRC = rtl/alu.v rtl/controller_template.v rtl/fwd_mux.v rtl/load_ext.v rtl/mem_interface.v rtl/pc.v rtl/pipeline_regs.v rtl/regfile.v rtl/result_mux.v cpu_top.v
FILES = $(SRC) tb/tb_integration.sv negative.py HDL.md Makefile .gitignore
.PHONY: test verilator icarus wave synth negative package clean
test: verilator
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
	rm -rf build/obj build/sim build/ports.vcd build/MiniCPU_v3_HDL.zip
