#!/usr/bin/env python3
"""Montador MIPS para a APS de DESCOMP.

Monta um subconjunto do MIPS32 (exatamente as instrucoes exigidas pela
rubrica, dos conceitos C ao B+) e gera os arquivos que a ROM consome.

Uso:
    python tools/asm.py programa.asm -o build/programa
        -> build/programa.hex   (uma palavra de 8 digitos hex por linha)
        -> build/programa.mif   (Memory Initialization File do Quartus)
        -> build/programa.lst   (listagem endereco / codigo / fonte)

    python tools/asm.py programa.asm --words
        -> imprime as palavras em hex no stdout (usado pelos testes cocotb)

Tambem pode ser importado:
    from asm import assemble
    palavras = assemble(texto_do_fonte)

-------------------------------------------------------------------------
Sintaxe aceita
-------------------------------------------------------------------------

Comentarios      : '#' ate o fim da linha
Rotulos          : 'nome:' (sozinho na linha ou antes de uma instrucao)
Registradores    : $0..$31 ou os nomes simbolicos ($zero, $t0, $sp, $ra, ...)
Imediatos        : decimal (10, -3), hexadecimal (0x1F), binario (0b1010)
                   ou caractere ('A')

Diretivas
    .text                inicia a secao de codigo
    .data                inicia a secao de dados
    .org <endereco>      posiciona o montador num endereco de byte absoluto
    .word  v1, v2, ...   palavras de 32 bits
    .half  v1, v2, ...   meias palavras de 16 bits
    .byte  v1, v2, ...   bytes
    .asciiz "texto"      string terminada em zero
    .ascii  "texto"      string sem terminador
    .space  n            n bytes zerados
    .align  n            alinha em 2**n bytes
    .equ nome, valor     constante simbolica

Pseudo-instrucoes
    nop                  -> sll $zero, $zero, 0
    li   rt, imm         -> addiu (imm de 16 bits com sinal) ou lui+ori
    la   rt, rotulo      -> lui + ori com o endereco do rotulo
    move rd, rs          -> addu rd, rs, $zero
    b    rotulo          -> beq $zero, $zero, rotulo
    bnez rs, rotulo      -> bne rs, $zero, rotulo
    beqz rs, rotulo      -> beq rs, $zero, rotulo

-------------------------------------------------------------------------
Modelo de memoria
-------------------------------------------------------------------------

A secao .text comeca em 0x00000000 e vai para a ROM (enderecada por
palavra: a ROM recebe PC[11:2]).

A secao .data comeca em DATA_BASE (0x00000000 por padrao) e vai para a
RAM, que e um espaco de enderecos separado da ROM nesta arquitetura
Harvard. Como a RAM da FPGA nasce zerada, o conteudo de .data NAO e
carregado automaticamente pelo hardware: ele sai no .hex de dados e os
testes/o programa precisam inicializa-lo. Para dados pequenos prefira
escreve-los com sw no inicio do programa.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

# -------------------------------------------------------------------------
# constantes do mapa de memoria (espelham o decodificador de enderecos do
# hardware; ver README.md, secao "Mapa de memoria")
# -------------------------------------------------------------------------

TEXT_BASE = 0x00000000
DATA_BASE = 0x00000000

ROM_WORDS = 1024  # 10 bits de endereco de palavra
RAM_WORDS = 1024

# -------------------------------------------------------------------------
# registradores
# -------------------------------------------------------------------------

REG_NAMES = {
    "zero": 0, "at": 1,
    "v0": 2, "v1": 3,
    "a0": 4, "a1": 5, "a2": 6, "a3": 7,
    "t0": 8, "t1": 9, "t2": 10, "t3": 11,
    "t4": 12, "t5": 13, "t6": 14, "t7": 15,
    "s0": 16, "s1": 17, "s2": 18, "s3": 19,
    "s4": 20, "s5": 21, "s6": 22, "s7": 23,
    "t8": 24, "t9": 25,
    "k0": 26, "k1": 27,
    "gp": 28, "sp": 29, "fp": 30, "s8": 30, "ra": 31,
}

# -------------------------------------------------------------------------
# tabelas de codificacao
#
# Cada entrada e (formato, campos...). O formato diz ao montador como
# interpretar os operandos escritos no fonte.
# -------------------------------------------------------------------------

OP_RTYPE = 0x00
OP_REGIMM = 0x01

# R-type: nome -> (funct, formato)
R_TYPE = {
    # aritmeticas e logicas: rd, rs, rt
    "add":   (0x20, "rd_rs_rt"),
    "addu":  (0x21, "rd_rs_rt"),
    "sub":   (0x22, "rd_rs_rt"),
    "subu":  (0x23, "rd_rs_rt"),
    "and":   (0x24, "rd_rs_rt"),
    "or":    (0x25, "rd_rs_rt"),
    "xor":   (0x26, "rd_rs_rt"),
    "nor":   (0x27, "rd_rs_rt"),
    "slt":   (0x2A, "rd_rs_rt"),
    "sltu":  (0x2B, "rd_rs_rt"),

    # shifts por shamt: rd, rt, shamt
    "sll":   (0x00, "rd_rt_sa"),
    "srl":   (0x02, "rd_rt_sa"),
    "sra":   (0x03, "rd_rt_sa"),

    # shifts variaveis: rd, rt, rs  (a quantidade vem de rs[4:0])
    "sllv":  (0x04, "rd_rt_rs"),
    "srlv":  (0x06, "rd_rt_rs"),
    "srav":  (0x07, "rd_rt_rs"),

    # saltos por registrador
    "jr":    (0x08, "rs"),
    "jalr":  (0x09, "jalr"),

    # HI/LO
    "mfhi":  (0x10, "rd"),
    "mthi":  (0x11, "rs"),
    "mflo":  (0x12, "rd"),
    "mtlo":  (0x13, "rs"),
    "mult":  (0x18, "rs_rt"),
    "multu": (0x19, "rs_rt"),
}

# I-type: nome -> (opcode, formato)
I_TYPE = {
    # imediatos aritmeticos/logicos: rt, rs, imm
    "addi":  (0x08, "rt_rs_imm"),
    "addiu": (0x09, "rt_rs_imm"),
    "slti":  (0x0A, "rt_rs_imm"),
    "sltiu": (0x0B, "rt_rs_imm"),
    "andi":  (0x0C, "rt_rs_imm"),
    "ori":   (0x0D, "rt_rs_imm"),
    "xori":  (0x0E, "rt_rs_imm"),

    # lui: rt, imm
    "lui":   (0x0F, "rt_imm"),

    # loads e stores: rt, off(rs)
    "lb":    (0x20, "rt_off_rs"),
    "lh":    (0x21, "rt_off_rs"),
    "lw":    (0x23, "rt_off_rs"),
    "lbu":   (0x24, "rt_off_rs"),
    "lhu":   (0x25, "rt_off_rs"),
    "sb":    (0x28, "rt_off_rs"),
    "sh":    (0x29, "rt_off_rs"),
    "sw":    (0x2B, "rt_off_rs"),

    # branches de dois registradores: rs, rt, rotulo
    "beq":   (0x04, "rs_rt_label"),
    "bne":   (0x05, "rs_rt_label"),

    # branches de um registrador contra zero: rs, rotulo
    "blez":  (0x06, "rs_label"),
    "bgtz":  (0x07, "rs_label"),
}

# REGIMM (opcode 0x01): o campo rt distingue a instrucao
REGIMM = {
    "bltz": 0x00,
    "bgez": 0x01,
}

# J-type: nome -> opcode
J_TYPE = {
    "j":   0x02,
    "jal": 0x03,
}

PSEUDO = {"nop", "li", "la", "move", "b", "bnez", "beqz"}


class AsmError(Exception):
    """Erro de montagem, com numero de linha quando disponivel."""


# -------------------------------------------------------------------------
# utilitarios de parsing
# -------------------------------------------------------------------------

def parse_reg(tok: str) -> int:
    """Converte '$t0' ou '$8' no numero do registrador."""
    tok = tok.strip()
    if not tok.startswith("$"):
        raise AsmError(f"registrador esperado, encontrado '{tok}'")
    name = tok[1:].lower()
    if name in REG_NAMES:
        return REG_NAMES[name]
    if name.isdigit():
        num = int(name)
        if 0 <= num <= 31:
            return num
        raise AsmError(f"registrador fora da faixa: '{tok}'")
    raise AsmError(f"registrador desconhecido: '{tok}'")


def parse_int(tok: str, equates: dict[str, int]) -> int:
    """Converte um literal numerico, constante .equ ou caractere."""
    tok = tok.strip()
    if not tok:
        raise AsmError("valor numerico vazio")

    # caractere entre aspas simples
    if len(tok) >= 3 and tok[0] == "'" and tok[-1] == "'":
        inner = tok[1:-1]
        escapes = {"\\n": "\n", "\\r": "\r", "\\t": "\t",
                   "\\0": "\0", "\\\\": "\\", "\\'": "'"}
        if inner in escapes:
            return ord(escapes[inner])
        if len(inner) == 1:
            return ord(inner)
        raise AsmError(f"literal de caractere invalido: {tok}")

    neg = False
    if tok[0] in "+-":
        neg = tok[0] == "-"
        tok = tok[1:].strip()

    low = tok.lower()
    try:
        if low.startswith("0x"):
            val = int(low[2:], 16)
        elif low.startswith("0b"):
            val = int(low[2:], 2)
        elif low in equates:
            val = equates[low]
        elif tok in equates:
            val = equates[tok]
        else:
            val = int(tok, 10)
    except ValueError:
        raise AsmError(f"valor numerico invalido: '{tok}'") from None

    return -val if neg else val


def split_operands(text: str) -> list[str]:
    """Separa operandos por virgula, respeitando strings entre aspas."""
    out, cur, in_str = [], "", False
    for ch in text:
        if ch == '"':
            in_str = not in_str
            cur += ch
        elif ch == "," and not in_str:
            out.append(cur.strip())
            cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out


def strip_comment(line: str) -> str:
    """Remove comentario '#', preservando '#' dentro de string."""
    out, in_str = "", False
    for ch in line:
        if ch == '"':
            in_str = not in_str
        if ch == "#" and not in_str:
            break
        out += ch
    return out


def parse_string(tok: str) -> bytes:
    """Converte "texto com \\n" nos bytes correspondentes."""
    tok = tok.strip()
    if len(tok) < 2 or tok[0] != '"' or tok[-1] != '"':
        raise AsmError(f"string esperada, encontrado {tok}")
    body = tok[1:-1]
    out, i = bytearray(), 0
    escapes = {"n": 10, "r": 13, "t": 9, "0": 0, "\\": 92, '"': 34}
    while i < len(body):
        if body[i] == "\\" and i + 1 < len(body):
            nxt = body[i + 1]
            if nxt not in escapes:
                raise AsmError(f"escape desconhecido: '\\{nxt}'")
            out.append(escapes[nxt])
            i += 2
        else:
            out.append(ord(body[i]))
            i += 1
    return bytes(out)


def check_imm(value: int, bits: int, signed: bool, mnemonic: str) -> int:
    """Valida e trunca um imediato para o numero de bits do campo."""
    mask = (1 << bits) - 1
    if signed:
        lo, hi = -(1 << (bits - 1)), (1 << (bits - 1)) - 1
        # aceitamos tambem a forma sem sinal (ex.: 0xFFFF para -1), que e
        # como os programas normalmente escrevem mascaras
        if not (lo <= value <= mask):
            raise AsmError(
                f"{mnemonic}: imediato {value} fora da faixa "
                f"[{lo}, {hi}] / [0, 0x{mask:X}]"
            )
    else:
        if not (0 <= value <= mask):
            raise AsmError(
                f"{mnemonic}: imediato {value} fora da faixa [0, 0x{mask:X}]"
            )
    return value & mask


# -------------------------------------------------------------------------
# montagem dos campos
# -------------------------------------------------------------------------

def enc_r(rs: int, rt: int, rd: int, sa: int, funct: int) -> int:
    return (OP_RTYPE << 26) | (rs << 21) | (rt << 16) | (rd << 11) | (sa << 6) | funct


def enc_i(op: int, rs: int, rt: int, imm: int) -> int:
    return (op << 26) | (rs << 21) | (rt << 16) | (imm & 0xFFFF)


def enc_j(op: int, target: int) -> int:
    return (op << 26) | (target & 0x03FFFFFF)


# -------------------------------------------------------------------------
# estruturas do montador
# -------------------------------------------------------------------------

class Item:
    """Uma palavra (ou byte) ja posicionada, possivelmente pendente de rotulo."""

    __slots__ = ("addr", "mnemonic", "operands", "lineno", "source", "value")

    def __init__(self, addr, mnemonic, operands, lineno, source, value=None):
        self.addr = addr
        self.mnemonic = mnemonic
        self.operands = operands
        self.lineno = lineno
        self.source = source
        self.value = value


def expand_pseudo(mnemonic: str, ops: list[str],
                  equates: dict[str, int]) -> list[tuple[str, list[str]]]:
    """Expande uma pseudo-instrucao na sequencia de instrucoes reais.

    Retorna lista de (mnemonico, operandos). Para 'la' e para 'li' com
    imediato grande o segundo operando ainda pode ser um rotulo, resolvido
    depois no segundo passe (via os mnemonicos internos '_lui_hi'/'_ori_lo').
    """
    if mnemonic == "nop":
        if ops:
            raise AsmError("nop nao recebe operandos")
        return [("sll", ["$zero", "$zero", "0"])]

    if mnemonic == "move":
        if len(ops) != 2:
            raise AsmError("move espera 2 operandos: move rd, rs")
        return [("addu", [ops[0], ops[1], "$zero"])]

    if mnemonic == "b":
        if len(ops) != 1:
            raise AsmError("b espera 1 operando: b rotulo")
        return [("beq", ["$zero", "$zero", ops[0]])]

    if mnemonic == "beqz":
        if len(ops) != 2:
            raise AsmError("beqz espera 2 operandos: beqz rs, rotulo")
        return [("beq", [ops[0], "$zero", ops[1]])]

    if mnemonic == "bnez":
        if len(ops) != 2:
            raise AsmError("bnez espera 2 operandos: bnez rs, rotulo")
        return [("bne", [ops[0], "$zero", ops[1]])]

    if mnemonic == "la":
        if len(ops) != 2:
            raise AsmError("la espera 2 operandos: la rt, rotulo")
        return [("_lui_hi", [ops[0], ops[1]]),
                ("_ori_lo", [ops[0], ops[0], ops[1]])]

    if mnemonic == "li":
        if len(ops) != 2:
            raise AsmError("li espera 2 operandos: li rt, imediato")
        # se o valor for um literal que cabe em 16 bits com sinal, uma
        # instrucao basta; senao vira lui + ori
        try:
            val = parse_int(ops[1], equates)
        except AsmError:
            # e um rotulo: trata como 'la'
            return [("_lui_hi", [ops[0], ops[1]]),
                    ("_ori_lo", [ops[0], ops[0], ops[1]])]
        if -0x8000 <= val <= 0x7FFF:
            return [("addiu", [ops[0], "$zero", str(val)])]
        if 0 <= val <= 0xFFFF:
            return [("ori", [ops[0], "$zero", str(val)])]
        return [("_lui_hi", [ops[0], ops[1]]),
                ("_ori_lo", [ops[0], ops[0], ops[1]])]

    raise AsmError(f"pseudo-instrucao nao implementada: {mnemonic}")


def instruction_size(mnemonic: str, ops: list[str],
                     equates: dict[str, int]) -> int:
    """Quantas palavras a instrucao (ou pseudo) ocupa."""
    if mnemonic in PSEUDO:
        return len(expand_pseudo(mnemonic, ops, equates))
    return 1


# -------------------------------------------------------------------------
# passe 1: rotulos, diretivas e layout
# -------------------------------------------------------------------------

LABEL_RE = re.compile(r"^([A-Za-z_.][A-Za-z0-9_.$]*)\s*:")


def first_pass(lines: list[str], overrides: dict[str, int] | None = None):
    """Calcula enderecos, coleta rotulos e emite a lista de itens.

    Retorna (itens_text, bytes_data, labels, equates).

    'overrides' sobrescreve .equ do fonte (opcao --equ da linha de
    comando). Serve para a SIMULACAO encurtar constantes de tempo sem
    ter uma segunda copia do programa: o snake.asm tem um periodo de
    timer de 3.125.000 ciclos, e simular um unico passo do jogo com
    esse valor levaria minutos.
    """
    labels: dict[str, int] = {}
    equates: dict[str, int] = {}
    forcados = {k.lower(): v for k, v in (overrides or {}).items()}
    equates.update(forcados)
    items: list[Item] = []
    data = bytearray()

    section = "text"
    pc = TEXT_BASE
    data_addr = DATA_BASE

    def put_data(raw: bytes, lineno: int):
        nonlocal data_addr
        off = data_addr - DATA_BASE
        if off < 0:
            raise AsmError(f"linha {lineno}: .org abaixo de DATA_BASE")
        if off + len(raw) > len(data):
            data.extend(b"\x00" * (off + len(raw) - len(data)))
        data[off:off + len(raw)] = raw
        data_addr += len(raw)

    for lineno, raw_line in enumerate(lines, start=1):
        line = strip_comment(raw_line).strip()
        if not line:
            continue

        # um ou mais rotulos no inicio da linha
        while True:
            m = LABEL_RE.match(line)
            if not m:
                break
            name = m.group(1)
            if name in labels:
                raise AsmError(f"linha {lineno}: rotulo '{name}' redefinido")
            labels[name] = pc if section == "text" else data_addr
            line = line[m.end():].strip()

        if not line:
            continue

        parts = line.split(None, 1)
        mnemonic = parts[0].lower()
        rest = parts[1] if len(parts) > 1 else ""
        ops = split_operands(rest)

        try:
            # ---------------- diretivas ----------------
            if mnemonic == ".text":
                section = "text"
                continue
            if mnemonic == ".data":
                section = "data"
                continue
            if mnemonic == ".equ":
                if len(ops) != 2:
                    raise AsmError(".equ espera: .equ nome, valor")
                nome = ops[0].lower()
                valor = parse_int(ops[1], equates)
                # um --equ da linha de comando VENCE o .equ do fonte
                if nome not in forcados:
                    equates[nome] = valor
                continue
            if mnemonic == ".org":
                if len(ops) != 1:
                    raise AsmError(".org espera 1 endereco")
                addr = parse_int(ops[0], equates)
                if addr % 4 and section == "text":
                    raise AsmError(".org na secao .text deve ser multiplo de 4")
                if section == "text":
                    pc = addr
                else:
                    data_addr = addr
                continue
            if mnemonic == ".align":
                if len(ops) != 1:
                    raise AsmError(".align espera 1 operando")
                n = 1 << parse_int(ops[0], equates)
                if section == "text":
                    pc = (pc + n - 1) // n * n
                else:
                    data_addr = (data_addr + n - 1) // n * n
                continue

            if mnemonic in (".word", ".half", ".byte", ".space",
                            ".ascii", ".asciiz"):
                if section == "text":
                    # permitido, mas tem que ser .word para nao desalinhar
                    if mnemonic != ".word":
                        raise AsmError(
                            f"{mnemonic} na secao .text desalinharia o codigo; "
                            "use .word ou mova para .data"
                        )
                    for op in ops:
                        items.append(Item(pc, "_word", [op], lineno, line))
                        pc += 4
                    continue

                if mnemonic == ".word":
                    for op in ops:
                        put_data((parse_int(op, equates) & 0xFFFFFFFF)
                                 .to_bytes(4, "little"), lineno)
                elif mnemonic == ".half":
                    for op in ops:
                        put_data((parse_int(op, equates) & 0xFFFF)
                                 .to_bytes(2, "little"), lineno)
                elif mnemonic == ".byte":
                    for op in ops:
                        put_data(bytes([parse_int(op, equates) & 0xFF]), lineno)
                elif mnemonic == ".space":
                    if len(ops) != 1:
                        raise AsmError(".space espera 1 operando")
                    put_data(b"\x00" * parse_int(ops[0], equates), lineno)
                elif mnemonic == ".ascii":
                    put_data(parse_string(ops[0]), lineno)
                else:  # .asciiz
                    put_data(parse_string(ops[0]) + b"\x00", lineno)
                continue

            if mnemonic.startswith("."):
                raise AsmError(f"diretiva desconhecida: {mnemonic}")

            # ---------------- instrucoes ----------------
            if section != "text":
                raise AsmError(
                    f"instrucao '{mnemonic}' fora da secao .text"
                )

            known = (mnemonic in R_TYPE or mnemonic in I_TYPE
                     or mnemonic in REGIMM or mnemonic in J_TYPE
                     or mnemonic in PSEUDO)
            if not known:
                raise AsmError(f"instrucao desconhecida: '{mnemonic}'")

            if mnemonic in PSEUDO:
                for sub_mn, sub_ops in expand_pseudo(mnemonic, ops, equates):
                    items.append(Item(pc, sub_mn, sub_ops, lineno, line))
                    pc += 4
            else:
                items.append(Item(pc, mnemonic, ops, lineno, line))
                pc += 4

        except AsmError as exc:
            raise AsmError(f"linha {lineno}: {exc}") from None

    return items, bytes(data), labels, equates


# -------------------------------------------------------------------------
# passe 2: codificacao
# -------------------------------------------------------------------------

def resolve(tok: str, labels: dict[str, int],
            equates: dict[str, int]) -> int:
    """Resolve um token que pode ser rotulo, constante ou literal."""
    tok = tok.strip()
    if tok in labels:
        return labels[tok]
    return parse_int(tok, equates)


MEM_RE = re.compile(r"^(.*?)\(\s*(\$[A-Za-z0-9]+)\s*\)$")


def encode(item: Item, labels: dict[str, int],
           equates: dict[str, int]) -> int:
    """Codifica um item em uma palavra de 32 bits."""
    mn, ops = item.mnemonic, item.operands

    # ---- dados crus dentro da .text ----
    if mn == "_word":
        return resolve(ops[0], labels, equates) & 0xFFFFFFFF

    # ---- metades de 'la' / 'li' grande ----
    if mn == "_lui_hi":
        val = resolve(ops[1], labels, equates) & 0xFFFFFFFF
        return enc_i(I_TYPE["lui"][0], 0, parse_reg(ops[0]), (val >> 16) & 0xFFFF)
    if mn == "_ori_lo":
        val = resolve(ops[2], labels, equates) & 0xFFFFFFFF
        return enc_i(I_TYPE["ori"][0], parse_reg(ops[1]),
                     parse_reg(ops[0]), val & 0xFFFF)

    # ---- R-type ----
    if mn in R_TYPE:
        funct, fmt = R_TYPE[mn]

        if fmt == "rd_rs_rt":
            if len(ops) != 3:
                raise AsmError(f"{mn} espera 3 operandos: {mn} rd, rs, rt")
            return enc_r(parse_reg(ops[1]), parse_reg(ops[2]),
                         parse_reg(ops[0]), 0, funct)

        if fmt == "rd_rt_sa":
            if len(ops) != 3:
                raise AsmError(f"{mn} espera 3 operandos: {mn} rd, rt, shamt")
            sa = resolve(ops[2], labels, equates)
            if not 0 <= sa <= 31:
                raise AsmError(f"{mn}: shamt {sa} fora da faixa [0, 31]")
            return enc_r(0, parse_reg(ops[1]), parse_reg(ops[0]), sa, funct)

        if fmt == "rd_rt_rs":
            if len(ops) != 3:
                raise AsmError(f"{mn} espera 3 operandos: {mn} rd, rt, rs")
            return enc_r(parse_reg(ops[2]), parse_reg(ops[1]),
                         parse_reg(ops[0]), 0, funct)

        if fmt == "rs":
            if len(ops) != 1:
                raise AsmError(f"{mn} espera 1 operando: {mn} rs")
            return enc_r(parse_reg(ops[0]), 0, 0, 0, funct)

        if fmt == "rd":
            if len(ops) != 1:
                raise AsmError(f"{mn} espera 1 operando: {mn} rd")
            return enc_r(0, 0, parse_reg(ops[0]), 0, funct)

        if fmt == "rs_rt":
            if len(ops) != 2:
                raise AsmError(f"{mn} espera 2 operandos: {mn} rs, rt")
            return enc_r(parse_reg(ops[0]), parse_reg(ops[1]), 0, 0, funct)

        if fmt == "jalr":
            # 'jalr rs' grava em $ra; 'jalr rd, rs' grava em rd
            if len(ops) == 1:
                return enc_r(parse_reg(ops[0]), 0, 31, 0, funct)
            if len(ops) == 2:
                return enc_r(parse_reg(ops[1]), 0, parse_reg(ops[0]), 0, funct)
            raise AsmError("jalr espera 'jalr rs' ou 'jalr rd, rs'")

        raise AsmError(f"formato R-type nao tratado: {fmt}")

    # ---- I-type ----
    if mn in I_TYPE:
        op, fmt = I_TYPE[mn]

        if fmt == "rt_rs_imm":
            if len(ops) != 3:
                raise AsmError(f"{mn} espera 3 operandos: {mn} rt, rs, imm")
            imm = resolve(ops[2], labels, equates)
            signed = mn in ("addi", "addiu", "slti", "sltiu")
            return enc_i(op, parse_reg(ops[1]), parse_reg(ops[0]),
                         check_imm(imm, 16, signed, mn))

        if fmt == "rt_imm":
            if len(ops) != 2:
                raise AsmError(f"{mn} espera 2 operandos: {mn} rt, imm")
            imm = resolve(ops[1], labels, equates)
            return enc_i(op, 0, parse_reg(ops[0]),
                         check_imm(imm, 16, False, mn))

        if fmt == "rt_off_rs":
            if len(ops) != 2:
                raise AsmError(f"{mn} espera: {mn} rt, offset(rs)")
            m = MEM_RE.match(ops[1])
            if not m:
                raise AsmError(
                    f"{mn}: operando de memoria invalido '{ops[1]}', "
                    "esperado offset(rs)"
                )
            off_tok = m.group(1).strip() or "0"
            off = resolve(off_tok, labels, equates)
            return enc_i(op, parse_reg(m.group(2)), parse_reg(ops[0]),
                         check_imm(off, 16, True, mn))

        if fmt == "rs_rt_label":
            if len(ops) != 3:
                raise AsmError(f"{mn} espera 3 operandos: {mn} rs, rt, rotulo")
            return enc_i(op, parse_reg(ops[0]), parse_reg(ops[1]),
                         branch_offset(item, ops[2], labels, equates, mn))

        if fmt == "rs_label":
            if len(ops) != 2:
                raise AsmError(f"{mn} espera 2 operandos: {mn} rs, rotulo")
            return enc_i(op, parse_reg(ops[0]), 0,
                         branch_offset(item, ops[1], labels, equates, mn))

        raise AsmError(f"formato I-type nao tratado: {fmt}")

    # ---- REGIMM (bltz / bgez) ----
    if mn in REGIMM:
        if len(ops) != 2:
            raise AsmError(f"{mn} espera 2 operandos: {mn} rs, rotulo")
        return enc_i(OP_REGIMM, parse_reg(ops[0]), REGIMM[mn],
                     branch_offset(item, ops[1], labels, equates, mn))

    # ---- J-type ----
    if mn in J_TYPE:
        if len(ops) != 1:
            raise AsmError(f"{mn} espera 1 operando: {mn} rotulo")
        addr = resolve(ops[0], labels, equates)
        if addr % 4:
            raise AsmError(f"{mn}: endereco 0x{addr:X} nao alinhado")
        pc_plus4 = item.addr + 4
        if (addr >> 28) != (pc_plus4 >> 28):
            raise AsmError(
                f"{mn}: destino 0x{addr:08X} fora da regiao de 256 MB "
                f"de PC+4 = 0x{pc_plus4:08X}"
            )
        return enc_j(J_TYPE[mn], (addr >> 2) & 0x03FFFFFF)

    raise AsmError(f"instrucao nao codificavel: '{mn}'")


def branch_offset(item: Item, label_tok: str, labels: dict[str, int],
                  equates: dict[str, int], mnemonic: str) -> int:
    """Offset de branch em palavras, relativo a PC+4."""
    target = resolve(label_tok, labels, equates)
    if target % 4:
        raise AsmError(f"{mnemonic}: destino 0x{target:X} nao alinhado")
    delta = (target - (item.addr + 4)) >> 2
    if not -0x8000 <= delta <= 0x7FFF:
        raise AsmError(
            f"{mnemonic}: destino longe demais ({delta} palavras, "
            "limite +-32768)"
        )
    return delta & 0xFFFF


# -------------------------------------------------------------------------
# API
# -------------------------------------------------------------------------

class Program:
    """Resultado da montagem."""

    def __init__(self, words, data, labels, listing):
        self.words = words      # list[int] - palavras da ROM, a partir de TEXT_BASE
        self.data = data        # bytes     - conteudo de .data
        self.labels = labels    # dict[str, int]
        self.listing = listing  # list[str]

    @property
    def data_words(self) -> list[int]:
        """Conteudo de .data como palavras de 32 bits (little endian)."""
        padded = self.data + b"\x00" * ((-len(self.data)) % 4)
        return [int.from_bytes(padded[i:i + 4], "little")
                for i in range(0, len(padded), 4)]


def assemble(source: str, overrides: dict[str, int] | None = None) -> Program:
    """Monta o fonte e devolve um Program. Levanta AsmError em caso de erro.

    'overrides' sobrescreve .equ do fonte; ver first_pass.
    """
    items, data, labels, equates = first_pass(source.splitlines(), overrides)

    if not items:
        return Program([], data, labels, [])

    # a ROM e um vetor denso a partir de TEXT_BASE; .org pode deixar buracos,
    # que ficam preenchidos com zero
    max_addr = max(it.addr for it in items)
    size = (max_addr - TEXT_BASE) // 4 + 1
    if size > ROM_WORDS:
        raise AsmError(
            f"programa com {size} palavras nao cabe na ROM de {ROM_WORDS}"
        )

    words = [0] * size
    listing: list[str] = []

    for it in items:
        try:
            word = encode(it, labels, equates)
        except AsmError as exc:
            raise AsmError(f"linha {it.lineno}: {exc}") from None
        idx = (it.addr - TEXT_BASE) // 4
        words[idx] = word
        listing.append(f"{it.addr:08X}  {word:08X}  {it.source}")

    return Program(words, data, labels, listing)


# -------------------------------------------------------------------------
# escrita dos arquivos
# -------------------------------------------------------------------------

def write_hex(path: Path, words: list[int], depth: int) -> None:
    """Uma palavra de 8 digitos hex por linha, com a memoria toda preenchida."""
    padded = list(words) + [0] * (depth - len(words))
    path.write_text("\n".join(f"{w:08X}" for w in padded) + "\n")


def write_mif(path: Path, words: list[int], depth: int) -> None:
    """Memory Initialization File do Quartus."""
    if len(words) > depth:
        raise AsmError(
            f"programa com {len(words)} palavras nao cabe em DEPTH = {depth}"
        )

    lines = [
        "-- Gerado por tools/asm.py -- nao editar a mao",
        f"DEPTH = {depth};",
        "WIDTH = 32;",
        "ADDRESS_RADIX = HEX;",
        "DATA_RADIX = HEX;",
        "CONTENT",
        "BEGIN",
    ]

    # as posicoes ocupadas pelo programa saem uma a uma; o resto da
    # memoria e zerado por uma faixa unica
    for i, w in enumerate(words):
        lines.append(f"    {i:04X} : {w:08X};")
    if len(words) < depth:
        lines.append(f"    [{len(words):04X}..{depth - 1:04X}] : 00000000;")

    lines.append("END;")
    path.write_text("\n".join(lines) + "\n")


def write_vhdl(path: Path, words: list[int], depth: int,
               source_name: str) -> None:
    """Pacote VHDL com o conteudo da ROM.

    Preferimos gerar um pacote a ler o .hex com textio: assim o mesmo
    arquivo funciona no GHDL e no Quartus, sem depender de caminho
    relativo nem do suporte a textio na sintese.

    So as posicoes ocupadas sao listadas; o resto cai no 'others'.
    """
    if len(words) > depth:
        raise AsmError(
            f"programa com {len(words)} palavras nao cabe em {depth}"
        )

    entries = [f'    {i} => x"{w:08X}",' for i, w in enumerate(words) if w]
    body = "\n".join(entries) if entries else ""

    path.write_text(f"""-------------------------------------------------
-- Conteudo da memoria de instrucoes (ROM)
--
-- ARQUIVO GERADO POR tools/asm.py -- NAO EDITAR A MAO.
-- Fonte: {source_name}
-- Para regerar:  make -C test rom-gen   (ou veja o Makefile)
--
-- Posicoes nao listadas ficam em zero.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

package mips_rom_init is

  constant ROM_DEPTH : natural := {depth};

  type rom_array is array (0 to ROM_DEPTH - 1)
       of std_logic_vector(31 downto 0);

  constant ROM_CONTENT : rom_array := (
{body}
    others => x"00000000"
  );

end package mips_rom_init;
""")


def write_listing(path: Path, prog: Program) -> None:
    lines = ["# endereco  codigo    fonte", *prog.listing]
    if prog.labels:
        lines.append("")
        lines.append("# rotulos")
        for name, addr in sorted(prog.labels.items(), key=lambda kv: kv[1]):
            lines.append(f"# {addr:08X}  {name}")
    if prog.data:
        lines.append("")
        lines.append("# .data (little endian)")
        for i, w in enumerate(prog.data_words):
            lines.append(f"# {DATA_BASE + i * 4:08X}  {w:08X}")
    path.write_text("\n".join(lines) + "\n")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(
        description="Montador MIPS da APS de DESCOMP"
    )
    ap.add_argument("source", type=Path, help="arquivo .asm de entrada")
    ap.add_argument("-o", "--output", type=Path,
                    help="prefixo de saida (gera .hex, .mif e .lst)")
    ap.add_argument("--words", action="store_true",
                    help="imprime as palavras em hex no stdout")
    ap.add_argument("--depth", type=int, default=ROM_WORDS,
                    help=f"profundidade da memoria (padrao {ROM_WORDS})")
    ap.add_argument("--vhdl", type=Path,
                    help="gera o pacote VHDL com o conteudo da ROM")
    ap.add_argument("--equ", action="append", default=[], metavar="NOME=VALOR",
                    help="sobrescreve um .equ do fonte; pode repetir. "
                         "Usado pela simulacao para encurtar constantes "
                         "de tempo (ex.: --equ VEL_INICIAL=200)")
    args = ap.parse_args(argv)

    overrides: dict[str, int] = {}
    for item in args.equ:
        if "=" not in item:
            print(f"--equ espera NOME=VALOR, recebido {item!r}",
                  file=sys.stderr)
            return 1
        nome, _, valor = item.partition("=")
        try:
            overrides[nome.strip()] = int(valor.strip(), 0)
        except ValueError:
            print(f"--equ {nome}: valor invalido {valor!r}", file=sys.stderr)
            return 1

    try:
        prog = assemble(args.source.read_text(), overrides)
    except AsmError as exc:
        print(f"{args.source}: erro: {exc}", file=sys.stderr)
        return 1
    except FileNotFoundError:
        print(f"arquivo nao encontrado: {args.source}", file=sys.stderr)
        return 1

    if args.words or not (args.output or args.vhdl):
        for w in prog.words:
            print(f"{w:08X}")

    if args.vhdl:
        try:
            args.vhdl.parent.mkdir(parents=True, exist_ok=True)
            write_vhdl(args.vhdl, prog.words, args.depth, args.source.name)
        except AsmError as exc:
            print(f"{args.source}: erro: {exc}", file=sys.stderr)
            return 1
        print(f"{args.source}: {len(prog.words)} palavras -> {args.vhdl}",
              file=sys.stderr)

    if args.output:
        out = args.output
        out.parent.mkdir(parents=True, exist_ok=True)
        write_hex(out.with_suffix(".hex"), prog.words, args.depth)
        write_mif(out.with_suffix(".mif"), prog.words, args.depth)
        write_listing(out.with_suffix(".lst"), prog)
        print(f"{args.source}: {len(prog.words)} palavras -> "
              f"{out.with_suffix('.hex')}, {out.with_suffix('.mif')}, "
              f"{out.with_suffix('.lst')}", file=sys.stderr)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
