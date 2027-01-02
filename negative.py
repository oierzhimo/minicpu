"""Verify that the testbench rejects deliberate wiring mistakes in temporary copies."""
from pathlib import Path
import subprocess as sp
import tempfile
src = Path('cpu_top.v').read_text()
cases = {
    'SLT opcode': ("op == 5 ? 4'd4", "op == 5 ? 4'd5"),
    'byte enables': ("? lanes : 4'b0", "? 4'hf : 4'b0"),
    'WB-ID bypass': ('? wb_data : r1', '? r1 : r1'),
    'store forwarding': ('.rd2_in(b)', '.rd2_in(xb)'),
    'load offset': ('addr_lo(ma[1:0])', "addr_lo(2'b0)"),
    'load-use stall': ('assign stall = xwr', "assign stall = 1'b0"),
}
with tempfile.TemporaryDirectory() as tmp:
    dut = Path(tmp)/'cpu_top.v'
    sim = Path(tmp)/'sim'
    for label,(old,new) in cases.items():
        assert src.count(old)==1
        dut.write_text(src.replace(old,new))
        rtl_files = [p for p in sorted(Path('rtl').glob('*.v')) if p.name != 'cpu_top.v']
        sp.run(['iverilog','-g2012','-s','tb','-o',sim,*rtl_files,dut,'tb/tb_integration.sv'],check=True)
        r=sp.run(['vvp',sim],capture_output=True,text=True,timeout=10)
        if not r.returncode or 'FAIL ' not in r.stdout:
            raise SystemExit(f'{label} not detected: {r.stdout} {r.stderr}')
        print(label, 'detected:', r.stdout.splitlines()[0])
