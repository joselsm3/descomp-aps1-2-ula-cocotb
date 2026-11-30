#!/usr/bin/env python3
"""Testes cocotb do gerador pseudoaleatorio (conceito A).

O DUT e o periph_lfsr. Alem do comportamento de barramento, os testes
reimplementam o LFSR em Python e comparam valor por valor: e a unica
forma de garantir que os taps estao nas posicoes certas, porque um
conjunto de taps errado tambem produz numeros que "parecem"
aleatorios -- so que com periodo curto.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

CLOCK_NS = 40                 # 25 MHz

MASCARA = 0xFFFFFFFF


def avanca(estado: int) -> int:
    """O mesmo LFSR do VHDL, em Python.

    Taps 32, 22, 2, 1 -> indices 31, 21, 1, 0 do polinomio primitivo
    x^32 + x^22 + x^2 + x + 1.
    """
    bit = ((estado >> 31) ^ (estado >> 21) ^ (estado >> 1) ^ estado) & 1
    return ((estado << 1) | bit) & MASCARA


async def inicia(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, unit="ns").start())
    dut.sel.value = 0
    dut.we.value = 0
    dut.re.value = 0
    dut.data_in.value = 0
    dut.reset.value = 1
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.reset.value = 0
    await RisingEdge(dut.clk)


async def le(dut) -> int:
    """Uma leitura de verdade: re ativo, que AVANCA o gerador."""
    dut.sel.value = 1
    dut.re.value = 1
    await Timer(1, unit="ns")
    valor = int(dut.data_out.value)
    await RisingEdge(dut.clk)
    dut.re.value = 0
    dut.sel.value = 0
    await Timer(1, unit="ns")
    return valor


async def espia(dut) -> int:
    """Le sem avancar (re inativo), so para inspecionar o estado."""
    dut.sel.value = 1
    await Timer(1, unit="ns")
    valor = int(dut.data_out.value)
    dut.sel.value = 0
    await Timer(1, unit="ns")
    return valor


async def semeia(dut, valor: int):
    dut.sel.value = 1
    dut.data_in.value = valor
    dut.we.value = 1
    await RisingEdge(dut.clk)
    dut.we.value = 0
    dut.sel.value = 0
    await Timer(1, unit="ns")


@cocotb.test()
async def test_estado_inicial_nao_e_zero(dut):
    """Depois do reset o estado tem que ser diferente de zero.

    Zero e ABSORVENTE num LFSR: o XOR da realimentacao tambem da zero e
    o registrador fica preso para sempre. O sintoma, no jogo, e a comida
    nascendo sempre no mesmo lugar.
    """
    await inicia(dut)

    assert await espia(dut) != 0, "o LFSR nasceu travado em zero"


@cocotb.test()
async def test_ler_avanca_o_gerador(dut):
    """Duas leituras seguidas dao valores diferentes.

    E o que faz um sorteio custar UM lw. Se a leitura nao avancasse, o
    programa precisaria de um registrador de "avance agora" e de dois
    acessos por numero.
    """
    await inicia(dut)

    a = await le(dut)
    b = await le(dut)

    assert a != b, f"duas leituras deram o mesmo valor ({a:#010x})"


@cocotb.test()
async def test_sequencia_bate_com_o_modelo(dut):
    """Vinte valores conferidos contra o LFSR reimplementado em Python.

    Este e o teste que valida os TAPS. Taps errados tambem produzem
    numeros espalhados, que passariam em qualquer teste de "parece
    aleatorio"; o que eles nao fazem e bater com o polinomio
    primitivo -- e e o polinomio primitivo que garante o periodo de
    2^32 - 1.
    """
    await inicia(dut)

    esperado = await espia(dut)

    for i in range(20):
        valor = await le(dut)
        assert valor == esperado, (
            f"leitura {i}: o hardware deu {valor:#010x}, "
            f"o modelo esperava {esperado:#010x}"
        )
        esperado = avanca(esperado)


@cocotb.test()
async def test_semente_carrega_o_estado(dut):
    """Escrever carrega a semente, e a sequencia segue dela."""
    await inicia(dut)

    await semeia(dut, 0xDEADBEEF)
    assert await espia(dut) == 0xDEADBEEF, "a semente nao foi carregada"

    assert await le(dut) == 0xDEADBEEF
    assert await espia(dut) == avanca(0xDEADBEEF)


@cocotb.test()
async def test_semente_zero_e_substituida(dut):
    """Semear com zero carrega 1, nao zero.

    Zero travaria o gerador (ver test_estado_inicial_nao_e_zero). Um
    programa pode perfeitamente calcular uma semente que da zero, e o
    hardware nao pode aceitar.
    """
    await inicia(dut)

    await semeia(dut, 0)

    estado = await espia(dut)
    assert estado != 0, "a semente zero travou o gerador"
    assert estado == 1, f"esperado 1 no lugar do zero, veio {estado:#x}"

    # e continua andando normalmente
    a = await le(dut)
    b = await le(dut)
    assert a != b


@cocotb.test()
async def test_nao_avanca_sem_select(dut):
    """Sem sel, uma leitura de outro periferico nao pode consumir numero.

    re e o mesmo sinal para todos os perifericos: ele sobe em QUALQUER
    load. Se o LFSR avancasse sem checar sel, todo lw do programa --
    inclusive os da RAM -- gastaria um numero da sequencia.
    """
    await inicia(dut)

    antes = await espia(dut)

    dut.sel.value = 0
    dut.re.value = 1
    for _ in range(5):
        await RisingEdge(dut.clk)
    dut.re.value = 0
    await Timer(1, unit="ns")

    assert await espia(dut) == antes, (
        "o gerador avancou com re ativo mas sel inativo"
    )


@cocotb.test()
async def test_valores_cobrem_a_faixa_de_32_bits(dut):
    """Uma amostra de 200 leituras tem que usar os bits altos e baixos.

    Verificacao grosseira de sanidade: um gerador que so mexe nos bits
    baixos (ou que tem periodo curto) falha aqui. O Snake sorteia a
    posicao da comida com mascara nos bits baixos, mas um LFSR tem
    periodo longo em TODOS os bits -- diferente de um gerador
    congruencial linear, onde o bit 0 alterna 0,1,0,1 e os bits baixos
    sao praticamente previsiveis.
    """
    await inicia(dut)

    valores = [await le(dut) for _ in range(200)]

    assert len(set(valores)) == len(valores), (
        "houve repeticao em 200 leituras: o periodo e curto"
    )

    altos = {v >> 28 for v in valores}
    baixos = {v & 0xF for v in valores}

    assert len(altos) >= 10, f"os 4 bits altos so assumiram {len(altos)} valores"
    assert len(baixos) >= 10, f"os 4 bits baixos so assumiram {len(baixos)} valores"
