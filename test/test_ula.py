#!/usr/bin/env python3
"""Testes cocotb para a ULA de 32 bits.

Codificacao do sinal control (control(2) seleciona aritmetica/logica):
    000 / 010 -> ADD
    001 / 011 -> SUB
    100       -> AND
    101       -> OR
    110       -> NOR
    111       -> XOR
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

ARITH = (ADD, SUB, ADD_ALT, SUB_ALT)

NAMES = {
    ADD: "ADD", SUB: "SUB", ADD_ALT: "ADD(alt)", SUB_ALT: "SUB(alt)",
    AND: "AND", OR: "OR", NOR: "NOR", XOR: "XOR",
}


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
