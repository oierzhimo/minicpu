#!/usr/bin/env python3
"""A small two-pass RV32IM assembler.

Usage: python3 riscv_assembler.py input.s output.txt

The code follows the simple, function-oriented style of T3.py: plain
dictionaries and lists hold the intermediate program, and parsing, layout,
encoding and output are split into short helper functions.
"""

from __future__ import annotations

import argparse
import ast
import re
import sys


# ---------------------------------------------------------------------------
# Registers, instruction tables and other constants
# ---------------------------------------------------------------------------

ABI_REGISTERS = {
    "zero": 0,
    "ra": 1,
    "sp": 2,
    "gp": 3,
    "tp": 4,
    "t0": 5,
    "t1": 6,
    "t2": 7,
    "s0": 8,
    "fp": 8,
    "s1": 9,
    "a0": 10,
    "a1": 11,
    "a2": 12,
    "a3": 13,
    "a4": 14,
    "a5": 15,
    "a6": 16,
    "a7": 17,
    "s2": 18,
    "s3": 19,
    "s4": 20,
    "s5": 21,
    "s6": 22,
    "s7": 23,
    "s8": 24,
    "s9": 25,
    "s10": 26,
    "s11": 27,
    "t3": 28,
    "t4": 29,
    "t5": 30,
    "t6": 31,
}
REGISTERS = {f"x{i}": i for i in range(32)}
REGISTERS.update(ABI_REGISTERS)

SECTION_ORDER = (".text", ".rodata", ".data", ".bss")
SECTION_ALIGNMENT = 4
MAX_IMAGE_SIZE = 256 * 1024 * 1024

# mnemonic: (opcode, funct3, funct7)
R_INSTRUCTIONS = {
    "add": (0x33, 0, 0x00),
    "sub": (0x33, 0, 0x20),
    "sll": (0x33, 1, 0x00),
    "slt": (0x33, 2, 0x00),
    "sltu": (0x33, 3, 0x00),
    "xor": (0x33, 4, 0x00),
    "srl": (0x33, 5, 0x00),
    "sra": (0x33, 5, 0x20),
    "or": (0x33, 6, 0x00),
    "and": (0x33, 7, 0x00),
    "mul": (0x33, 0, 0x01),
    "mulh": (0x33, 1, 0x01),
    "mulhsu": (0x33, 2, 0x01),
    "mulhu": (0x33, 3, 0x01),
    "div": (0x33, 4, 0x01),
    "divu": (0x33, 5, 0x01),
    "rem": (0x33, 6, 0x01),
    "remu": (0x33, 7, 0x01),
}

# mnemonic: (opcode, funct3)
I_ARITH_INSTRUCTIONS = {
    "addi": (0x13, 0),
    "slti": (0x13, 2),
    "sltiu": (0x13, 3),
    "xori": (0x13, 4),
    "ori": (0x13, 6),
    "andi": (0x13, 7),
}
# mnemonic: (opcode, funct3, funct7); the shift amount is the low 5 bits.
SHIFT_INSTRUCTIONS = {
    "slli": (0x13, 1, 0x00),
    "srli": (0x13, 5, 0x00),
    "srai": (0x13, 5, 0x20),
}
LOAD_INSTRUCTIONS = {
    "lb": (0x03, 0),
    "lh": (0x03, 1),
    "lw": (0x03, 2),
    "lbu": (0x03, 4),
    "lhu": (0x03, 5),
}
STORE_INSTRUCTIONS = {
    "sb": (0x23, 0),
    "sh": (0x23, 1),
    "sw": (0x23, 2),
}
BRANCH_INSTRUCTIONS = {
    "beq": (0x63, 0),
    "bne": (0x63, 1),
    "blt": (0x63, 4),
    "bge": (0x63, 5),
    "bltu": (0x63, 6),
    "bgeu": (0x63, 7),
}
U_INSTRUCTIONS = {"lui": 0x37, "auipc": 0x17}
CSR_INSTRUCTIONS = {
    "csrrw": 1,
    "csrrs": 2,
    "csrrc": 3,
    "csrrwi": 5,
    "csrrsi": 6,
    "csrrci": 7,
}
CSR_NAMES = {
    "fflags": 0x001,
    "frm": 0x002,
    "fcsr": 0x003,
    "cycle": 0xC00,
    "time": 0xC01,
    "instret": 0xC02,
    "cycleh": 0xC80,
    "timeh": 0xC81,
    "instreth": 0xC82,
    "sstatus": 0x100,
    "sie": 0x104,
    "stvec": 0x105,
    "scounteren": 0x106,
    "sscratch": 0x140,
    "sepc": 0x141,
    "scause": 0x142,
    "stval": 0x143,
    "sip": 0x144,
    "satp": 0x180,
    "mstatus": 0x300,
    "misa": 0x301,
    "medeleg": 0x302,
    "mideleg": 0x303,
    "mie": 0x304,
    "mtvec": 0x305,
    "mcounteren": 0x306,
    "mstatush": 0x310,
    "mcountinhibit": 0x320,
    "mscratch": 0x340,
    "mepc": 0x341,
    "mcause": 0x342,
    "mtval": 0x343,
    "mip": 0x344,
    "mvendorid": 0xF11,
    "marchid": 0xF12,
    "mimpid": 0xF13,
    "mhartid": 0xF14,
    "mconfigptr": 0xF15,
    "mcycle": 0xB00,
    "minstret": 0xB02,
    "mcycleh": 0xB80,
    "minstreth": 0xB82,
}

BRANCH_PSEUDO = {
    "beqz",
    "bnez",
    "blez",
    "bgez",
    "bltz",
    "bgtz",
    "bgt",
    "ble",
    "bgtu",
    "bleu",
}
CSR_PSEUDO = {"csrr", "csrw", "csrs", "csrc", "csrwi", "csrsi", "csrci"}
ALU_PSEUDO = {"nop", "ret", "mv", "not", "neg", "seqz", "snez", "sltz", "sgtz"}

ONE_WORD_MNEMONICS = (
    set(R_INSTRUCTIONS)
    | set(I_ARITH_INSTRUCTIONS)
    | set(SHIFT_INSTRUCTIONS)
    | set(LOAD_INSTRUCTIONS)
    | set(STORE_INSTRUCTIONS)
    | set(BRANCH_INSTRUCTIONS)
    | set(U_INSTRUCTIONS)
    | set(CSR_INSTRUCTIONS)
    | BRANCH_PSEUDO
    | CSR_PSEUDO
    | ALU_PSEUDO
    | {"jal", "jalr", "ecall", "ebreak", "fence", "fence.i", "j", "jr", "sgt", "zext.b"}
)
TWO_WORD_MNEMONICS = {"la", "call", "tail"}

DATA_DIRECTIVES = {
    ".byte": 1,
    ".half": 2,
    ".short": 2,
    ".hword": 2,
    ".2byte": 2,
    ".word": 4,
    ".long": 4,
    ".4byte": 4,
    ".dword": 8,
    ".quad": 8,
    ".8byte": 8,
}
STRING_DIRECTIVES = {".ascii": False, ".asciz": True, ".string": True}
IGNORED_DIRECTIVES = {
    ".globl",
    ".global",
    ".local",
    ".weak",
    ".type",
    ".size",
    ".file",
    ".ident",
    ".option",
    ".attribute",
    ".extern",
}

LABEL_PATTERN = re.compile(r"^([A-Za-z_.$][A-Za-z0-9_.$]*)\s*:")
EQUATE_PATTERN = re.compile(r"^([A-Za-z_.$][A-Za-z0-9_.$]*)(?:\s*,\s*|\s+)(.+)$")
MEMORY_PATTERN = re.compile(r"^(.*)\(\s*([^()]+)\s*\)\s*$")
EXPRESSION_TOKEN_PATTERN = re.compile(
    r"(?P<space>\s+)"
    r"|(?P<number>0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|[0-9][0-9_]*)"
    r"|(?P<char>'(?:\\.|[^'\\])*')"
    r"|(?P<name>[A-Za-z_.$][A-Za-z0-9_.$]*)"
    r"|(?P<op><<|>>|[-+*/%&|^~()])"
)


# ---------------------------------------------------------------------------
# Errors and expressions
# ---------------------------------------------------------------------------


class AssemblyError(Exception):
    """An error caused by invalid assembly source."""

    def __init__(self, message: str, line: int | None = None):
        super().__init__(message)
        self.message = message
        self.line = line

    def __str__(self) -> str:
        if self.line is None:
            return self.message
        return f"line {self.line}: {self.message}"


class UndefinedSymbolError(Exception):
    """Internal signal used while a symbol is not defined yet."""

    def __init__(self, name: str):
        super().__init__(name)
        self.name = name


def trunc_divide(left: int, right: int) -> int:
    """Integer division truncated toward zero, as in C."""
    quotient = abs(left) // abs(right)
    return -quotient if (left < 0) != (right < 0) else quotient


def tokenize_expression(text: str, line: int | None) -> list[tuple[str, str]]:
    """Split an expression into (kind, text) tokens."""
    tokens = []
    position = 0
    while position < len(text):
        match = EXPRESSION_TOKEN_PATTERN.match(text, position)
        if match is None:
            raise AssemblyError(f"invalid character in expression '{text}'", line)
        kind = match.lastgroup
        if kind != "space":
            tokens.append((kind, match.group(kind)))
        position = match.end()
    return tokens


class ExpressionParser:
    """Recursive-descent parser for integer constant expressions."""

    def __init__(
        self,
        tokens: list[tuple[str, str]],
        labels: dict[str, int],
        equates: dict[str, dict],
        line: int | None,
        strict: bool = True,
        resolving: set[str] | None = None,
    ):
        self.tokens = tokens
        self.position = 0
        self.labels = labels
        self.equates = equates
        self.line = line
        self.strict = strict
        self.resolving = set() if resolving is None else resolving

    def error(self, message: str) -> AssemblyError:
        return AssemblyError(message, self.line)

    def peek(self) -> tuple[str, str] | None:
        if self.position >= len(self.tokens):
            return None
        return self.tokens[self.position]

    def take(self) -> tuple[str, str]:
        token = self.peek()
        if token is None:
            raise self.error("unexpected end of expression")
        self.position += 1
        return token

    def accept_operator(self, operator: str) -> bool:
        token = self.peek()
        if token is not None and token[0] == "op" and token[1] == operator:
            self.position += 1
            return True
        return False

    def parse(self) -> int:
        if not self.tokens:
            raise self.error("empty expression")
        value = self.parse_bitor()
        token = self.peek()
        if token is not None:
            raise self.error(f"unexpected token '{token[1]}' in expression")
        return value

    def parse_bitor(self) -> int:
        value = self.parse_bitxor()
        while self.accept_operator("|"):
            value |= self.parse_bitxor()
        return value

    def parse_bitxor(self) -> int:
        value = self.parse_bitand()
        while self.accept_operator("^"):
            value ^= self.parse_bitand()
        return value

    def parse_bitand(self) -> int:
        value = self.parse_shift()
        while self.accept_operator("&"):
            value &= self.parse_shift()
        return value

    def parse_shift(self) -> int:
        value = self.parse_additive()
        while True:
            token = self.peek()
            if token is None or token[0] != "op" or token[1] not in ("<<", ">>"):
                break
            self.position += 1
            count = self.parse_additive()
            if count < 0 or count > 127:
                raise self.error(f"shift count {count} out of range [0, 127]")
            value = value << count if token[1] == "<<" else value >> count
        return value

    def parse_additive(self) -> int:
        value = self.parse_multiplicative()
        while True:
            token = self.peek()
            if token is None or token[0] != "op" or token[1] not in ("+", "-"):
                break
            self.position += 1
            right = self.parse_multiplicative()
            value = value + right if token[1] == "+" else value - right
        return value

    def parse_multiplicative(self) -> int:
        value = self.parse_unary()
        while True:
            token = self.peek()
            if token is None or token[0] != "op" or token[1] not in ("*", "/", "%"):
                break
            self.position += 1
            right = self.parse_unary()
            if token[1] in ("/", "%") and right == 0:
                raise self.error("division by zero in expression")
            if token[1] == "*":
                value *= right
            elif token[1] == "/":
                value = trunc_divide(value, right)
            else:
                value -= trunc_divide(value, right) * right
        return value

    def parse_unary(self) -> int:
        if self.accept_operator("+"):
            return self.parse_unary()
        if self.accept_operator("-"):
            return -self.parse_unary()
        if self.accept_operator("~"):
            return ~self.parse_unary()
        return self.parse_primary()

    def parse_primary(self) -> int:
        kind, text = self.take()
        if kind == "number":
            return self.number_value(text)
        if kind == "char":
            return self.char_value(text)
        if kind == "name":
            return self.resolve_symbol(text)
        if kind == "op" and text == "(":
            value = self.parse_bitor()
            if not self.accept_operator(")"):
                raise self.error("missing ')' in expression")
            return value
        if kind == "op" and text == "%":
            token = self.peek()
            if (
                token is None
                or token[0] != "name"
                or token[1].lower() not in ("hi", "lo")
            ):
                raise self.error("'%' must be followed by hi(...) or lo(...)")
            function_name = self.take()[1].lower()
            if not self.accept_operator("("):
                raise self.error(f"expected '(' after %{function_name}")
            value = self.parse_bitor()
            if not self.accept_operator(")"):
                raise self.error(f"missing ')' after %{function_name}(...")
            if value < -(1 << 31) or value > 0xFFFFFFFF:
                raise self.error(
                    f"operand of %{function_name} {value} does not fit in 32 bits"
                )
            rounded = (value + 0x800) >> 12
            if function_name == "hi":
                return rounded & 0xFFFFF
            return value - (rounded << 12)
        raise self.error(f"unexpected token '{text}' in expression")

    def number_value(self, text: str) -> int:
        clean = text.replace("_", "")
        prefix = clean[:2].lower()
        try:
            if prefix == "0x":
                return int(clean[2:], 16)
            if prefix == "0b":
                return int(clean[2:], 2)
            if prefix == "0o":
                return int(clean[2:], 8)
            return int(clean, 10)
        except ValueError as error:
            raise self.error(f"invalid number '{text}'") from error

    def char_value(self, text: str) -> int:
        try:
            value = ast.literal_eval(text)
        except (ValueError, SyntaxError) as error:
            raise self.error(f"invalid character literal {text}") from error
        if not isinstance(value, str) or len(value) != 1:
            raise self.error(f"character literal {text} must contain one character")
        return ord(value)

    def resolve_symbol(self, name: str) -> int:
        if name in self.labels:
            return self.labels[name]
        if name in self.equates:
            if name in self.resolving:
                raise self.error(f"circular definition involving symbol '{name}'")
            definition = self.equates[name]
            self.resolving.add(name)
            try:
                return evaluate_expression(
                    definition["expr"],
                    self.labels,
                    self.equates,
                    definition["line"],
                    strict=self.strict,
                    resolving=self.resolving,
                )
            finally:
                self.resolving.discard(name)
        raise UndefinedSymbolError(name)


def evaluate_expression(
    expression: str,
    labels: dict[str, int] | None = None,
    equates: dict[str, dict] | None = None,
    line: int | None = None,
    strict: bool = True,
    resolving: set[str] | None = None,
) -> int:
    """Evaluate an integer expression using labels and .equ definitions."""
    tokens = tokenize_expression(expression, line)
    parser = ExpressionParser(
        tokens,
        labels or {},
        equates or {},
        line,
        strict=strict,
        resolving=resolving,
    )
    try:
        return parser.parse()
    except UndefinedSymbolError as error:
        if strict:
            raise AssemblyError(f"undefined symbol '{error.name}'", line) from error
        raise
    except RecursionError as error:
        raise AssemblyError("expression or symbol nesting is too deep", line) from error


# ---------------------------------------------------------------------------
# Source splitting and the first pass
# ---------------------------------------------------------------------------


def split_statements(line: str, line_no: int) -> list[str]:
    """Remove comments and split a source line at top-level semicolons."""
    statements = []
    current = []
    quote = None
    escaped = False
    position = 0
    while position < len(line):
        character = line[position]
        if quote is not None:
            current.append(character)
            if escaped:
                escaped = False
            elif character == "\\":
                escaped = True
            elif character == quote:
                quote = None
            position += 1
            continue
        if character in ("'", '"'):
            quote = character
            current.append(character)
            position += 1
            continue
        if character == "#" or (
            character == "/" and position + 1 < len(line) and line[position + 1] == "/"
        ):
            break
        if character == ";":
            statements.append("".join(current))
            current = []
            position += 1
            continue
        current.append(character)
        position += 1
    if quote is not None:
        raise AssemblyError("unterminated string or character literal", line_no)
    statements.append("".join(current))
    return [statement.strip() for statement in statements if statement.strip()]


def split_operands(text: str, line_no: int) -> list[str]:
    """Split comma-separated operands, ignoring commas in quotes/parentheses."""
    if not text.strip():
        return []
    operands = []
    current = []
    depth = 0
    quote = None
    escaped = False
    for character in text:
        if quote is not None:
            current.append(character)
            if escaped:
                escaped = False
            elif character == "\\":
                escaped = True
            elif character == quote:
                quote = None
            continue
        if character in ("'", '"'):
            quote = character
            current.append(character)
            continue
        if character == "(":
            depth += 1
            current.append(character)
            continue
        if character == ")":
            depth -= 1
            if depth < 0:
                raise AssemblyError("unmatched ')' in operands", line_no)
            current.append(character)
            continue
        if character == "," and depth == 0:
            operand = "".join(current).strip()
            if not operand:
                raise AssemblyError("empty operand", line_no)
            operands.append(operand)
            current = []
            continue
        current.append(character)
    if quote is not None:
        raise AssemblyError("unterminated string or character literal", line_no)
    if depth != 0:
        raise AssemblyError("unbalanced parentheses in operands", line_no)
    operand = "".join(current).strip()
    if not operand:
        raise AssemblyError("empty operand", line_no)
    operands.append(operand)
    return operands


def new_program() -> dict:
    """Create the empty intermediate representation of a program."""
    return {
        "sections": {
            name: {"items": [], "size": 0, "alignment": 1} for name in SECTION_ORDER
        },
        "labels": {},
        "equates": {},
    }


def to_signed_32(value: int, line_no: int, what: str) -> int:
    """Accept a signed or unsigned 32-bit value and return its signed value."""
    if value < -(1 << 31) or value > 0xFFFFFFFF:
        raise AssemblyError(f"{what} {value} does not fit in 32 bits", line_no)
    return value - (1 << 32) if value > 0x7FFFFFFF else value


def split_hi_lo(value: int) -> tuple[int, int]:
    """Split a 32-bit value into a LUI/AUIPC upper part and signed low part."""
    rounded = (value + 0x800) >> 12
    return rounded & 0xFFFFF, value - (rounded << 12)


def li_instruction_size(
    operands: list[str], line_no: int, equates: dict[str, dict]
) -> int:
    """Pick one or two words for li without depending on forward labels."""
    if len(operands) != 2:
        raise AssemblyError(f"'li' expects 2 operands, got {len(operands)}", line_no)
    try:
        value = evaluate_expression(operands[1], {}, equates, line_no, strict=False)
    except UndefinedSymbolError:
        return 2
    value = to_signed_32(value, line_no, "li immediate")
    return 1 if (-2048 <= value <= 2047 or (value & 0xFFF) == 0) else 2


def instruction_size(
    mnemonic: str, operands: list[str], line_no: int, equates: dict[str, dict]
) -> int:
    """Return the number of 32-bit words used by an instruction."""
    if mnemonic == "li":
        return li_instruction_size(operands, line_no, equates)
    if mnemonic in ONE_WORD_MNEMONICS:
        return 1
    if mnemonic in TWO_WORD_MNEMONICS:
        return 2
    raise AssemblyError(f"unknown instruction '{mnemonic}'", line_no)


def define_label(program: dict, section_name: str, name: str, line_no: int) -> None:
    """Bind a label to the current offset in the current section."""
    if name in program["labels"] or name in program["equates"]:
        raise AssemblyError(f"symbol '{name}' is already defined", line_no)
    program["labels"][name] = {
        "section": section_name,
        "offset": program["sections"][section_name]["size"],
        "line": line_no,
    }


def evaluate_layout_expression(
    text: str,
    equates: dict[str, dict],
    line_no: int,
    purpose: str,
) -> int:
    """Evaluate a layout argument; only constants and known .equ symbols work."""
    try:
        return evaluate_expression(text, {}, equates, line_no, strict=False)
    except UndefinedSymbolError as error:
        raise AssemblyError(
            f"{purpose} must be a constant known at this point; undefined symbol '{error.name}'",
            line_no,
        ) from error


def evaluate_fill_byte(text: str, equates: dict[str, dict], line_no: int) -> int:
    """Evaluate an optional padding byte in the range [-128, 255]."""
    value = evaluate_layout_expression(text, equates, line_no, "fill byte")
    if not -128 <= value <= 255:
        raise AssemblyError(f"fill byte {value} out of range [-128, 255]", line_no)
    return value & 0xFF


def parse_section_directive(arg_text: str, line_no: int) -> str:
    """Return the canonical section name from a .section directive."""
    if not arg_text.strip():
        raise AssemblyError("'.section' expects a section name", line_no)
    first = re.split(r"[\s,]+", arg_text.strip())[0]
    name = first.strip("\"'").lower()
    if name not in SECTION_ORDER:
        raise AssemblyError(f"unsupported section '{name}'", line_no)
    return name


def parse_equate(program: dict, directive: str, arg_text: str, line_no: int) -> None:
    """Store a .equ/.set name and its expression for later evaluation."""
    match = EQUATE_PATTERN.match(arg_text.strip())
    if match is None:
        raise AssemblyError(
            f"'{directive}' expects a symbol and an expression", line_no
        )
    name = match.group(1)
    expression = match.group(2).strip()
    if name in program["labels"] or name in program["equates"]:
        raise AssemblyError(f"symbol '{name}' is already defined", line_no)
    program["equates"][name] = {"expr": expression, "line": line_no}


def parse_align(state: dict, directive: str, arg_text: str, line_no: int) -> None:
    """Record padding and alignment requirements for .align/.p2align/.balign."""
    program = state["program"]
    operands = split_operands(arg_text, line_no)
    if len(operands) not in (1, 2):
        raise AssemblyError(
            f"'{directive}' expects 1 or 2 operands, got {len(operands)}", line_no
        )
    first = evaluate_layout_expression(
        operands[0], program["equates"], line_no, f"'{directive}' argument"
    )
    fill = (
        evaluate_fill_byte(operands[1], program["equates"], line_no)
        if len(operands) == 2
        else 0
    )
    if state["section"] == ".bss" and fill != 0:
        raise AssemblyError(
            "'.bss' alignment padding must be filled with zero", line_no
        )
    if directive in (".align", ".p2align"):
        if first < 0 or first > 12:
            raise AssemblyError(
                f"'{directive}' power {first} out of range [0, 12]", line_no
            )
        alignment = 1 << first
    else:
        if first < 1 or first > 4096 or (first & (first - 1)) != 0:
            raise AssemblyError(
                f"'.balign' alignment {first} must be a power of two in [1, 4096]",
                line_no,
            )
        alignment = first
    section = program["sections"][state["section"]]
    section["alignment"] = max(section["alignment"], alignment)
    padding = (-section["size"]) % alignment
    if padding:
        section["items"].append(
            {
                "kind": "fill",
                "offset": section["size"],
                "size": padding,
                "fill": fill,
                "line": line_no,
            }
        )
        section["size"] += padding


def parse_space(state: dict, directive: str, arg_text: str, line_no: int) -> None:
    """Record space reserved by .space/.zero/.skip."""
    program = state["program"]
    operands = split_operands(arg_text, line_no)
    if len(operands) not in (1, 2):
        raise AssemblyError(
            f"'{directive}' expects 1 or 2 operands, got {len(operands)}", line_no
        )
    count = evaluate_layout_expression(
        operands[0], program["equates"], line_no, f"'{directive}' size"
    )
    if count < 0:
        raise AssemblyError(f"'{directive}' size {count} must not be negative", line_no)
    if count > MAX_IMAGE_SIZE:
        raise AssemblyError(f"'{directive}' size {count} is too large", line_no)
    fill = (
        evaluate_fill_byte(operands[1], program["equates"], line_no)
        if len(operands) == 2
        else 0
    )
    if state["section"] == ".bss" and fill != 0:
        raise AssemblyError("'.bss' space must be filled with zero", line_no)
    section = program["sections"][state["section"]]
    if count:
        section["items"].append(
            {
                "kind": "fill",
                "offset": section["size"],
                "size": count,
                "fill": fill,
                "line": line_no,
            }
        )
        section["size"] += count


def parse_data(state: dict, directive: str, arg_text: str, line_no: int) -> None:
    """Record data values emitted by .byte/.half/.word/.dword and aliases."""
    program = state["program"]
    if state["section"] == ".bss":
        raise AssemblyError(f"'{directive}' is not allowed in .bss", line_no)
    operands = split_operands(arg_text, line_no)
    if not operands:
        raise AssemblyError(f"'{directive}' expects at least one value", line_no)
    unit = DATA_DIRECTIVES[directive]
    section = program["sections"][state["section"]]
    size = unit * len(operands)
    section["items"].append(
        {
            "kind": "data",
            "unit": unit,
            "args": operands,
            "offset": section["size"],
            "size": size,
            "line": line_no,
        }
    )
    section["size"] += size


def decode_string_literal(text: str, line_no: int) -> bytes:
    """Decode one quoted string literal into UTF-8 bytes."""
    stripped = text.strip()
    if len(stripped) < 2 or stripped[0] not in ("'", '"'):
        raise AssemblyError(f"expected a quoted string, got '{stripped}'", line_no)
    try:
        value = ast.literal_eval(stripped)
    except (ValueError, SyntaxError) as error:
        raise AssemblyError(f"invalid string literal {stripped}", line_no) from error
    if not isinstance(value, str):
        raise AssemblyError(f"expected a quoted string, got '{stripped}'", line_no)
    return value.encode("utf-8")


def parse_string(state: dict, directive: str, arg_text: str, line_no: int) -> None:
    """Record bytes emitted by .ascii/.asciz/.string."""
    program = state["program"]
    if state["section"] == ".bss":
        raise AssemblyError(f"'{directive}' is not allowed in .bss", line_no)
    operands = split_operands(arg_text, line_no)
    if not operands:
        raise AssemblyError(f"'{directive}' expects at least one string", line_no)
    add_zero = STRING_DIRECTIVES[directive]
    chunks = []
    for operand in operands:
        chunks.append(decode_string_literal(operand, line_no))
        if add_zero:
            chunks.append(b"\x00")
    data = b"".join(chunks)
    section = program["sections"][state["section"]]
    section["items"].append(
        {
            "kind": "bytes",
            "data": data,
            "offset": section["size"],
            "size": len(data),
            "line": line_no,
        }
    )
    section["size"] += len(data)


def parse_directive(state: dict, text: str, line_no: int) -> None:
    """Dispatch one directive line."""
    parts = text.split(None, 1)
    directive = parts[0].lower()
    arg_text = parts[1].strip() if len(parts) > 1 else ""
    program = state["program"]
    if directive in SECTION_ORDER:
        if arg_text:
            raise AssemblyError(f"'{directive}' does not take arguments", line_no)
        state["section"] = directive
        return
    if directive == ".section":
        state["section"] = parse_section_directive(arg_text, line_no)
        return
    if directive in (".equ", ".set"):
        parse_equate(program, directive, arg_text, line_no)
        return
    if directive in IGNORED_DIRECTIVES:
        return
    if directive in (".align", ".p2align", ".balign"):
        parse_align(state, directive, arg_text, line_no)
        return
    if directive in (".space", ".zero", ".skip"):
        parse_space(state, directive, arg_text, line_no)
        return
    if directive in DATA_DIRECTIVES:
        parse_data(state, directive, arg_text, line_no)
        return
    if directive in STRING_DIRECTIVES:
        parse_string(state, directive, arg_text, line_no)
        return
    raise AssemblyError(f"unknown directive '{directive}'", line_no)


def instruction_operands(mnemonic: str, text: str, line_no: int) -> list[str]:
    """Accept OJ whitespace syntax without splitting the final expression."""
    operands = split_operands(text, line_no)
    if len(operands) != 1 or mnemonic in ("j", "jr", "call", "tail"):
        return operands

    # Keep the final offset, quoted literal or label expression intact.
    if mnemonic == "jal":
        if text.split(None, 1)[0].lower() not in REGISTERS:
            return operands
    if mnemonic == "jalr":
        pair = text.split(None, 1)
        if len(pair) == 2 and pair[1].split(None, 1)[0].lower() in REGISTERS:
            return text.split(None, 2)
        return pair
    three = (
        mnemonic in R_INSTRUCTIONS
        or mnemonic in I_ARITH_INSTRUCTIONS
        or mnemonic in SHIFT_INSTRUCTIONS
        or mnemonic in BRANCH_INSTRUCTIONS
        or mnemonic in CSR_INSTRUCTIONS
        or mnemonic in ("bgt", "ble", "bgtu", "bleu", "sgt")
    )
    return text.split(None, 2 if three else 1)


def parse_instruction(state: dict, text: str, line_no: int) -> None:
    """Record one instruction and its word size in the first pass."""
    program = state["program"]
    parts = text.split(None, 1)
    mnemonic = parts[0].lower()
    if state["section"] == ".bss":
        raise AssemblyError(f"instruction '{mnemonic}' is not allowed in .bss", line_no)
    operand_text = parts[1].strip() if len(parts) > 1 else ""
    operands = instruction_operands(mnemonic, operand_text, line_no)
    words = instruction_size(mnemonic, operands, line_no, program["equates"])
    section = program["sections"][state["section"]]
    section["items"].append(
        {
            "kind": "instruction",
            "mnemonic": mnemonic,
            "operands": operands,
            "offset": section["size"],
            "words": words,
            "size": words * 4,
            "line": line_no,
        }
    )
    section["size"] += words * 4


def parse_statement(state: dict, statement: str, line_no: int) -> None:
    """Strip labels, then record an instruction or directive."""
    program = state["program"]
    rest = statement.strip()
    while True:
        match = LABEL_PATTERN.match(rest)
        if match is None:
            break
        define_label(program, state["section"], match.group(1), line_no)
        rest = rest[match.end() :].strip()
    if not rest:
        return
    if rest.startswith("."):
        parse_directive(state, rest, line_no)
    else:
        parse_instruction(state, rest, line_no)


def parse_program(source: str) -> dict:
    """Run the first pass over the complete source text."""
    program = new_program()
    state = {"program": program, "section": ".text"}
    for line_no, raw_line in enumerate(source.splitlines(), 1):
        for statement in split_statements(raw_line, line_no):
            parse_statement(state, statement, line_no)
    return program


def layout_program(program: dict) -> dict:
    """Place sections by alignment and assign absolute addresses to labels."""
    bases = {}
    cursor = 0
    for name in SECTION_ORDER:
        section = program["sections"][name]
        size = section["size"]
        alignment = section["alignment"]
        if size:
            alignment = max(SECTION_ALIGNMENT, alignment)
        # An empty section with an explicit alignment still occupies that
        # boundary; a default empty section leaves the image end unchanged.
        cursor = (cursor + alignment - 1) & ~(alignment - 1)
        bases[name] = cursor
        if size:
            cursor += size
        if cursor > MAX_IMAGE_SIZE:
            raise AssemblyError("program image is larger than 256 MiB")
    labels = {}
    for name, info in program["labels"].items():
        labels[name] = bases[info["section"]] + info["offset"]
    return {"bases": bases, "image_size": cursor, "labels": labels}


# ---------------------------------------------------------------------------
# Instruction encoding
# ---------------------------------------------------------------------------


def encode_r(opcode: int, funct3: int, funct7: int, rd: int, rs1: int, rs2: int) -> int:
    """Encode an R-type instruction."""
    return (
        ((funct7 & 0x7F) << 25)
        | (rs2 << 20)
        | (rs1 << 15)
        | ((funct3 & 0x7) << 12)
        | (rd << 7)
        | opcode
    )


def encode_i(opcode: int, funct3: int, rd: int, rs1: int, imm: int) -> int:
    """Encode an I-type instruction (the immediate is masked to 12 bits)."""
    return (
        ((imm & 0xFFF) << 20)
        | (rs1 << 15)
        | ((funct3 & 0x7) << 12)
        | (rd << 7)
        | opcode
    )


def encode_s(opcode: int, funct3: int, rs1: int, rs2: int, imm: int) -> int:
    """Encode an S-type instruction."""
    value = imm & 0xFFF
    return (
        ((value >> 5) << 25)
        | (rs2 << 20)
        | (rs1 << 15)
        | ((funct3 & 0x7) << 12)
        | ((value & 0x1F) << 7)
        | opcode
    )


def encode_b(opcode: int, funct3: int, rs1: int, rs2: int, offset: int) -> int:
    """Encode a B-type instruction."""
    value = offset & 0x1FFF
    return (
        (((value >> 12) & 1) << 31)
        | (((value >> 5) & 0x3F) << 25)
        | (rs2 << 20)
        | (rs1 << 15)
        | ((funct3 & 0x7) << 12)
        | (((value >> 1) & 0xF) << 8)
        | (((value >> 11) & 1) << 7)
        | opcode
    )


def encode_u(opcode: int, rd: int, imm20: int) -> int:
    """Encode a U-type instruction."""
    return ((imm20 & 0xFFFFF) << 12) | (rd << 7) | opcode


def encode_j(opcode: int, rd: int, offset: int) -> int:
    """Encode a J-type instruction."""
    value = offset & 0x1FFFFF
    return (
        (((value >> 20) & 1) << 31)
        | (((value >> 1) & 0x3FF) << 21)
        | (((value >> 11) & 1) << 20)
        | (((value >> 12) & 0xFF) << 12)
        | (rd << 7)
        | opcode
    )


def parse_register(text: str, line_no: int) -> int:
    """Resolve an x-register or ABI register name."""
    name = text.strip().lower()
    if name not in REGISTERS:
        raise AssemblyError(f"invalid register '{text.strip()}'", line_no)
    return REGISTERS[name]


def parse_memory_operand(text: str, line_no: int) -> tuple[int, str]:
    """Split offset(base) into a register number and an expression string."""
    match = MEMORY_PATTERN.match(text.strip())
    if match is None:
        raise AssemblyError(f"expected offset(register), got '{text.strip()}'", line_no)
    base = parse_register(match.group(2), line_no)
    offset_text = match.group(1).strip() or "0"
    return base, offset_text


def require_operands(
    mnemonic: str, operands: list[str], count: int, line_no: int
) -> None:
    """Raise a consistent error when an instruction has the wrong arity."""
    if len(operands) != count:
        raise AssemblyError(
            f"'{mnemonic}' expects {count} operand(s), got {len(operands)}", line_no
        )


def check_signed_12(value: int, line_no: int, what: str) -> None:
    """Check the signed 12-bit range used by I/S/B immediates."""
    if not -2048 <= value <= 2047:
        raise AssemblyError(f"{what} {value} out of range [-2048, 2047]", line_no)


def check_signed_32(value: int, line_no: int, what: str) -> int:
    """Check a PC-relative offset in [-2^31, 2^31 - 1]."""
    if not -(1 << 31) <= value <= (1 << 31) - 1:
        raise AssemblyError(f"{what} offset {value} does not fit in 32 bits", line_no)
    return value


def parse_csr(
    text: str, labels: dict[str, int], equates: dict[str, dict], line_no: int
) -> int:
    """Resolve a CSR number or a common CSR name."""
    name = text.strip()
    if name.lower() in CSR_NAMES:
        return CSR_NAMES[name.lower()]
    value = evaluate_expression(name, labels, equates, line_no)
    if not 0 <= value <= 0xFFF:
        raise AssemblyError(f"CSR number {value} out of range [0, 4095]", line_no)
    return value


def encode_branch(
    funct3: int, rs1: int, rs2: int, target: int, pc: int, line_no: int
) -> int:
    """Validate a PC-relative branch and encode it."""
    offset = target - pc
    if offset % 4 != 0:
        raise AssemblyError(
            f"branch target offset {offset} is not 4-byte aligned", line_no
        )
    if not -4096 <= offset <= 4094:
        raise AssemblyError(f"branch target out of range (offset {offset})", line_no)
    return encode_b(0x63, funct3, rs1, rs2, offset)


def encode_jump(rd: int, target: int, pc: int, line_no: int, what: str) -> int:
    """Validate a PC-relative jump and encode it."""
    offset = target - pc
    if offset % 4 != 0:
        raise AssemblyError(
            f"{what} target offset {offset} is not 4-byte aligned", line_no
        )
    if not -1048576 <= offset <= 1048574:
        raise AssemblyError(f"{what} target out of range (offset {offset})", line_no)
    return encode_j(0x6F, rd, offset)


def parse_fence_field(text: str, line_no: int) -> int:
    """Turn a fence set such as 'rw' into its 4-bit predecessor/successor mask."""
    field = text.strip().lower()
    if not field:
        raise AssemblyError("fence set must not be empty", line_no)
    bits = {"i": 8, "o": 4, "r": 2, "w": 1}
    value = 0
    for character in field:
        if character not in bits:
            raise AssemblyError(f"invalid fence set '{text.strip()}'", line_no)
        value |= bits[character]
    return value


def encode_pseudo(
    item: dict,
    pc: int,
    labels: dict[str, int],
    equates: dict[str, dict],
) -> list[int] | None:
    """Encode pseudoinstructions; return None when the mnemonic is not a pseudo."""
    mnemonic = item["mnemonic"]
    operands = item["operands"]
    line_no = item["line"]

    if mnemonic == "li":
        require_operands(mnemonic, operands, 2, line_no)
        rd = parse_register(operands[0], line_no)
        raw_value = evaluate_expression(operands[1], labels, equates, line_no)
        value = to_signed_32(raw_value, line_no, "li immediate")
        if item["words"] == 1:
            if -2048 <= value <= 2047:
                return [encode_i(0x13, 0, rd, 0, value)]
            if (value & 0xFFF) == 0:
                return [encode_u(0x37, rd, value >> 12)]
            raise AssemblyError(
                f"li immediate {raw_value} cannot be encoded in one word", line_no
            )
        hi20, lo12 = split_hi_lo(value)
        return [encode_u(0x37, rd, hi20), encode_i(0x13, 0, rd, rd, lo12)]

    if mnemonic == "la":
        require_operands(mnemonic, operands, 2, line_no)
        rd = parse_register(operands[0], line_no)
        target = evaluate_expression(operands[1], labels, equates, line_no)
        hi20, lo12 = split_hi_lo(check_signed_32(target - pc, line_no, "'la'"))
        return [encode_u(0x17, rd, hi20), encode_i(0x13, 0, rd, rd, lo12)]

    if mnemonic == "call":
        require_operands(mnemonic, operands, 1, line_no)
        target = evaluate_expression(operands[0], labels, equates, line_no)
        offset = target - pc
        if offset % 4 != 0:
            raise AssemblyError(
                f"'call' target offset {offset} is not 4-byte aligned", line_no
            )
        hi20, lo12 = split_hi_lo(check_signed_32(offset, line_no, "'call'"))
        return [encode_u(0x17, 1, hi20), encode_i(0x67, 0, 1, 1, lo12)]

    if mnemonic == "tail":
        require_operands(mnemonic, operands, 1, line_no)
        target = evaluate_expression(operands[0], labels, equates, line_no)
        offset = target - pc
        if offset % 4 != 0:
            raise AssemblyError(
                f"'tail' target offset {offset} is not 4-byte aligned", line_no
            )
        hi20, lo12 = split_hi_lo(check_signed_32(offset, line_no, "'tail'"))
        return [encode_u(0x17, 6, hi20), encode_i(0x67, 0, 0, 6, lo12)]

    if mnemonic in BRANCH_PSEUDO:
        if mnemonic in ("beqz", "bnez"):
            require_operands(mnemonic, operands, 2, line_no)
            rs1 = parse_register(operands[0], line_no)
            target = evaluate_expression(operands[1], labels, equates, line_no)
            funct3 = 0 if mnemonic == "beqz" else 1
            return [encode_branch(funct3, rs1, 0, target, pc, line_no)]
        if mnemonic in ("blez", "bgez", "bltz", "bgtz"):
            require_operands(mnemonic, operands, 2, line_no)
            rs = parse_register(operands[0], line_no)
            target = evaluate_expression(operands[1], labels, equates, line_no)
            if mnemonic == "blez":
                funct3, rs1, rs2 = 5, 0, rs
            elif mnemonic == "bgez":
                funct3, rs1, rs2 = 5, rs, 0
            elif mnemonic == "bltz":
                funct3, rs1, rs2 = 4, rs, 0
            else:
                funct3, rs1, rs2 = 4, 0, rs
            return [encode_branch(funct3, rs1, rs2, target, pc, line_no)]
        require_operands(mnemonic, operands, 3, line_no)
        left = parse_register(operands[0], line_no)
        right = parse_register(operands[1], line_no)
        target = evaluate_expression(operands[2], labels, equates, line_no)
        funct3 = {"bgt": 4, "ble": 5, "bgtu": 6, "bleu": 7}[mnemonic]
        return [encode_branch(funct3, right, left, target, pc, line_no)]

    if mnemonic == "j":
        require_operands(mnemonic, operands, 1, line_no)
        target = evaluate_expression(operands[0], labels, equates, line_no)
        return [encode_jump(0, target, pc, line_no, "j")]

    if mnemonic == "jr":
        require_operands(mnemonic, operands, 1, line_no)
        rs1 = parse_register(operands[0], line_no)
        return [encode_i(0x67, 0, 0, rs1, 0)]

    if mnemonic == "sgt":
        require_operands(mnemonic, operands, 3, line_no)
        rd = parse_register(operands[0], line_no)
        left = parse_register(operands[1], line_no)
        right = parse_register(operands[2], line_no)
        return [encode_r(0x33, 2, 0x00, rd, right, left)]

    if mnemonic == "zext.b":
        require_operands(mnemonic, operands, 2, line_no)
        rd = parse_register(operands[0], line_no)
        rs = parse_register(operands[1], line_no)
        return [encode_i(0x13, 7, rd, rs, 0xFF)]

    if mnemonic in ALU_PSEUDO:
        if mnemonic in ("nop", "ret"):
            require_operands(mnemonic, operands, 0, line_no)
            return [0x00000013] if mnemonic == "nop" else [0x00008067]
        require_operands(mnemonic, operands, 2, line_no)
        rd = parse_register(operands[0], line_no)
        rs = parse_register(operands[1], line_no)
        if mnemonic == "mv":
            return [encode_i(0x13, 0, rd, rs, 0)]
        if mnemonic == "not":
            return [encode_i(0x13, 4, rd, rs, -1)]
        if mnemonic == "neg":
            return [encode_r(0x33, 0, 0x20, rd, 0, rs)]
        if mnemonic == "seqz":
            return [encode_i(0x13, 3, rd, rs, 1)]
        if mnemonic == "snez":
            return [encode_r(0x33, 3, 0x00, rd, 0, rs)]
        if mnemonic == "sltz":
            return [encode_r(0x33, 2, 0x00, rd, rs, 0)]
        return [encode_r(0x33, 2, 0x00, rd, 0, rs)]

    if mnemonic in CSR_PSEUDO:
        if mnemonic == "csrr":
            require_operands(mnemonic, operands, 2, line_no)
            rd = parse_register(operands[0], line_no)
            csr = parse_csr(operands[1], labels, equates, line_no)
            return [encode_i(0x73, 2, rd, 0, csr)]
        if mnemonic in ("csrw", "csrs", "csrc"):
            require_operands(mnemonic, operands, 2, line_no)
            csr = parse_csr(operands[0], labels, equates, line_no)
            rs1 = parse_register(operands[1], line_no)
            funct3 = {"csrw": 1, "csrs": 2, "csrc": 3}[mnemonic]
            return [encode_i(0x73, funct3, 0, rs1, csr)]
        require_operands(mnemonic, operands, 2, line_no)
        csr = parse_csr(operands[0], labels, equates, line_no)
        uimm = evaluate_expression(operands[1], labels, equates, line_no)
        if not 0 <= uimm <= 31:
            raise AssemblyError(f"CSR immediate {uimm} out of range [0, 31]", line_no)
        funct3 = {"csrwi": 5, "csrsi": 6, "csrci": 7}[mnemonic]
        return [encode_i(0x73, funct3, 0, uimm, csr)]

    return None


def encode_instruction(
    item: dict, pc: int, labels: dict[str, int], equates: dict[str, dict]
) -> list[int]:
    """Encode one instruction item into one or two 32-bit words."""
    mnemonic = item["mnemonic"]
    operands = item["operands"]
    line_no = item["line"]

    if mnemonic in R_INSTRUCTIONS:
        require_operands(mnemonic, operands, 3, line_no)
        rd = parse_register(operands[0], line_no)
        rs1 = parse_register(operands[1], line_no)
        rs2 = parse_register(operands[2], line_no)
        opcode, funct3, funct7 = R_INSTRUCTIONS[mnemonic]
        return [encode_r(opcode, funct3, funct7, rd, rs1, rs2)]

    if mnemonic in I_ARITH_INSTRUCTIONS:
        require_operands(mnemonic, operands, 3, line_no)
        rd = parse_register(operands[0], line_no)
        rs1 = parse_register(operands[1], line_no)
        immediate = evaluate_expression(operands[2], labels, equates, line_no)
        check_signed_12(immediate, line_no, f"'{mnemonic}' immediate")
        opcode, funct3 = I_ARITH_INSTRUCTIONS[mnemonic]
        return [encode_i(opcode, funct3, rd, rs1, immediate)]

    if mnemonic in SHIFT_INSTRUCTIONS:
        require_operands(mnemonic, operands, 3, line_no)
        rd = parse_register(operands[0], line_no)
        rs1 = parse_register(operands[1], line_no)
        shift = evaluate_expression(operands[2], labels, equates, line_no)
        if not 0 <= shift <= 31:
            raise AssemblyError(f"shift amount {shift} out of range [0, 31]", line_no)
        opcode, funct3, funct7 = SHIFT_INSTRUCTIONS[mnemonic]
        return [encode_i(opcode, funct3, rd, rs1, (funct7 << 5) | shift)]

    if mnemonic in LOAD_INSTRUCTIONS:
        require_operands(mnemonic, operands, 2, line_no)
        rd = parse_register(operands[0], line_no)
        base, offset_text = parse_memory_operand(operands[1], line_no)
        offset = evaluate_expression(offset_text, labels, equates, line_no)
        check_signed_12(offset, line_no, f"'{mnemonic}' offset")
        opcode, funct3 = LOAD_INSTRUCTIONS[mnemonic]
        return [encode_i(opcode, funct3, rd, base, offset)]

    if mnemonic in STORE_INSTRUCTIONS:
        require_operands(mnemonic, operands, 2, line_no)
        rs2 = parse_register(operands[0], line_no)
        base, offset_text = parse_memory_operand(operands[1], line_no)
        offset = evaluate_expression(offset_text, labels, equates, line_no)
        check_signed_12(offset, line_no, f"'{mnemonic}' offset")
        opcode, funct3 = STORE_INSTRUCTIONS[mnemonic]
        return [encode_s(opcode, funct3, base, rs2, offset)]

    if mnemonic in BRANCH_INSTRUCTIONS:
        require_operands(mnemonic, operands, 3, line_no)
        rs1 = parse_register(operands[0], line_no)
        rs2 = parse_register(operands[1], line_no)
        target = evaluate_expression(operands[2], labels, equates, line_no)
        return [
            encode_branch(
                BRANCH_INSTRUCTIONS[mnemonic][1], rs1, rs2, target, pc, line_no
            )
        ]

    if mnemonic in U_INSTRUCTIONS:
        require_operands(mnemonic, operands, 2, line_no)
        rd = parse_register(operands[0], line_no)
        immediate = evaluate_expression(operands[1], labels, equates, line_no)
        if not -(1 << 19) <= immediate <= (1 << 20) - 1:
            raise AssemblyError(
                f"'{mnemonic}' immediate {immediate} out of 20-bit range", line_no
            )
        return [encode_u(U_INSTRUCTIONS[mnemonic], rd, immediate)]

    if mnemonic == "jal":
        if len(operands) == 1:
            rd = 1
            target_text = operands[0]
        elif len(operands) == 2:
            rd = parse_register(operands[0], line_no)
            target_text = operands[1]
        else:
            raise AssemblyError(
                f"'jal' expects 1 or 2 operands, got {len(operands)}", line_no
            )
        target = evaluate_expression(target_text, labels, equates, line_no)
        return [encode_jump(rd, target, pc, line_no, "jal")]

    if mnemonic == "jalr":
        if len(operands) == 1:
            rd = 1
            rs1 = parse_register(operands[0], line_no)
            immediate = 0
        elif len(operands) == 2:
            rd = parse_register(operands[0], line_no)
            if "(" in operands[1]:
                rs1, offset_text = parse_memory_operand(operands[1], line_no)
                immediate = evaluate_expression(offset_text, labels, equates, line_no)
            else:
                rs1 = parse_register(operands[1], line_no)
                immediate = 0
        elif len(operands) == 3:
            rd = parse_register(operands[0], line_no)
            rs1 = parse_register(operands[1], line_no)
            immediate = evaluate_expression(operands[2], labels, equates, line_no)
        else:
            raise AssemblyError(
                f"'jalr' expects 1 to 3 operands, got {len(operands)}", line_no
            )
        check_signed_12(immediate, line_no, "jalr offset")
        return [encode_i(0x67, 0, rd, rs1, immediate)]

    if mnemonic in ("ecall", "ebreak"):
        require_operands(mnemonic, operands, 0, line_no)
        return [0x00000073] if mnemonic == "ecall" else [0x00100073]

    if mnemonic == "fence":
        if len(operands) == 0:
            return [0x0FF0000F]
        if len(operands) != 2:
            raise AssemblyError(
                f"'fence' expects 0 or 2 operands, got {len(operands)}", line_no
            )
        predecessor = parse_fence_field(operands[0], line_no)
        successor = parse_fence_field(operands[1], line_no)
        return [(predecessor << 24) | (successor << 20) | 0x0000000F]

    if mnemonic == "fence.i":
        require_operands(mnemonic, operands, 0, line_no)
        return [0x0000100F]

    if mnemonic in CSR_INSTRUCTIONS:
        require_operands(mnemonic, operands, 3, line_no)
        rd = parse_register(operands[0], line_no)
        csr = parse_csr(operands[1], labels, equates, line_no)
        if mnemonic in ("csrrwi", "csrrsi", "csrrci"):
            source = evaluate_expression(operands[2], labels, equates, line_no)
            if not 0 <= source <= 31:
                raise AssemblyError(
                    f"CSR immediate {source} out of range [0, 31]", line_no
                )
        else:
            source = parse_register(operands[2], line_no)
        return [encode_i(0x73, CSR_INSTRUCTIONS[mnemonic], rd, source, csr)]

    words = encode_pseudo(item, pc, labels, equates)
    if words is not None:
        return words
    raise AssemblyError(f"unknown instruction '{mnemonic}'", line_no)


def encode_data_item(
    item: dict, labels: dict[str, int], equates: dict[str, dict]
) -> bytes:
    """Evaluate .byte/.half/.word/.dword operands and pack them little-endian."""
    unit = item["unit"]
    bits = unit * 8
    low = -(1 << (bits - 1))
    high = (1 << bits) - 1
    data = bytearray()
    for expression in item["args"]:
        value = evaluate_expression(expression, labels, equates, item["line"])
        if not low <= value <= high:
            raise AssemblyError(
                f"{unit}-byte data value {value} out of range [{low}, {high}]",
                item["line"],
            )
        data.extend((value & ((1 << bits) - 1)).to_bytes(unit, "little"))
    return bytes(data)


def encode_program(program: dict, layout: dict) -> bytes:
    """Encode every item and write it into the flat image."""
    image = bytearray(layout["image_size"])
    for section_name in SECTION_ORDER:
        base = layout["bases"][section_name]
        for item in program["sections"][section_name]["items"]:
            address = base + item["offset"]
            kind = item["kind"]
            if kind == "instruction":
                if address % 4 != 0:
                    raise AssemblyError(
                        f"instruction at 0x{address:08x} is not 4-byte aligned",
                        item["line"],
                    )
                words = encode_instruction(
                    item, address, layout["labels"], program["equates"]
                )
                data = b"".join(word.to_bytes(4, "little") for word in words)
            elif kind == "data":
                data = encode_data_item(item, layout["labels"], program["equates"])
            elif kind == "bytes":
                data = item["data"]
            elif kind == "fill":
                data = bytes([item["fill"]]) * item["size"]
            else:
                raise AssemblyError(
                    f"internal error: unknown item kind '{kind}'", item.get("line")
                )
            if len(data) != item["size"]:
                raise AssemblyError(
                    "internal error: item size mismatch", item.get("line")
                )
            image[address : address + len(data)] = data
    return bytes(image)


def assemble(source: str) -> dict:
    """Assemble source text into a flat image, symbol table and section map."""
    source = source.removeprefix("\ufeff")
    program = parse_program(source)
    layout = layout_program(program)
    image = encode_program(program, layout)
    symbols = dict(layout["labels"])
    for name, definition in program["equates"].items():
        symbols[name] = evaluate_expression(
            definition["expr"],
            layout["labels"],
            program["equates"],
            definition["line"],
        )
    sections = {
        name: {"base": layout["bases"][name], "size": program["sections"][name]["size"]}
        for name in SECTION_ORDER
    }
    return {"image": image, "symbols": symbols, "sections": sections}


# ---------------------------------------------------------------------------
# Output formats and command line interface
# ---------------------------------------------------------------------------


def image_to_words(image: bytes) -> list[int]:
    """Pad an image to a whole number of words and return little-endian words."""
    if len(image) % 4:
        image = image + bytes(4 - len(image) % 4)
    return [int.from_bytes(image[i : i + 4], "little") for i in range(0, len(image), 4)]


def format_hex(image: bytes) -> str:
    """Format words as one 8-digit hexadecimal number per line."""
    return "".join(f"{word:08x}\n" for word in image_to_words(image))


def format_logisim(image: bytes) -> str:
    """Format words as a Logisim v3.0 'words addressed' image."""
    words = image_to_words(image)
    lines = ["v3.0 hex words addressed"]
    for start in range(0, len(words), 8):
        chunk = words[start : start + 8]
        lines.append(f"{start:05x}: " + " ".join(f"{word:08x}" for word in chunk))
    return "\n".join(lines) + "\n"


def format_output(image: bytes, output_format: str) -> bytes | str:
    """Render an assembled image in the requested output format."""
    if output_format == "hex":
        return format_hex(image)
    if output_format == "logisim":
        return format_logisim(image)
    return image


def read_source(path: str) -> tuple[str, str]:
    """Read assembly from a file, or from stdin when path is '-'."""
    if path == "-":
        return sys.stdin.read(), "<stdin>"
    with open(path, "r", encoding="utf-8-sig") as file:
        return file.read(), path


def write_output(data: bytes | str, path: str | None) -> None:
    """Write text or binary output to a file, or to stdout when path is None."""
    if isinstance(data, bytes):
        if path is None:
            sys.stdout.buffer.write(data)
        else:
            with open(path, "wb") as file:
                file.write(data)
        return
    if path is None:
        sys.stdout.write(data)
    else:
        with open(path, "w", encoding="utf-8", newline="\n") as file:
            file.write(data)


def build_argument_parser() -> argparse.ArgumentParser:
    """Create the command-line parser."""
    parser = argparse.ArgumentParser(
        description="Assemble RV32IM assembly into a flat memory image."
    )
    parser.add_argument("input", help="assembly source file or '-' for stdin")
    parser.add_argument("output_path", nargs="?", help="output file or '-' for stdout")
    parser.add_argument("-o", "--output", help="alternative output file argument")
    parser.add_argument(
        "-f",
        "--format",
        choices=("hex", "logisim", "bin"),
        default="hex",
        help="output format: hex (default), logisim or bin",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    """Command-line entry point; return 0 on success and 1 on an error."""
    parser = build_argument_parser()
    args = parser.parse_args(argv)
    if args.output_path is not None and args.output is not None:
        parser.error("specify the output path only once")
    target = args.output_path if args.output_path is not None else args.output
    if target is None:
        parser.error("missing output file")
    try:
        source, source_name = read_source(args.input)
    except (OSError, UnicodeError) as error:
        print(f"error: cannot read '{args.input}': {error}", file=sys.stderr)
        return 1
    try:
        result = assemble(source)
    except AssemblyError as error:
        location = source_name if error.line is None else f"{source_name}:{error.line}"
        print(f"{location}: error: {error.message}", file=sys.stderr)
        return 1
    except RecursionError:
        print(
            f"{source_name}: error: expression or symbol nesting is too deep",
            file=sys.stderr,
        )
        return 1
    output_path = None if target == "-" else target
    try:
        write_output(format_output(result["image"], args.format), output_path)
    except (OSError, UnicodeError) as error:
        target = target if output_path is not None else "<stdout>"
        print(f"error: cannot write '{target}': {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
