#!/usr/bin/env python3
"""Testes cocotb para a memoria de instrucoes (ROM).

O conteudo esperado NAO e escrito a mao aqui: ele e derivado do mesmo
arquivo .asm que gerou o pacote VHDL da ROM (ver o alvo 'rom-gen' da
Makefile). Assim trocar o programa da ROM nao quebra este teste, e o
teste continua provando o que importa -- que o que esta na ROM e
exatamente o que o montador produziu.

Qual .asm e esse vem da variavel de ambiente ROM_PROGRAM_NAME, que o
alvo 'rom' da Makefile define a partir do seu ROM_PROGRAM -- entao o
nome do programa existe em UM lugar so. O default abaixo serve apenas
para quem rodar o teste na mao.
"""

import os
import sys
from pathlib import Path

import cocotb
from cocotb.triggers import Timer

RAIZ = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(RAIZ / "tools"))

from asm import assemble  # noqa: E402

# o mesmo default da Makefile
PROGRAMA_PADRAO = "snake.asm"


def programa_esperado() -> list[int]:
    """Monta o .asm que deu origem ao conteudo da ROM."""
    nome = os.environ.get("ROM_PROGRAM_NAME", PROGRAMA_PADRAO)
    fonte = (RAIZ / "programs" / nome).read_text()
    return assemble(fonte).words


@cocotb.test()
async def test_rom_contem_o_programa_montado(dut):
    """Varre a ROM inteira e compara com o montador.

    Posicoes alem do fim do programa tem que ser zero: o pacote gerado
    preenche o resto com 'others => x"00000000"'.
    """
    esperado = programa_esperado()
    assert esperado, "o programa de referencia montou vazio"

    profundidade = 2 ** len(dut.addr)
    assert len(esperado) <= profundidade, (
        f"o programa tem {len(esperado)} palavras e a ROM so tem "
        f"{profundidade}"
    )

    for addr in range(profundidade):
        dut.addr.value = addr
        await Timer(1, units="ns")

        obtido = int(dut.data.value)
        alvo = esperado[addr] if addr < len(esperado) else 0

        assert obtido == alvo, (
            f"ROM[{addr}] (endereco de byte 0x{addr * 4:04X}): "
            f"esperado 0x{alvo:08X}, obtido 0x{obtido:08X}"
        )

    cocotb.log.info(
        f"ROM conferida: {len(esperado)} palavras de programa + "
        f"{profundidade - len(esperado)} palavras zeradas"
    )


@cocotb.test()
async def test_rom_e_puramente_combinacional(dut):
    """Sem clock: trocar o endereco muda o dado no mesmo instante."""
    esperado = programa_esperado()

    # dois enderecos com conteudo diferente
    a, b = 0, 1
    assert esperado[a] != esperado[b], (
        "o teste precisa de duas palavras diferentes no inicio do programa"
    )

    dut.addr.value = a
    await Timer(1, units="ns")
    assert int(dut.data.value) == esperado[a]

    dut.addr.value = b
    await Timer(1, units="ns")
    assert int(dut.data.value) == esperado[b], (
        "a ROM nao respondeu a mudanca de endereco sem clock"
    )
