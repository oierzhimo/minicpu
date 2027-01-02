#!/usr/bin/env python3
"""Run all official miniCPU assembler tests."""

from pathlib import Path
import subprocess
import sys
import tempfile


TESTS = [
    ("01_arithmetic.s", "01_arithmetic.expected.txt"),
    ("02_memory_offset.s", "02_memory_offset.expected.txt"),
    ("03_jump_label.s", "03_jump_label.expected.txt"),
    ("04_standard_comments.s", "04_standard_comments.expected.txt"),
]


def main() -> int:
    tests_dir = Path(__file__).resolve().parent
    assembler = tests_dir.parent / "riscv_assembler.py"
    if not assembler.exists():
        print(f"Assembler not found: {assembler}", file=sys.stderr)
        return 1

    all_passed = True
    with tempfile.TemporaryDirectory() as tmpdir:
        for asm_name, exp_name in TESTS:
            asm_path = tests_dir / asm_name
            exp_path = tests_dir / exp_name
            out_path = Path(tmpdir) / f"{asm_path.stem}.out.txt"

            proc = subprocess.run(
                [sys.executable, str(assembler), str(asm_path), str(out_path)],
                capture_output=True,
                text=True,
            )
            if proc.returncode != 0:
                print(f"[FAIL] {asm_name}: assembler exited with {proc.returncode}")
                if proc.stderr:
                    print(proc.stderr.strip())
                all_passed = False
                continue

            expected = [line.strip() for line in exp_path.read_text(encoding="utf-8").splitlines() if line.strip()]
            actual = [line.strip() for line in out_path.read_text(encoding="utf-8").splitlines() if line.strip()]

            if actual == expected:
                print(f"[PASS] {asm_name} ({len(expected)} instructions)")
            else:
                all_passed = False
                print(f"[FAIL] {asm_name}: expected {len(expected)} lines, got {len(actual)} lines")
                for idx in range(max(len(expected), len(actual))):
                    e = expected[idx] if idx < len(expected) else "<missing>"
                    a = actual[idx] if idx < len(actual) else "<missing>"
                    if e != a:
                        print(f"  line {idx + 1}: expected {e}, actual {a}")
                        break

    return 0 if all_passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
