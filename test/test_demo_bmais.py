#!/usr/bin/env python3
"""O programa de demonstracao dos conceitos C a B+, no processador completo.

O DUT e o mips_word_toplevel: o core ligado a ROM e a RAM de VERDADE em
VHDL, sem nada modelado em Python, e sem periferico nenhum -- que e
exatamente o escopo do conceito B+.

O programa e programs/demo_bmais.asm. Ele exercita todos os grupos de
instrucao exigidos ate o B+ e grava cada resultado num endereco
conhecido da RAM; este teste confere valor por valor.

COMO O ESTADO FINAL E OBSERVADO

O VPI do GHDL nao expoe arrays compostos, entao a RAM nao pode ser lida
por dentro. O teste ESPIONA O BARRAMENTO (d_addr, d_wdata, d_we) e
reconstroi o que o processador escreveu -- pelo caminho real, com a RAM
de verdade no meio. E a mesma tecnica de test_mips_programa.py.

POR QUE OS VALORES ESPERADOS SAO FIXOS E CALCULADOS A MAO

Nenhum deles depende de temporizacao, de ordem de escrita ou do estado
inicial da memoria. Sao consequencias aritmeticas das instrucoes. Se
um bater errado, a instrucao correspondente esta errada -- nao o teste.

Os valores estao justificados um a um na tabela abaixo, porque um
numero magico sem explicacao e inverificavel: quem for conferir precisa
poder refazer a conta.
"""

import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))

CLOCK_NS = 10
MAX_CICLOS = 300_000

# ---------------------------------------------------------------------
# resultados esperados: endereco -> (valor, instrucoes exercitadas, conta)
#
# Os enderecos sao os .equ de programs/demo_bmais.asm.
# ---------------------------------------------------------------------
ESPERADO = {
    0x200: (0x00375F00, "jal/jr + pilha + mult",
            "fatorial(10) = 3.628.800"),

    0x204: (0x01020304, "lb/sb (bubble sort)",
            "7 3 9 1 8 2 5 4 ordenado -> os 4 primeiros bytes sao 1 2 3 4"),
    0x208: (0x05070809, "lb/sb (bubble sort)",
            "os 4 ultimos bytes ordenados sao 5 7 8 9"),

    0x20C: (0x12345000, "mult + mflo",
            "0x12345 * 0x1000, produto que cabe inteiro em LO"),
    0x210: (0x3FFFFFFF, "mult + mfhi",
            "0x7FFFFFFF ao quadrado = 0x3FFFFFFF_00000001, HI = 0x3FFFFFFF"),

    0x214: (0xFFFFFFFE, "multu + mfhi",
            "SEM sinal: (2^32-1)^2 = 0xFFFFFFFE_00000001, HI = 0xFFFFFFFE"),
    0x218: (0x00000001, "multu + mflo",
            "o LO do mesmo produto"),
    0x21C: (0x00000000, "mult + mfhi",
            "COM sinal 0xFFFFFFFF e -1, e (-1)*(-1) = 1: HI = 0. "
            "E o caso que SEPARA mult de multu -- mesmo LO, HI diferente"),

    0x220: (0xCAFE0001, "mthi + mfhi",
            "HI escrito pelo banco, nao pelo multiplicador"),
    0x224: (0xBEEF0002, "mtlo + mflo",
            "LO escrito pelo banco"),

    0x228: (0x000000F0, "sllv",
            "0x0000000F << 4, com a quantidade vinda de um REGISTRADOR"),
    0x22C: (0x08000000, "srlv",
            "0x80000000 >> 4 logico: entram zeros"),
    0x230: (0xF8000000, "srav",
            "0x80000000 >> 4 aritmetico: replica o bit de sinal"),

    0x234: (0x00000A65, "bltz/bgez/blez/bgtz",
            "tabela verdade dos 12 casos (-1, 0, 1 x 4 branches) = "
            "1010 0110 0101"),

    0x238: (0x00000001, "jalr",
            "a rotina alvo rodou e o programa voltou dela"),

    0x23C: (0xFFFFFFFF, "lb",
            "0xFF lido COM sinal vira -1"),
    0x240: (0x000000FF, "lbu",
            "o mesmo byte lido SEM sinal"),
    0x244: (0xFFFF8000, "lh",
            "0x8000 lido COM sinal"),
    0x248: (0x00008000, "lhu",
            "o mesmo halfword lido SEM sinal"),

    0x24C: (0x00B2B2B2, "—",
            "marca de que o programa chegou ao fim sem travar"),
}

ENDERECO_FIM = 0x24C


@cocotb.test()
async def test_demo_cobre_de_c_ate_bmais(dut):
    """Roda o programa inteiro e confere os 20 resultados."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())

    dut.reset.value = 1
    await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.reset.value = 0
    await RisingEdge(dut.clk)

    escritas: dict[int, int] = {}
    exc = getattr(dut, "except")

    ciclos = 0
    for ciclos in range(MAX_CICLOS):
        await Timer(1, units="ns")

        if int(dut.d_we.value) != 0:
            escritas[int(dut.d_addr.value)] = int(dut.d_wdata.value)

        assert int(exc.value) == 0, (
            f"except subiu no ciclo {ciclos} (PC = "
            f"{int(dut.pc_debug.value):#010x}): o programa usou uma "
            "instrucao que o decoder nao implementa"
        )

        await RisingEdge(dut.clk)

        if ENDERECO_FIM in escritas:
            break
    else:
        escritos = sorted(escritas)
        raise AssertionError(
            f"o programa nao chegou ao fim em {MAX_CICLOS} ciclos; "
            f"escreveu em {[hex(a) for a in escritos]}"
        )

    dut._log.info(f"programa terminou em {ciclos} ciclos")

    # --- confere cada resultado --------------------------------------
    falhas = []
    for addr, (valor, instrucoes, conta) in sorted(ESPERADO.items()):
        if addr not in escritas:
            falhas.append(
                f"  {addr:#05x}  NAO FOI ESCRITO   ({instrucoes}) -- {conta}"
            )
            continue
        obtido = escritas[addr]
        if obtido != valor:
            falhas.append(
                f"  {addr:#05x}  esperado {valor:#010x}, obtido {obtido:#010x}"
                f"   ({instrucoes}) -- {conta}"
            )

    assert not falhas, (
        f"{len(falhas)} de {len(ESPERADO)} resultados errados:\n"
        + "\n".join(falhas)
    )


@cocotb.test()
async def test_o_bubble_sort_escreveu_byte_a_byte(dut):
    """As trocas do sort tem que sair como escritas de UM byte.

    Confere que o programa de fato usa byte enables, e nao
    read-modify-write disfarcado: uma escrita no array com os quatro
    byte enables ativos significaria que a palavra inteira foi
    reescrita, e os bytes vizinhos teriam sido destruidos e repostos --
    o que funcionaria, mas nao exercitaria o conceito C+.

    Tambem e o teste que pegaria byte enables ligados ao byte errado:
    nesse caso o array sairia desordenado e o teste acima falharia, mas
    sem dizer por que.
    """
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())

    dut.reset.value = 1
    await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.reset.value = 0
    await RisingEdge(dut.clk)

    ARRAY_INI, ARRAY_FIM = 0x100, 0x108

    escritas_no_array = []
    largura_cheia = 0

    for _ in range(MAX_CICLOS):
        await Timer(1, units="ns")

        we = int(dut.d_we.value)
        if we != 0:
            addr = int(dut.d_addr.value)
            if ARRAY_INI <= addr < ARRAY_FIM:
                escritas_no_array.append((addr, we))
                if we == 0xF:
                    largura_cheia += 1
            if addr == ENDERECO_FIM:
                break

        await RisingEdge(dut.clk)

    assert escritas_no_array, "ninguem escreveu no array de bytes"

    assert largura_cheia == 0, (
        f"{largura_cheia} escritas no array usaram os 4 byte enables: "
        "isso e escrita de palavra, nao de byte"
    )

    # todas de um byte so: exatamente um bit de we ativo
    for addr, we in escritas_no_array:
        assert bin(we).count("1") == 1, (
            f"escrita em {addr:#05x} com we={we:#06b}: "
            "um sb tem que ativar um unico byte enable"
        )

    # e o byte enable tem que corresponder aos 2 bits baixos do endereco
    for addr, we in escritas_no_array:
        esperado = 1 << (addr & 0x3)
        assert we == esperado, (
            f"escrita no endereco {addr:#05x} (byte {addr & 0x3} da "
            f"palavra) ativou we={we:#06b}, esperado {esperado:#06b}"
        )

    dut._log.info(
        f"{len(escritas_no_array)} escritas de byte no array, "
        "todas com um unico byte enable"
    )
