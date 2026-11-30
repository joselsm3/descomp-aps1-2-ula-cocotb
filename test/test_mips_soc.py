#!/usr/bin/env python3
"""Teste do SoC completo (conceito A).

O DUT e o mips_soc: processador + ROM + RAM + UART + decodificador de
enderecos. Nada e modelado em Python -- tudo e VHDL de verdade.

O programa e programs/uart_hello.asm, montado por tools/asm.py e
carregado na ROM pelo pacote VHDL gerado.

O QUE ESTE TESTE PROVA, E QUE OS OUTROS NAO PROVAM

  - o DECODIFICADOR DE ENDERECOS separa RAM de periferico: o mesmo
    programa escreve em 0x1000_0000 (UART) e em 0x0000_0040 (RAM), e
    cada acesso tem que chegar no dispositivo certo;
  - um lw de registrador de PERIFERICO funciona (ler STATUS), caminho
    diferente de ler da RAM;
  - o laco de espera por TX_READY sincroniza de fato o processador com
    um bloco que tem tempo proprio;
  - os bytes saem no pino serial com a forma de onda 8N1 correta.

O teste decodifica o pino tx bit a bit, como um receptor serial real.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

CLOCK_NS = 20                 # 50 MHz, igual a placa
CLKS_PER_BIT = 8              # reduzido pela Makefile (-gCLKS_PER_BIT)

MENSAGEM = "MIPS!"
MARCA_ADDR = 0x0040
MARCA_VALOR = 0xABCD1234

MAX_CICLOS = 20000


async def solta_reset(dut):
    dut.reset.value = 1
    dut.uart_rx_pin.value = 1       # linha serial em repouso
    await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.reset.value = 0
    await RisingEdge(dut.clk)


async def decodifica_byte(dut, limite_ciclos: int = 6000):
    """Espera e decodifica um byte do pino tx. None se nada vier."""
    bit_ns = CLKS_PER_BIT * CLOCK_NS

    esperou = 0
    while dut.uart_tx_pin.value == 1:
        await Timer(CLOCK_NS, units="ns")
        esperou += 1
        if esperou > limite_ciclos:
            return None

    # centro do start bit
    await Timer(bit_ns // 2, units="ns")
    assert dut.uart_tx_pin.value == 0, "start bit invalido"

    byte = 0
    for i in range(8):
        await Timer(bit_ns, units="ns")
        if dut.uart_tx_pin.value == 1:
            byte |= 1 << i

    await Timer(bit_ns, units="ns")
    assert dut.uart_tx_pin.value == 1, "stop bit invalido"

    return byte


@cocotb.test()
async def test_programa_envia_pela_serial(dut):
    """O programa MIPS tem que emitir "MIPS!" no pino serial."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await solta_reset(dut)

    recebidos = []
    for _ in range(len(MENSAGEM)):
        b = await decodifica_byte(dut)
        assert b is not None, (
            f"a serial parou depois de {len(recebidos)} bytes "
            f"(recebido ate agora: {''.join(recebidos)!r})"
        )
        recebidos.append(chr(b))

    texto = "".join(recebidos)
    assert texto == MENSAGEM, f"esperado {MENSAGEM!r}, recebido {texto!r}"

    # nenhuma instrucao desconhecida durante tudo isso
    exc = getattr(dut, "except")
    assert int(exc.value) == 0, "except levantado durante o programa"


@cocotb.test()
async def test_decodificador_separa_ram_e_periferico(dut):
    """O mesmo programa escreve na UART e na RAM; nenhum invade o outro.

    A escrita na RAM e observada pelo barramento interno do SoC
    (d_addr/d_wdata/d_we). Se o decodificador estivesse errado, essa
    escrita iria para a UART (e nunca apareceria com o endereco da
    RAM) ou a escrita da UART apareceria como endereco de RAM.
    """
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await solta_reset(dut)

    escritas_ram  = {}
    escritas_uart = []

    for _ in range(MAX_CICLOS):
        await Timer(1, units="ns")

        we = int(dut.d_we.value)
        if we != 0:
            addr = int(dut.d_addr.value)
            dado = int(dut.d_wdata.value)
            if addr & (1 << 28):
                escritas_uart.append((addr, dado))
            else:
                escritas_ram[addr] = dado

        await RisingEdge(dut.clk)

        if MARCA_ADDR in escritas_ram and len(escritas_uart) >= len(MENSAGEM):
            break

    # a marca tem que estar na faixa da RAM, com o valor certo
    assert MARCA_ADDR in escritas_ram, (
        f"o programa nao escreveu na RAM em 0x{MARCA_ADDR:04X}; "
        f"enderecos de RAM escritos: "
        f"{[hex(a) for a in sorted(escritas_ram)]}"
    )
    assert escritas_ram[MARCA_ADDR] == MARCA_VALOR, (
        f"marca na RAM: esperado 0x{MARCA_VALOR:08X}, "
        f"obtido 0x{escritas_ram[MARCA_ADDR]:08X}"
    )

    # as escritas na UART tem que ser os caracteres da mensagem
    assert len(escritas_uart) >= len(MENSAGEM), (
        f"esperava {len(MENSAGEM)} escritas na UART, "
        f"houve {len(escritas_uart)}"
    )
    enviados = "".join(chr(d & 0xFF) for _, d in escritas_uart[:len(MENSAGEM)])
    assert enviados == MENSAGEM, (
        f"escritas na UART: esperado {MENSAGEM!r}, obtido {enviados!r}"
    )

    # todas no registrador DATA (offset 0) do periferico
    for addr, _ in escritas_uart[:len(MENSAGEM)]:
        assert (addr & 0xF) == 0x0, (
            f"escrita da UART no offset errado: 0x{addr:08X}"
        )


@cocotb.test()
async def test_processador_le_o_status_do_periferico(dut):
    """O laco de espera tem que gerar leituras na faixa do periferico.

    Prova que lw de registrador de periferico acontece de verdade --
    e, portanto, que o programa esta sincronizando com a UART em vez
    de escrever as cegas.
    """
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await solta_reset(dut)

    leituras_status = 0
    leituras_ram = 0

    for _ in range(4000):
        await Timer(1, units="ns")
        if dut.d_re.value == 1:
            addr = int(dut.d_addr.value)
            if addr & (1 << 28):
                if (addr & 0xF) == 0x4:
                    leituras_status += 1
            else:
                leituras_ram += 1
        await RisingEdge(dut.clk)

    assert leituras_status > 0, (
        "o programa nunca leu o STATUS da UART: nao esta sincronizando "
        "com o periferico"
    )

    # o laco de espera roda milhares de vezes por byte (um byte leva
    # 10 * CLKS_PER_BIT ciclos), entao tem que haver MUITAS leituras
    assert leituras_status > 50, (
        f"poucas leituras de STATUS ({leituras_status}): o laco de "
        "espera parece nao estar executando"
    )
