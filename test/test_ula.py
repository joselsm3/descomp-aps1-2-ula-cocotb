#!/usr/bin/env python3
"""Testes cocotb para a ULA de 32 bits.

O control tem 4 bits. Os codigos com control(3) = '0' sao exatamente os
da versao antiga de 3 bits (control(2) seleciona aritmetica/logica),
por isso os testes originais continuam valendo sem alteracao:

    0000 / 0010 -> ADD
    0001 / 0011 -> SUB
    0100        -> AND
    0101        -> OR
    0110        -> NOR
    0111        -> XOR

Os codigos com control(3) = '1' sao as operacoes acrescentadas para o
conceito C:

    1000        -> SLT   (1 se A < B com sinal)
    1001        -> SLTU  (1 se A < B sem sinal)
    1010        -> SLL   (B deslocado a esquerda por A(4 downto 0))
    1011        -> SRL   (B deslocado a direita, logico)
    1100        -> SRA   (B deslocado a direita, aritmetico)
    1101        -> LUI   (B(15 downto 0) nos 16 bits altos)
    1110        -> PASSB (entrega B)

Nos deslocamentos o DADO entra por B e a QUANTIDADE por A(4 downto 0).
"""

import random

import cocotb
from cocotb.triggers import Timer

MASK = 0xFFFFFFFF
DELAY = 5  # ns, tempo para a logica combinacional estabilizar

ADD = 0b000
SUB = 0b001
ADD_ALT = 0b010
SUB_ALT = 0b011
AND = 0b100
OR = 0b101
NOR = 0b110
XOR = 0b111

SLT = 0b1000
SLTU = 0b1001
SLL = 0b1010
SRL = 0b1011
SRA = 0b1100
LUI = 0b1101
PASSB = 0b1110

ARITH = (ADD, SUB, ADD_ALT, SUB_ALT)

NAMES = {
    ADD: "ADD", SUB: "SUB", ADD_ALT: "ADD(alt)", SUB_ALT: "SUB(alt)",
    AND: "AND", OR: "OR", NOR: "NOR", XOR: "XOR",
    SLT: "SLT", SLTU: "SLTU", SLL: "SLL", SRL: "SRL", SRA: "SRA",
    LUI: "LUI", PASSB: "PASSB",
}


async def apply(dut, a, b, control):
    """Aplica os operandos e devolve o resultado ja como inteiro."""
    dut.A.value = a
    dut.B.value = b
    dut.control.value = control
    await Timer(DELAY, units="ns")
    return int(dut.result.value)


def to_signed(value):
    return value - (1 << 32) if value & 0x80000000 else value


def model(a, b, control):
    """Retorna (result, flag_neg, flag_zero, flag_overflow_ou_None)."""
    if control & 0b100:
        overflow = None
        if control == AND:
            result = a & b
        elif control == OR:
            result = a | b
        elif control == NOR:
            result = (~(a | b)) & MASK
        else:  # XOR
            result = a ^ b
    else:
        if control & 0b001:  # subtracao
            result = (a - b) & MASK
            overflow = to_signed(a) - to_signed(b) != to_signed(result)
        else:
            result = (a + b) & MASK
            overflow = to_signed(a) + to_signed(b) != to_signed(result)
        overflow = int(overflow)

    return result, (result >> 31) & 1, int(result == 0), overflow


async def check(dut, a, b, control):
    dut.A.value = a
    dut.B.value = b
    dut.control.value = control
    await Timer(DELAY, units="ns")

    exp_result, exp_neg, exp_zero, exp_ovf = model(a, b, control)

    ctx = f"{NAMES[control]} A=0x{a:08X} B=0x{b:08X} control={control:03b}"

    got = int(dut.result.value)
    assert got == exp_result, \
        f"{ctx}: result esperado 0x{exp_result:08X}, obtido 0x{got:08X}"

    got = int(dut.flag_neg.value)
    assert got == exp_neg, f"{ctx}: flag_neg esperado {exp_neg}, obtido {got}"

    got = int(dut.flag_zero.value)
    assert got == exp_zero, f"{ctx}: flag_zero esperado {exp_zero}, obtido {got}"

    if exp_ovf is not None:
        got = int(dut.flag_overflow.value)
        assert got == exp_ovf, \
            f"{ctx}: flag_overflow esperado {exp_ovf}, obtido {got}"


@cocotb.test()
async def test_soma(dut):
    """ADD com casos dirigidos e aleatorios."""
    casos = [
        (0x00000000, 0x00000000),
        (0x00000001, 0x00000001),
        (0x0000000F, 0x00000010),
        (0xFFFFFFFF, 0x00000001),  # resultado zero com carry
        (0x7FFFFFFF, 0x00000001),  # overflow positivo
        (0x80000000, 0xFFFFFFFF),  # overflow negativo
    ]
    for a, b in casos:
        await check(dut, a, b, ADD)

    for _ in range(50):
        await check(dut, random.randint(0, MASK), random.randint(0, MASK), ADD)


@cocotb.test()
async def test_subtracao(dut):
    """SUB com casos dirigidos e aleatorios."""
    casos = [
        (0x00000000, 0x00000000),
        (0x0000000A, 0x0000000A),  # resultado zero
        (0x00000005, 0x00000003),
        (0x00000003, 0x00000005),  # resultado negativo
        (0x7FFFFFFF, 0xFFFFFFFF),  # overflow positivo
        (0x80000000, 0x00000001),  # overflow negativo
    ]
    for a, b in casos:
        await check(dut, a, b, SUB)

    for _ in range(50):
        await check(dut, random.randint(0, MASK), random.randint(0, MASK), SUB)


@cocotb.test()
async def test_operacoes_logicas(dut):
    """AND, OR, NOR e XOR."""
    casos = [
        (0x00000000, 0x00000000),
        (0xFFFFFFFF, 0xFFFFFFFF),
        (0xFFFFFFFF, 0x00000000),
        (0xAAAAAAAA, 0x55555555),
        (0xDEADBEEF, 0x0F0F0F0F),
    ]
    for control in (AND, OR, NOR, XOR):
        for a, b in casos:
            await check(dut, a, b, control)

        for _ in range(25):
            await check(dut, random.randint(0, MASK), random.randint(0, MASK), control)


@cocotb.test()
async def test_control_alternativo(dut):
    """control(1) e don't care nas operacoes aritmeticas."""
    for control in (ADD_ALT, SUB_ALT):
        for _ in range(25):
            await check(dut, random.randint(0, MASK), random.randint(0, MASK), control)


@cocotb.test()
async def test_flags(dut):
    """Casos focados nas flags neg, zero e overflow."""
    casos = [
        # (a, b, control, neg, zero, overflow)
        (0x00000000, 0x00000000, ADD, 0, 1, 0),
        (0x00000001, 0xFFFFFFFF, ADD, 0, 1, 0),
        (0x00000000, 0x00000001, SUB, 1, 0, 0),
        (0x7FFFFFFF, 0x00000001, ADD, 1, 0, 1),
        (0x80000000, 0x00000001, SUB, 0, 0, 1),
        (0x40000000, 0x40000000, ADD, 1, 0, 1),
    ]
    for a, b, control, neg, zero, ovf in casos:
        dut.A.value = a
        dut.B.value = b
        dut.control.value = control
        await Timer(DELAY, units="ns")

        ctx = f"{NAMES[control]} A=0x{a:08X} B=0x{b:08X}"
        assert int(dut.flag_neg.value) == neg, f"{ctx}: flag_neg errada"
        assert int(dut.flag_zero.value) == zero, f"{ctx}: flag_zero errada"
        assert int(dut.flag_overflow.value) == ovf, f"{ctx}: flag_overflow errada"


# -------------------------------------------------------------------------
# operacoes acrescentadas para o conceito C
# -------------------------------------------------------------------------

@cocotb.test()
async def test_slt(dut):
    """SLT: comparacao COM sinal."""
    casos = [
        # (a, b, esperado)
        (0x00000000, 0x00000000, 0),   # iguais
        (0x00000001, 0x00000002, 1),   # 1 < 2
        (0x00000002, 0x00000001, 0),   # 2 > 1
        (0xFFFFFFFF, 0x00000001, 1),   # -1 < 1
        (0x00000001, 0xFFFFFFFF, 0),   # 1 > -1
        (0xFFFFFFFE, 0xFFFFFFFF, 1),   # -2 < -1
        # os casos que separam SLT de SLTU: extremos da faixa com sinal
        (0x80000000, 0x7FFFFFFF, 1),   # menor negativo < maior positivo
        (0x7FFFFFFF, 0x80000000, 0),   # maior positivo > menor negativo
        (0x80000000, 0x00000000, 1),   # menor negativo < 0
    ]
    for a, b, esperado in casos:
        got = await apply(dut, a, b, SLT)
        assert got == esperado, (
            f"SLT A=0x{a:08X} B=0x{b:08X}: esperado {esperado}, obtido {got}"
        )

    for _ in range(100):
        a = random.randint(0, MASK)
        b = random.randint(0, MASK)
        esperado = int(to_signed(a) < to_signed(b))
        got = await apply(dut, a, b, SLT)
        assert got == esperado, (
            f"SLT A=0x{a:08X} B=0x{b:08X}: esperado {esperado}, obtido {got}"
        )


@cocotb.test()
async def test_sltu(dut):
    """SLTU: comparacao SEM sinal."""
    casos = [
        (0x00000000, 0x00000000, 0),
        (0x00000001, 0x00000002, 1),
        (0x00000002, 0x00000001, 0),
        # aqui SLTU diverge de SLT: 0xFFFFFFFF e o MAIOR valor sem sinal
        (0xFFFFFFFF, 0x00000001, 0),
        (0x00000001, 0xFFFFFFFF, 1),
        (0x80000000, 0x7FFFFFFF, 0),
        (0x7FFFFFFF, 0x80000000, 1),
        (0x00000000, 0xFFFFFFFF, 1),
    ]
    for a, b, esperado in casos:
        got = await apply(dut, a, b, SLTU)
        assert got == esperado, (
            f"SLTU A=0x{a:08X} B=0x{b:08X}: esperado {esperado}, obtido {got}"
        )

    for _ in range(100):
        a = random.randint(0, MASK)
        b = random.randint(0, MASK)
        esperado = int(a < b)
        got = await apply(dut, a, b, SLTU)
        assert got == esperado, (
            f"SLTU A=0x{a:08X} B=0x{b:08X}: esperado {esperado}, obtido {got}"
        )


@cocotb.test()
async def test_sll(dut):
    """SLL: deslocamento logico a esquerda. Dado em B, quantidade em A."""
    for shamt in range(32):
        for b in (0x00000001, 0xFFFFFFFF, 0xDEADBEEF, 0x80000000):
            esperado = (b << shamt) & MASK
            got = await apply(dut, shamt, b, SLL)
            assert got == esperado, (
                f"SLL B=0x{b:08X} << {shamt}: "
                f"esperado 0x{esperado:08X}, obtido 0x{got:08X}"
            )


@cocotb.test()
async def test_srl(dut):
    """SRL: deslocamento logico a direita, entram zeros."""
    for shamt in range(32):
        for b in (0x80000000, 0xFFFFFFFF, 0xDEADBEEF, 0x00000001):
            esperado = (b & MASK) >> shamt
            got = await apply(dut, shamt, b, SRL)
            assert got == esperado, (
                f"SRL B=0x{b:08X} >> {shamt}: "
                f"esperado 0x{esperado:08X}, obtido 0x{got:08X}"
            )


@cocotb.test()
async def test_sra(dut):
    """SRA: deslocamento aritmetico, replica o bit de sinal."""
    for shamt in range(32):
        for b in (0x80000000, 0xFFFFFFFF, 0x7FFFFFFF, 0xDEADBEEF, 0x00000001):
            esperado = (to_signed(b) >> shamt) & MASK
            got = await apply(dut, shamt, b, SRA)
            assert got == esperado, (
                f"SRA B=0x{b:08X} >> {shamt}: "
                f"esperado 0x{esperado:08X}, obtido 0x{got:08X}"
            )


@cocotb.test()
async def test_shift_usa_so_5_bits_da_quantidade(dut):
    """A quantidade e A(4 downto 0): os bits altos de A sao ignorados."""
    b = 0xDEADBEEF
    for shamt in (0, 1, 7, 31):
        esperado = (b << shamt) & MASK
        # mesma quantidade, mas com lixo nos bits altos de A
        for sujo in (0x00000000, 0xFFFFFFE0, 0x12345600):
            a = (sujo & ~0x1F) | shamt
            got = await apply(dut, a & MASK, b, SLL)
            assert got == esperado, (
                f"SLL com A=0x{a & MASK:08X} (shamt efetivo {shamt}): "
                f"esperado 0x{esperado:08X}, obtido 0x{got:08X}"
            )


@cocotb.test()
async def test_lui(dut):
    """LUI: os 16 bits baixos de B vao para a parte alta do resultado."""
    casos = [
        (0x00000000, 0x00000000),
        (0x00001234, 0x12340000),
        (0x0000FFFF, 0xFFFF0000),
        (0x00008000, 0x80000000),
        # os 16 bits altos de B tem que ser ignorados
        (0xABCD1234, 0x12340000),
    ]
    for b, esperado in casos:
        got = await apply(dut, 0, b, LUI)
        assert got == esperado, (
            f"LUI B=0x{b:08X}: esperado 0x{esperado:08X}, obtido 0x{got:08X}"
        )


@cocotb.test()
async def test_passb(dut):
    """PASSB entrega B sem modificar, independente de A."""
    for _ in range(25):
        a = random.randint(0, MASK)
        b = random.randint(0, MASK)
        got = await apply(dut, a, b, PASSB)
        assert got == b, f"PASSB: esperado 0x{b:08X}, obtido 0x{got:08X}"


@cocotb.test()
async def test_flag_zero_vale_para_as_operacoes_novas(dut):
    """A flag zero e calculada sobre o resultado final, nao sobre a soma."""
    # SLT com resultado 0 (A >= B) tem que levantar zero
    await apply(dut, 5, 3, SLT)
    assert int(dut.flag_zero.value) == 1, "SLT que da 0 deveria ligar flag_zero"

    # SLT com resultado 1 nao
    await apply(dut, 3, 5, SLT)
    assert int(dut.flag_zero.value) == 0, "SLT que da 1 nao deveria ligar flag_zero"

    # SLL que zera o registrador
    await apply(dut, 31, 0x00000002, SLL)
    assert int(dut.flag_zero.value) == 1, "SLL que da 0 deveria ligar flag_zero"
