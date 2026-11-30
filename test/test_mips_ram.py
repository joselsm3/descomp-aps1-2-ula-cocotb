#!/usr/bin/env python3
"""Testes cocotb para a memoria de dados (RAM).

TIMING DESTA RAM (ver o cabecalho de src/mips_ram.vhd):
  - escrita na borda de SUBIDA, com BYTE ENABLES (we, 4 bits)
  - leitura na borda de DESCIDA

A leitura nao e mais assincrona porque um bloco M10K da FPGA nao tem
porta de leitura combinacional -- com leitura assincrona o Quartus
reportava "uninferred due to asynchronous read logic" e a memoria virava
32768 bits em LUTs. Por isso os testes abaixo sempre esperam uma borda
de descida depois de posicionar o endereco.

O reset tambem nao zera o conteudo, pelo mesmo motivo (M10K nao tem
reset de conteudo).
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge


def word_addr(byte_addr: int) -> int:
    return byte_addr >> 2


async def read_at(dut, addr: int) -> int:
    """Posiciona o endereco e devolve o dado capturado na borda de descida."""
    dut.addr.value = addr
    await FallingEdge(dut.clk)
    # o valor so fica estavel logo depois da borda
    await RisingEdge(dut.clk)
    return int(dut.data_out.value)


@cocotb.test()
async def test_mips_ram(dut):
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    # Estado inicial
    dut.reset.value = 0
    dut.we.value = 0
    dut.addr.value = 0
    dut.data_in.value = 0
    await RisingEdge(dut.clk)

    # Verifica que a RAM comeca zerada em alguns enderecos
    for a in [0, 4, 16, 252, 1020, 4092]:
        got = await read_at(dut, a)
        assert got == 0, f"addr=0x{a:08X}: esperado 0, obtido 0x{got:08X}"

    # Escreve alguns valores em enderecos diferentes
    tests = [
        (0x00000000, 0x12345678),
        (0x00000004, 0xDEADBEEF),
        (0x000000FC, 0xA5A5A5A5),
        (0x00000FFC, 0x0BADF00D),  # ultimo endereco da RAM (word-address 1023)
    ]

    for addr, data in tests:
        dut.addr.value = addr
        dut.data_in.value = data
        dut.we.value = 0b1111
        await RisingEdge(dut.clk)
        dut.we.value = 0

        got = await read_at(dut, addr)
        assert got == data, (
            f"write/read addr=0x{addr:08X}: esperado 0x{data:08X}, "
            f"obtido 0x{got:08X}"
        )

    # Confere que todos os valores continuam la (nenhuma escrita pisou na
    # outra)
    for addr, data in tests:
        got = await read_at(dut, addr)
        assert got == data, (
            f"releitura addr=0x{addr:08X}: esperado 0x{data:08X}, "
            f"obtido 0x{got:08X}"
        )

    # Confere que o enderecamento ignora os 2 bits menos significativos:
    # 0x00000000 e 0x00000003 mapeiam para a mesma palavra
    got = await read_at(dut, 0x00000003)
    assert got == 0x12345678, (
        f"enderecamento desalinhado: esperado 0x12345678, obtido 0x{got:08X}"
    )

    # Confere que escrita nao ocorre com we = 0000
    dut.addr.value = 0x00000004
    dut.data_in.value = 0xCAFEBABE
    dut.we.value = 0
    await RisingEdge(dut.clk)
    got = await read_at(dut, 0x00000004)
    assert got == 0xDEADBEEF, (
        f"write enable desligado: esperado 0xDEADBEEF, obtido 0x{got:08X}"
    )

    # A escrita vale na borda de subida e a leitura na de descida
    # seguinte, ou seja, lw enxerga um sw do ciclo anterior.
    dut.addr.value = 0x00000020
    dut.data_in.value = 0x5A5A5A5A
    dut.we.value = 0b1111
    await RisingEdge(dut.clk)
    dut.we.value = 0
    await FallingEdge(dut.clk)
    await RisingEdge(dut.clk)
    got = int(dut.data_out.value)
    assert got == 0x5A5A5A5A, (
        f"leitura na descida seguinte a escrita: esperado 0x5A5A5A5A, "
        f"obtido 0x{got:08X}"
    )

    # O reset NAO deve apagar o conteudo (ver o docstring do modulo).
    # Este teste existe para travar esse comportamento: se alguem voltar
    # a zerar o array no reset, a sintese volta a nao inferir M10K.
    dut.reset.value = 1
    await RisingEdge(dut.clk)
    dut.reset.value = 0
    for addr, data in tests:
        got = await read_at(dut, addr)
        assert got == data, (
            f"reset nao deve apagar addr=0x{addr:08X}: "
            f"esperado 0x{data:08X}, obtido 0x{got:08X}"
        )


@cocotb.test()
async def test_byte_enables(dut):
    """Cada bit de we escreve so o seu byte e preserva os outros.

    E o que permite sb e sh sem read-modify-write.
    """
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    dut.reset.value = 0
    dut.we.value = 0
    dut.addr.value = 0
    dut.data_in.value = 0
    await RisingEdge(dut.clk)

    ADDR = 0x00000080

    # parte de uma palavra conhecida
    dut.addr.value = ADDR
    dut.data_in.value = 0x11223344
    dut.we.value = 0b1111
    await RisingEdge(dut.clk)
    dut.we.value = 0

    got = await read_at(dut, ADDR)
    assert got == 0x11223344, f"escrita inicial: obtido 0x{got:08X}"

    # escreve SO o byte 0 (bits 7..0), o resto tem que ficar intacto
    dut.addr.value = ADDR
    dut.data_in.value = 0xFFFFFFAA
    dut.we.value = 0b0001
    await RisingEdge(dut.clk)
    dut.we.value = 0

    got = await read_at(dut, ADDR)
    assert got == 0x112233AA, (
        f"we=0001 deveria mudar so o byte 0: esperado 0x112233AA, "
        f"obtido 0x{got:08X}"
    )

    # so o byte 2 (bits 23..16)
    dut.addr.value = ADDR
    dut.data_in.value = 0x00BB0000
    dut.we.value = 0b0100
    await RisingEdge(dut.clk)
    dut.we.value = 0

    got = await read_at(dut, ADDR)
    assert got == 0x11BB33AA, (
        f"we=0100 deveria mudar so o byte 2: esperado 0x11BB33AA, "
        f"obtido 0x{got:08X}"
    )

    # a metade alta de uma vez (bytes 2 e 3)
    dut.addr.value = ADDR
    dut.data_in.value = 0xCCDD0000
    dut.we.value = 0b1100
    await RisingEdge(dut.clk)
    dut.we.value = 0

    got = await read_at(dut, ADDR)
    assert got == 0xCCDD33AA, (
        f"we=1100 deveria mudar a metade alta: esperado 0xCCDD33AA, "
        f"obtido 0x{got:08X}"
    )

    # a metade baixa
    dut.addr.value = ADDR
    dut.data_in.value = 0x0000EEFF
    dut.we.value = 0b0011
    await RisingEdge(dut.clk)
    dut.we.value = 0

    got = await read_at(dut, ADDR)
    assert got == 0xCCDDEEFF, (
        f"we=0011 deveria mudar a metade baixa: esperado 0xCCDDEEFF, "
        f"obtido 0x{got:08X}"
    )
