#!/usr/bin/env python3
"""Testes do montador tools/asm.py.

Python puro: nao precisam de GHDL nem de cocotb. Rodam com
    make -C test asm
ou
    python -m pytest test/test_asm.py -q

A codificacao esperada em cada caso foi conferida contra o MIPS32
Instruction Set Manual (formatos R, I e J).
"""

import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))

from asm import AsmError, assemble  # noqa: E402


def one(src: str) -> int:
    """Monta um fonte de uma instrucao e devolve a palavra gerada."""
    prog = assemble(src)
    assert len(prog.words) == 1, f"esperava 1 palavra, obtive {len(prog.words)}"
    return prog.words[0]


# -------------------------------------------------------------------------
# conceito C -- R-type
# -------------------------------------------------------------------------

@pytest.mark.parametrize("src,expected", [
    ("add  $t1, $t1, $t6", 0x012E4820),
    ("addu $v0, $a0, $a1", 0x00851021),
    ("sub  $t6, $t2, $t1", 0x01497022),
    ("subu $s0, $s1, $s2", 0x02328023),
    ("and  $t0, $t1, $t2", 0x012A4024),
    ("or   $t0, $t1, $t2", 0x012A4025),
    ("xor  $t0, $t1, $t2", 0x012A4026),
    ("nor  $t0, $t1, $t2", 0x012A4027),
    ("slt  $t0, $t1, $t2", 0x012A402A),
    ("sltu $t0, $t1, $t2", 0x012A402B),
])
def test_rtype_aritmetico(src, expected):
    assert one(src) == expected


@pytest.mark.parametrize("src,expected", [
    # shifts por shamt: rs = 0, shamt no campo 10..6
    ("sll $t0, $t1, 4",  0x00094100),
    ("srl $t0, $t1, 4",  0x00094102),
    ("sra $t0, $t1, 4",  0x00094103),
    ("sll $t0, $t1, 0",  0x00094000),
    ("sll $t0, $t1, 31", 0x000947C0),
])
def test_shifts_por_shamt(src, expected):
    assert one(src) == expected


@pytest.mark.parametrize("src,expected", [
    # shifts variaveis: a quantidade vem de rs, o dado de rt
    ("sllv $t0, $t1, $t2", 0x01494004),
    ("srlv $t0, $t1, $t2", 0x01494006),
    ("srav $t0, $t1, $t2", 0x01494007),
])
def test_shifts_variaveis(src, expected):
    assert one(src) == expected


@pytest.mark.parametrize("src,expected", [
    ("mult  $t0, $t1", 0x01090018),
    ("multu $t0, $t1", 0x01090019),
    ("mfhi  $t0",      0x00004010),
    ("mflo  $t0",      0x00004012),
    ("mthi  $t0",      0x01000011),
    ("mtlo  $t0",      0x01000013),
])
def test_hi_lo(src, expected):
    assert one(src) == expected


def test_jr():
    assert one("jr $ra") == 0x03E00008


def test_jalr_implicito_usa_ra():
    # 'jalr rs' grava em $31
    assert one("jalr $t0") == 0x0100F809


def test_jalr_explicito():
    # 'jalr rd, rs' grava em rd
    assert one("jalr $t1, $t0") == 0x01004809


# -------------------------------------------------------------------------
# conceito C -- I-type
# -------------------------------------------------------------------------

@pytest.mark.parametrize("src,expected", [
    ("addi  $t0, $t1, 100",    0x21280064),
    ("addiu $t0, $t1, 100",    0x25280064),
    ("slti  $t0, $t1, 100",    0x29280064),
    ("sltiu $t0, $t1, 100",    0x2D280064),
    ("andi  $t0, $t1, 0xFF",   0x312800FF),
    ("ori   $t0, $t1, 0xFF",   0x352800FF),
    ("xori  $t0, $t1, 0xFF",   0x392800FF),
    ("lui   $t0, 0x1234",      0x3C081234),
])
def test_itype(src, expected):
    assert one(src) == expected


def test_imediato_negativo_vira_complemento_de_dois():
    assert one("addi $t0, $t1, -1") == 0x2128FFFF
    assert one("addi $t0, $t1, -32768") == 0x21288000


@pytest.mark.parametrize("src,expected", [
    ("lw  $t0, 8($sp)",   0x8FA80008),
    ("lb  $t0, 8($sp)",   0x83A80008),
    ("lh  $t0, 8($sp)",   0x87A80008),
    ("lbu $t0, 8($sp)",   0x93A80008),
    ("lhu $t0, 8($sp)",   0x97A80008),
    ("sw  $t0, 8($sp)",   0xAFA80008),
    ("sb  $t0, 8($sp)",   0xA3A80008),
    ("sh  $t0, 8($sp)",   0xA7A80008),
    ("lw  $t0, -4($sp)",  0x8FA8FFFC),
    ("lw  $t0, ($sp)",    0x8FA80000),
])
def test_load_store(src, expected):
    assert one(src) == expected


# -------------------------------------------------------------------------
# branches: offset relativo a PC+4, em palavras
# -------------------------------------------------------------------------

def test_branch_para_frente():
    # beq em 0x00, alvo em 0x08 -> offset = (0x08 - 0x04)/4 = 1
    prog = assemble("""
            beq $t0, $t1, destino
            nop
    destino: nop
    """)
    assert prog.words[0] == 0x11090001


def test_branch_para_tras():
    # beq em 0x08, alvo em 0x00 -> offset = (0x00 - 0x0C)/4 = -3
    prog = assemble("""
    inicio: nop
            nop
            beq $t0, $t1, inicio
    """)
    assert prog.words[2] == 0x1109FFFD


def test_branch_para_si_mesmo():
    # offset = -1, o laco infinito classico de fim de programa
    prog = assemble("fim: beq $zero, $zero, fim")
    assert prog.words[0] == 0x1000FFFF


@pytest.mark.parametrize("src,expected", [
    ("bne  $t0, $t1, alvo", 0x15090000),
    ("blez $t0, alvo",      0x19000000),
    ("bgtz $t0, alvo",      0x1D000000),
    # REGIMM: opcode 0x01, o campo rt distingue bltz (0) de bgez (1)
    ("bltz $t0, alvo",      0x05000000),
    ("bgez $t0, alvo",      0x05010000),
])
def test_demais_branches(src, expected):
    # o alvo fica logo apos a instrucao -> offset 0
    prog = assemble(f"{src}\nalvo: nop")
    assert prog.words[0] == expected


def test_branch_longe_demais_falha(monkeypatch):
    # O alcance de um branch e +-32768 palavras, bem maior que a ROM de
    # 1024. Para exercitar a checagem de alcance e preciso afrouxar o
    # limite da ROM, senao o erro de "nao cabe na ROM" dispara antes.
    import asm as asm_mod
    monkeypatch.setattr(asm_mod, "ROM_WORDS", 1 << 20)
    with pytest.raises(AsmError, match="longe demais"):
        asm_mod.assemble("beq $t0, $t1, alvo\n.org 0x00040000\nalvo: nop")


# -------------------------------------------------------------------------
# J-type
# -------------------------------------------------------------------------

def test_jump():
    prog = assemble(".org 0x00000000\ninicio: nop\nj inicio")
    assert prog.words[1] == 0x08000000


def test_jal():
    prog = assemble("jal sub\nnop\nsub: nop")
    # alvo em 0x08 -> campo target = 0x08 >> 2 = 2
    assert prog.words[0] == 0x0C000002


# -------------------------------------------------------------------------
# pseudo-instrucoes
# -------------------------------------------------------------------------

def test_nop_e_sll_zero():
    assert one("nop") == 0x00000000


def test_move_vira_addu():
    assert one("move $t0, $t1") == 0x01204021


def test_li_pequeno_vira_uma_instrucao():
    prog = assemble("li $t0, 5")
    assert len(prog.words) == 1
    assert prog.words[0] == 0x24080005  # addiu $t0, $zero, 5


def test_li_grande_vira_lui_mais_ori():
    prog = assemble("li $t0, 0x12345678")
    assert len(prog.words) == 2
    assert prog.words[0] == 0x3C081234  # lui $t0, 0x1234
    assert prog.words[1] == 0x35085678  # ori $t0, $t0, 0x5678


def test_la_carrega_endereco_do_rotulo():
    prog = assemble("la $t0, alvo\n.org 0x00000010\nalvo: nop")
    assert prog.words[0] == 0x3C080000  # lui $t0, 0x0000
    assert prog.words[1] == 0x35080010  # ori $t0, $t0, 0x0010


def test_b_vira_beq_zero_zero():
    assert one("alvo: b alvo") == 0x1000FFFF


@pytest.mark.parametrize("src,expected", [
    ("beqz $t0, alvo", 0x11000000),  # beq $t0, $zero, alvo
    ("bnez $t0, alvo", 0x15000000),  # bne $t0, $zero, alvo
])
def test_beqz_bnez(src, expected):
    prog = assemble(f"{src}\nalvo: nop")
    assert prog.words[0] == expected


# -------------------------------------------------------------------------
# diretivas e layout
# -------------------------------------------------------------------------

def test_org_cria_buraco_zerado():
    prog = assemble("nop\n.org 0x00000010\naddi $t0, $zero, 1")
    assert len(prog.words) == 5
    assert prog.words[1:4] == [0, 0, 0]
    assert prog.words[4] == 0x20080001


def test_equ():
    prog = assemble(".equ UART, 0x1000\naddi $t0, $zero, UART")
    assert prog.words[0] == 0x20081000


def test_data_word_little_endian():
    prog = assemble(".data\n.word 0x12345678")
    assert prog.data == bytes([0x78, 0x56, 0x34, 0x12])


def test_data_asciiz():
    prog = assemble('.data\n.asciiz "Oi"')
    assert prog.data == b"Oi\x00"


def test_rotulos_registram_endereco():
    prog = assemble("a: nop\nb: nop\nc: nop")
    assert prog.labels == {"a": 0x0, "b": 0x4, "c": 0x8}


def test_comentario_e_ignorado():
    assert one("add $t1, $t1, $t6   # soma") == 0x012E4820


# -------------------------------------------------------------------------
# erros
# -------------------------------------------------------------------------

def test_instrucao_desconhecida():
    with pytest.raises(AsmError, match="instrucao desconhecida"):
        assemble("foo $t0, $t1, $t2")


def test_registrador_desconhecido():
    with pytest.raises(AsmError, match="registrador desconhecido"):
        assemble("add $t0, $xx, $t2")


def test_numero_de_operandos_errado():
    with pytest.raises(AsmError, match="espera 3 operandos"):
        assemble("add $t0, $t1")


def test_imediato_fora_da_faixa():
    with pytest.raises(AsmError, match="fora da faixa"):
        assemble("addi $t0, $t1, 70000")


def test_shamt_fora_da_faixa():
    with pytest.raises(AsmError, match="shamt"):
        assemble("sll $t0, $t1, 32")


def test_rotulo_redefinido():
    with pytest.raises(AsmError, match="redefinido"):
        assemble("a: nop\na: nop")


def test_programa_maior_que_a_rom():
    with pytest.raises(AsmError, match="nao cabe na ROM"):
        assemble(".org 0x00001000\nnop")


# -------------------------------------------------------------------------
# o programa de fumaca tem que bater com a ROM que estava escrita a mao
# -------------------------------------------------------------------------

def test_smoke_asm_reproduz_a_rom_original():
    src = (Path(__file__).resolve().parent.parent
           / "programs" / "smoke.asm").read_text()
    prog = assemble(src)

    esperado = {
        0:    0x012E4820,  # add $t1, $t1, $t6
        1:    0x01497022,  # sub $t6, $t2, $t1
        63:   0x110BFFFA,  # beq $t0, $t3, 0xFFFA
        1023: 0x08000000,  # j 0x0
    }
    for i, w in enumerate(prog.words):
        assert w == esperado.get(i, 0), f"palavra {i} divergente"
