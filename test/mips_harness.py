#!/usr/bin/env python3
"""Infraestrutura comum aos testes do core do MIPS (mips_cpu).

O core expoe os barramentos de instrucao e de dados, entao aqui o
Python faz o papel das memorias:

  - ROM: combinacional. i_data acompanha i_addr.
  - RAM: dicionario de palavras. As escritas sao capturadas na borda de
    subida (quando d_we = '1') e d_rdata acompanha d_addr.

Isso permite montar um programa de duas ou tres instrucoes por teste,
sem gerar arquivo nem recompilar nada.

COMO OS REGISTRADORES SAO CONFERIDOS

Em vez de espiar dentro do banco de registradores (o que dependeria de
como o GHDL expoe sinais internos), o harness ACRESCENTA ao fim do
programa um 'sw' para cada registrador que o teste quer checar. Os
valores aparecem na memoria modelada em Python, pelo barramento
publico do core. E robusto e nao depende de hierarquia.
"""

import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))

from asm import assemble  # noqa: E402

MASK = 0xFFFFFFFF

# Onde o harness despeja os registradores conferidos. Fica bem longe do
# inicio da memoria para nao colidir com o que o programa usa.
DUMP_BASE = 0x00000400

CLOCK_NS = 10


def to_signed(value: int) -> int:
    return value - (1 << 32) if value & 0x80000000 else value


class Mips:
    """Envolve o DUT mips_cpu com as memorias modeladas em Python."""

    def __init__(self, dut):
        self.dut = dut
        self.imem: dict[int, int] = {}   # endereco de palavra -> instrucao
        self.dmem: dict[int, int] = {}   # endereco de palavra -> dado

    # -- memorias ---------------------------------------------------

    def load(self, words: list[int], base: int = 0) -> None:
        for i, w in enumerate(words):
            self.imem[(base >> 2) + i] = w & MASK

    def _fetch(self) -> int:
        try:
            addr = int(self.dut.i_addr.value)
        except ValueError:
            return 0  # i_addr ainda com X durante o reset
        return self.imem.get(addr >> 2, 0)

    def _dread(self) -> int:
        try:
            addr = int(self.dut.d_addr.value)
        except ValueError:
            return 0
        return self.dmem.get(addr >> 2, 0)

    async def _bus(self):
        """Emula as memorias: ROM combinacional e RAM de leitura rapida.

        Roda em paralelo com a simulacao, reavaliando a cada 1 ns. O
        clock tem 10 ns, entao os barramentos acompanham qualquer
        mudanca bem antes da proxima borda.
        """
        while True:
            self.dut.i_data.value = self._fetch()
            self.dut.d_rdata.value = self._dread()
            await Timer(1, units="ns")

    async def _writes(self):
        """Captura as escritas na memoria, na borda de subida.

        d_we tem um bit por byte da palavra (byte enables, conceito C+),
        entao a escrita e aplicada byte a byte: sb e sh so alteram os
        bytes habilitados e preservam os outros, igual a RAM em VHDL.
        """
        while True:
            await RisingEdge(self.dut.clk)
            try:
                we = int(self.dut.d_we.value)
            except ValueError:
                continue          # we ainda com X durante o reset
            if we == 0:
                continue

            waddr = int(self.dut.d_addr.value) >> 2
            wdata = int(self.dut.d_wdata.value) & MASK
            antigo = self.dmem.get(waddr, 0)

            novo = 0
            for i in range(4):
                faixa = 0xFF << (8 * i)
                fonte = wdata if (we >> i) & 1 else antigo
                novo |= fonte & faixa

            self.dmem[waddr] = novo

    # -- controle ---------------------------------------------------

    async def start(self):
        cocotb.start_soon(Clock(self.dut.clk, CLOCK_NS, units="ns").start())

        self.dut.reset.value = 1
        self.dut.i_data.value = 0
        self.dut.d_rdata.value = 0
        await Timer(1, units="ns")

        cocotb.start_soon(self._bus())
        cocotb.start_soon(self._writes())

        await RisingEdge(self.dut.clk)
        await FallingEdge(self.dut.clk)
        self.dut.reset.value = 0
        await RisingEdge(self.dut.clk)

    async def run_cycles(self, n: int):
        for _ in range(n):
            await RisingEdge(self.dut.clk)
        # deixa os sinais combinacionais assentarem
        await Timer(1, units="ns")


async def run_program(dut, source: str, check: list[str] | None = None,
                      max_cycles: int = 2000) -> dict:
    """Monta e executa um programa, devolvendo o estado observado.

    source     : assembly (o despejo final e acrescentado aqui)
    check      : registradores a conferir, ex. ["$t0", "$t1"]
    max_cycles : limite de seguranca contra laco infinito

    A execucao PARA sozinha quando todos os registradores pedidos ja
    foram despejados na memoria. Contar ciclos na mao nao serve: um
    programa com laco executa muito mais ciclos do que tem instrucoes,
    e um orcamento fixo faria o teste ler zeros sem que o processador
    tivesse qualquer problema.

    Retorna um dicionario com:
        "regs"   -> {nome_do_registrador: valor}
        "mem"    -> {endereco_de_byte: valor} escrito pelo programa
        "except" -> valor final do sinal except
    """
    check = check or []

    # acrescenta o despejo dos registradores conferidos
    dump = "\n".join(
        f"        sw {reg}, {DUMP_BASE + 4 * i}($zero)"
        for i, reg in enumerate(check)
    )
    full = f"{source}\n{dump}\n"

    prog = assemble(full)

    mips = Mips(dut)
    mips.load(prog.words)
    await mips.start()

    esperados = {(DUMP_BASE >> 2) + i for i in range(len(check))}

    if not esperados:
        # sem registradores a conferir nao ha como detectar o fim:
        # roda uma instrucao por ciclo, com folga
        await mips.run_cycles(len(prog.words) + 4)
    else:
        # roda ate o despejo completo (ou ate o limite de seguranca)
        for _ in range(max_cycles):
            await mips.run_cycles(1)
            if esperados <= mips.dmem.keys():
                break
        else:
            faltando = sorted(esperados - mips.dmem.keys())
            raise AssertionError(
                f"o programa nao terminou em {max_cycles} ciclos: "
                f"faltou despejar {len(faltando)} de {len(check)} "
                f"registradores ({check}). Possivel laco infinito."
            )

    # alguns ciclos de folga para os sinais assentarem
    await mips.run_cycles(2)

    regs = {
        reg: mips.dmem.get((DUMP_BASE >> 2) + i, 0)
        for i, reg in enumerate(check)
    }

    # memoria escrita pelo programa, fora da area de despejo
    mem = {
        waddr * 4: val
        for waddr, val in mips.dmem.items()
        if waddr < (DUMP_BASE >> 2)
    }

    # 'except' e palavra reservada do Python, entao a porta de mesmo
    # nome do VHDL so pode ser acessada por getattr
    exc = getattr(dut, "except")

    return {
        "regs": regs,
        "mem": mem,
        "except": int(exc.value),
    }
