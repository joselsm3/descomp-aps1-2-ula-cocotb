#!/usr/bin/env python3
"""Teste do PROCESSADOR COMPLETO rodando um programa MIPS real.

Diferente de test_mips_cpu.py, aqui o DUT e o mips_word_toplevel: o
core ligado a ROM e a RAM de VERDADE em VHDL, sem nada modelado em
Python. O programa vem de programs/fibonacci.asm, montado por
tools/asm.py e carregado na ROM pelo pacote VHDL gerado.

Cobre o requisito "o processador completo e testado com pelo menos um
programa MIPS real, com checagem do estado final".

COMO O ESTADO FINAL E OBSERVADO

O VPI do GHDL 2.0 nao expoe sinais internos de tipo array composto:
nem mips_ram.memRAM nem mips_rom.memROM aparecem na hierarquia (so as
instancias e os sinais escalares/vetoriais). Entao nao da para ler o
array da memoria por dentro.

A solucao usada aqui e melhor mesmo assim: o teste ESPIONA O
BARRAMENTO de dados do toplevel (d_addr, d_wdata, d_we), que esta
visivel, e reconstroi tudo que o processador escreveu na memoria. Em
vez de olhar o conteudo do array, verifica-se o que o processador
efetivamente fez, pelo caminho real -- se a RAM estivesse ligada
errado, este teste pegaria.

O conteudo da ROM e conferido do mesmo jeito, pelo par i_addr/i_data
observado durante a execucao.
"""

import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))

from asm import assemble  # noqa: E402

CLOCK_NS = 10
MAX_CYCLES = 5000

# enderecos definidos nos .equ de programs/fibonacci.asm
FIB_BASE = 0x0000
N = 12
RESULT = 0x0100
CHECK = 0x0104

FIB_ESPERADO = [0, 1, 1, 2, 3, 5, 8, 13, 21, 34, 55, 89]
SOMA_ESPERADA = 232
CHECK_ESPERADO = 0x00ABC000


@cocotb.test()
async def test_programa_fibonacci(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())

    dut.reset.value = 1
    await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.reset.value = 0
    await RisingEdge(dut.clk)

    # estado reconstruido a partir do barramento
    escritas: dict[int, int] = {}     # endereco de byte -> ultimo valor escrito
    buscadas: dict[int, int] = {}     # endereco de byte -> instrucao lida

    pc_anterior = -1
    repeticoes = 0
    ciclos = 0

    while ciclos < MAX_CYCLES:
        # antes da borda: registra a instrucao buscada neste ciclo e
        # uma escrita, se houver (d_we vale no instante da borda)
        await Timer(1, units="ns")
        i_addr = int(dut.i_addr.value)
        buscadas[i_addr] = int(dut.i_data.value)

        # d_we tem um bit por byte (byte enables). O programa de teste
        # so usa sw, entao basta registrar quando a palavra inteira e
        # escrita; um we parcial indicaria sb/sh, que este programa nao
        # usa.
        we = int(dut.d_we.value)
        if we == 0b1111:
            escritas[int(dut.d_addr.value)] = int(dut.d_wdata.value)

        await RisingEdge(dut.clk)
        ciclos += 1

        # o programa termina em 'fim: j fim', entao o PC trava num
        # endereco. Detectar isso e mais confiavel que contar ciclos.
        if i_addr == pc_anterior:
            repeticoes += 1
            if repeticoes >= 5:
                break
        else:
            repeticoes = 0
            pc_anterior = i_addr

    assert ciclos < MAX_CYCLES, (
        f"o programa nao chegou ao laco final em {MAX_CYCLES} ciclos "
        f"(PC = 0x{pc_anterior:08X})"
    )

    cocotb.log.info(
        f"programa terminou em {ciclos} ciclos, "
        f"PC final = 0x{pc_anterior:08X}, "
        f"{len(escritas)} enderecos escritos"
    )

    # ---------------------------------------------------------------
    # nenhuma instrucao do programa deveria ser desconhecida
    # ---------------------------------------------------------------
    exc = getattr(dut, "except")
    assert int(exc.value) == 0, "except levantado durante o programa"

    # ---------------------------------------------------------------
    # a ROM tem que ter entregue exatamente o programa montado
    # ---------------------------------------------------------------
    src = (Path(__file__).resolve().parent.parent
           / "programs" / "fibonacci.asm").read_text()
    prog = assemble(src)

    assert buscadas, "nenhuma instrucao foi buscada"
    for addr, lida in sorted(buscadas.items()):
        idx = addr >> 2
        esperada = prog.words[idx] if idx < len(prog.words) else 0
        assert lida == esperada, (
            f"instrucao buscada em 0x{addr:08X}: "
            f"esperada 0x{esperada:08X}, lida 0x{lida:08X}"
        )

    # ---------------------------------------------------------------
    # a sequencia de Fibonacci escrita na memoria
    # ---------------------------------------------------------------
    for i, esperado in enumerate(FIB_ESPERADO):
        addr = FIB_BASE + 4 * i
        assert addr in escritas, (
            f"fib({i}): o programa nunca escreveu em 0x{addr:04X}"
        )
        got = escritas[addr]
        assert got == esperado, (
            f"fib({i}) em 0x{addr:04X}: esperado {esperado}, obtido {got}"
        )

    # ---------------------------------------------------------------
    # a soma devolvida por soma_vetor (chamada via jal, retorno via jr)
    # ---------------------------------------------------------------
    assert RESULT in escritas, "o programa nunca escreveu o resultado da soma"
    got = escritas[RESULT]
    assert got == SOMA_ESPERADA, (
        f"soma em 0x{RESULT:04X}: esperado {SOMA_ESPERADA}, obtido {got}"
    )

    # ---------------------------------------------------------------
    # a assinatura montada com andi/srl/ori/sll
    # ---------------------------------------------------------------
    assert CHECK in escritas, "o programa nunca escreveu a assinatura"
    got = escritas[CHECK]
    assert got == CHECK_ESPERADO, (
        f"assinatura em 0x{CHECK:04X}: esperado 0x{CHECK_ESPERADO:08X}, "
        f"obtido 0x{got:08X}"
    )

    # ---------------------------------------------------------------
    # o programa nao deveria escrever em mais nada alem do previsto
    # ---------------------------------------------------------------
    previstos = {FIB_BASE + 4 * i for i in range(N)} | {RESULT, CHECK}
    inesperados = set(escritas) - previstos
    assert not inesperados, (
        "o programa escreveu em enderecos nao previstos: "
        + ", ".join(f"0x{a:04X}" for a in sorted(inesperados))
    )


@cocotb.test()
async def test_lw_le_de_volta_o_que_foi_escrito(dut):
    """Prova que a RAM em VHDL guarda e devolve os dados de verdade.

    O teste anterior espiona as escritas; este confere o caminho de
    LEITURA. soma_vetor so chega em 232 se os 12 lw tiverem lido da RAM
    os valores que os 12 sw gravaram -- ou seja, o valor correto da soma
    ja prova o caminho de leitura. Aqui registramos isso explicitamente
    observando que houve leituras (d_re) durante a execucao.
    """
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())

    dut.reset.value = 1
    await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.reset.value = 0
    await RisingEdge(dut.clk)

    leituras = 0
    pc_anterior = -1
    repeticoes = 0

    for _ in range(MAX_CYCLES):
        await Timer(1, units="ns")
        if dut.d_re.value == 1:
            leituras += 1
        pc = int(dut.i_addr.value)
        await RisingEdge(dut.clk)

        if pc == pc_anterior:
            repeticoes += 1
            if repeticoes >= 5:
                break
        else:
            repeticoes = 0
            pc_anterior = pc

    # o programa faz N leituras dentro de soma_vetor
    assert leituras >= N, (
        f"esperava pelo menos {N} leituras de memoria, contei {leituras}"
    )
