#!/usr/bin/env python3
"""Testes cocotb do periferico UART (conceito A).

O DUT e o mips_uart, ou seja, o periferico completo: os dois
controladores seriais mais os registradores memory-mapped.

Os testes nao confiam em sinais internos: eles DECODIFICAM a forma de
onda do pino tx bit a bit (start, 8 bits de dados, stop) e GERAM a
forma de onda no pino rx do mesmo jeito. Ou seja, verificam o
protocolo de verdade, com a temporizacao real.

Para a simulacao nao ficar lenta, CLKS_PER_BIT e reduzido (ver
CLKS_PER_BIT abaixo e o alvo 'uart' da Makefile): o protocolo e o
mesmo, so o periodo de bit e mais curto.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

CLOCK_NS = 20                 # 50 MHz, igual a placa
CLKS_PER_BIT = 8              # reduzido para a simulacao ser rapida

# offsets dos registradores
REG_DATA = 0x0
REG_STATUS = 0x4
REG_CTRL = 0x8

# bits de STATUS
TX_READY = 0x1
RX_VALID = 0x2
RX_OVERRUN = 0x4


async def reset_dut(dut):
    dut.reset.value = 1
    dut.sel.value = 0
    dut.we.value = 0
    dut.re.value = 0
    dut.addr.value = 0
    dut.data_in.value = 0
    dut.uart_rx_pin.value = 1      # linha em repouso
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.reset.value = 0
    await RisingEdge(dut.clk)


async def bus_write(dut, addr: int, data: int):
    """Uma escrita no barramento, igual ao que o sw do MIPS gera."""
    dut.sel.value = 1
    dut.addr.value = addr
    dut.data_in.value = data
    dut.we.value = 1
    await RisingEdge(dut.clk)
    dut.we.value = 0
    dut.sel.value = 0
    await Timer(1, units="ns")


async def bus_read(dut, addr: int, consome: bool = False) -> int:
    """Uma leitura no barramento.

    consome=True simula um lw de verdade (re ativo), que para o
    registrador DATA tem o efeito colateral de consumir o byte.
    """
    dut.sel.value = 1
    dut.addr.value = addr
    dut.re.value = 1 if consome else 0
    await Timer(1, units="ns")
    valor = int(dut.data_out.value)
    if consome:
        await RisingEdge(dut.clk)
    dut.re.value = 0
    dut.sel.value = 0
    await Timer(1, units="ns")
    return valor


async def envia_para_o_dut(dut, byte: int):
    """Gera no pino rx a forma de onda 8N1 de um byte."""
    bit_ns = CLKS_PER_BIT * CLOCK_NS

    dut.uart_rx_pin.value = 0                      # start
    await Timer(bit_ns, units="ns")

    for i in range(8):                             # dados, LSB primeiro
        dut.uart_rx_pin.value = (byte >> i) & 1
        await Timer(bit_ns, units="ns")

    dut.uart_rx_pin.value = 1                      # stop
    await Timer(bit_ns, units="ns")


async def recebe_do_dut(dut) -> int:
    """Decodifica do pino tx a forma de onda 8N1 de um byte."""
    bit_ns = CLKS_PER_BIT * CLOCK_NS

    # espera o start bit (linha cai)
    limite = 0
    while dut.uart_tx_pin.value == 1:
        await Timer(CLOCK_NS, units="ns")
        limite += 1
        assert limite < 2000, "o transmissor nunca comecou a enviar"

    # vai para o meio do start bit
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


# -------------------------------------------------------------------------
# transmissao
# -------------------------------------------------------------------------

@cocotb.test()
async def test_tx_envia_um_byte(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await reset_dut(dut)

    # em repouso o transmissor tem que estar pronto
    status = await bus_read(dut, REG_STATUS)
    assert status & TX_READY, "TX_READY deveria estar ligado em repouso"

    enviado = 0x41  # 'A'
    await bus_write(dut, REG_DATA, enviado)

    recebido = await recebe_do_dut(dut)
    assert recebido == enviado, (
        f"esperado 0x{enviado:02X}, decodificado 0x{recebido:02X}"
    )


@cocotb.test()
async def test_tx_ready_baixa_durante_o_envio(dut):
    """O programa MIPS depende desse bit para nao atropelar o envio."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await reset_dut(dut)

    await bus_write(dut, REG_DATA, 0x55)

    # logo apos disparar, o transmissor esta ocupado
    status = await bus_read(dut, REG_STATUS)
    assert not (status & TX_READY), (
        "TX_READY deveria estar em 0 durante a transmissao"
    )

    await recebe_do_dut(dut)

    # alguns ciclos para a maquina voltar a IDLE
    for _ in range(CLKS_PER_BIT * 2):
        await RisingEdge(dut.clk)

    status = await bus_read(dut, REG_STATUS)
    assert status & TX_READY, "TX_READY deveria voltar a 1 apos o envio"


@cocotb.test()
async def test_tx_varios_bytes_em_sequencia(dut):
    """Respeitando TX_READY, varios bytes saem na ordem certa."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await reset_dut(dut)

    mensagem = [0x4D, 0x49, 0x50, 0x53]   # "MIPS"

    for esperado in mensagem:
        # espera o transmissor liberar, como o programa MIPS faz
        while True:
            status = await bus_read(dut, REG_STATUS)
            if status & TX_READY:
                break
            await RisingEdge(dut.clk)

        await bus_write(dut, REG_DATA, esperado)
        recebido = await recebe_do_dut(dut)
        assert recebido == esperado, (
            f"esperado 0x{esperado:02X}, decodificado 0x{recebido:02X}"
        )


@cocotb.test()
async def test_tx_padroes_de_bits_dificeis(dut):
    """Bytes que pegam erro de ordem de bits ou de borda."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await reset_dut(dut)

    for valor in (0x00, 0xFF, 0x01, 0x80, 0xAA, 0x55):
        while True:
            status = await bus_read(dut, REG_STATUS)
            if status & TX_READY:
                break
            await RisingEdge(dut.clk)

        await bus_write(dut, REG_DATA, valor)
        recebido = await recebe_do_dut(dut)
        assert recebido == valor, (
            f"esperado 0x{valor:02X}, decodificado 0x{recebido:02X}"
        )


# -------------------------------------------------------------------------
# recepcao
# -------------------------------------------------------------------------

@cocotb.test()
async def test_rx_recebe_um_byte(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await reset_dut(dut)

    status = await bus_read(dut, REG_STATUS)
    assert not (status & RX_VALID), "RX_VALID nao deveria estar ligado ainda"

    await envia_para_o_dut(dut, 0x7E)

    # alguns ciclos para o buffer registrar
    for _ in range(4):
        await RisingEdge(dut.clk)

    status = await bus_read(dut, REG_STATUS)
    assert status & RX_VALID, "RX_VALID deveria ligar depois de receber"

    valor = await bus_read(dut, REG_DATA, consome=True)
    assert valor == 0x7E, f"esperado 0x7E, obtido 0x{valor:02X}"


@cocotb.test()
async def test_ler_data_consome_o_byte(dut):
    """Ler DATA baixa RX_VALID: o dado nao fica disponivel duas vezes."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await reset_dut(dut)

    await envia_para_o_dut(dut, 0x33)
    for _ in range(4):
        await RisingEdge(dut.clk)

    assert (await bus_read(dut, REG_STATUS)) & RX_VALID

    await bus_read(dut, REG_DATA, consome=True)

    status = await bus_read(dut, REG_STATUS)
    assert not (status & RX_VALID), (
        "RX_VALID deveria baixar depois da leitura de DATA"
    )


@cocotb.test()
async def test_rx_varios_bytes(dut):
    """Lendo entre as chegadas, nenhum byte e perdido."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await reset_dut(dut)

    for esperado in (0x48, 0x65, 0x6C, 0x6C, 0x6F):   # "Hello"
        await envia_para_o_dut(dut, esperado)
        for _ in range(4):
            await RisingEdge(dut.clk)

        status = await bus_read(dut, REG_STATUS)
        assert status & RX_VALID, f"nao recebeu 0x{esperado:02X}"

        valor = await bus_read(dut, REG_DATA, consome=True)
        assert valor == esperado, (
            f"esperado 0x{esperado:02X}, obtido 0x{valor:02X}"
        )


@cocotb.test()
async def test_rx_padroes_de_bits_dificeis(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await reset_dut(dut)

    for valor in (0x00, 0xFF, 0x01, 0x80, 0xAA, 0x55):
        await envia_para_o_dut(dut, valor)
        for _ in range(4):
            await RisingEdge(dut.clk)
        lido = await bus_read(dut, REG_DATA, consome=True)
        assert lido == valor, f"esperado 0x{valor:02X}, obtido 0x{lido:02X}"


@cocotb.test()
async def test_overrun_preserva_o_byte_antigo(dut):
    """Dois bytes sem leitura no meio: o primeiro vence, o segundo e
    descartado e o overrun e sinalizado."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await reset_dut(dut)

    await envia_para_o_dut(dut, 0xA1)
    for _ in range(4):
        await RisingEdge(dut.clk)
    await envia_para_o_dut(dut, 0xB2)     # sem ler o anterior
    for _ in range(4):
        await RisingEdge(dut.clk)

    status = await bus_read(dut, REG_STATUS)
    assert status & RX_OVERRUN, "RX_OVERRUN deveria estar ligado"
    assert status & RX_VALID, "o byte antigo deveria continuar disponivel"

    valor = await bus_read(dut, REG_DATA, consome=True)
    assert valor == 0xA1, (
        f"o byte preservado deveria ser o primeiro (0xA1), obtido 0x{valor:02X}"
    )


@cocotb.test()
async def test_control_limpa_o_overrun(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await reset_dut(dut)

    await envia_para_o_dut(dut, 0x11)
    for _ in range(4):
        await RisingEdge(dut.clk)
    await envia_para_o_dut(dut, 0x22)
    for _ in range(4):
        await RisingEdge(dut.clk)

    assert (await bus_read(dut, REG_STATUS)) & RX_OVERRUN

    await bus_write(dut, REG_CTRL, 1)
    for _ in range(2):
        await RisingEdge(dut.clk)

    status = await bus_read(dut, REG_STATUS)
    assert not (status & RX_OVERRUN), "CONTROL deveria limpar o overrun"


# -------------------------------------------------------------------------
# propriedades do barramento
# -------------------------------------------------------------------------

@cocotb.test()
async def test_sem_sel_nao_responde(dut):
    """Sem sel, o periferico nao e acessado.

    Garante que o decodificador de enderecos e capaz de isolar a UART:
    um acesso destinado a RAM nao deve disparar nada aqui.
    """
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await reset_dut(dut)

    # escreve em DATA com sel desligado: nao deve transmitir nada
    dut.sel.value = 0
    dut.addr.value = REG_DATA
    dut.data_in.value = 0x5A
    dut.we.value = 1
    await RisingEdge(dut.clk)
    dut.we.value = 0
    await Timer(1, units="ns")

    # a linha tem que continuar em repouso
    for _ in range(CLKS_PER_BIT * 3):
        await RisingEdge(dut.clk)
        assert dut.uart_tx_pin.value == 1, (
            "o transmissor enviou algo sem sel estar ativo"
        )


@cocotb.test()
async def test_loopback_tx_para_rx(dut):
    """Liga tx em rx e confere que o que sai e o que volta.

    E o teste mais proximo do uso real: exercita os dois
    controladores juntos, cada um com o proprio contador de bits.
    """
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, units="ns").start())
    await reset_dut(dut)

    async def fio():
        while True:
            dut.uart_rx_pin.value = dut.uart_tx_pin.value
            await Timer(CLOCK_NS // 4, units="ns")

    cocotb.start_soon(fio())

    for valor in (0x4F, 0x6B, 0x21):      # "Ok!"
        while True:
            status = await bus_read(dut, REG_STATUS)
            if status & TX_READY:
                break
            await RisingEdge(dut.clk)

        await bus_write(dut, REG_DATA, valor)

        # espera o byte completar a volta
        for _ in range(CLKS_PER_BIT * 12):
            await RisingEdge(dut.clk)
            st = await bus_read(dut, REG_STATUS)
            if st & RX_VALID:
                break

        st = await bus_read(dut, REG_STATUS)
        assert st & RX_VALID, f"0x{valor:02X} nao voltou pelo loopback"

        lido = await bus_read(dut, REG_DATA, consome=True)
        assert lido == valor, (
            f"loopback: enviado 0x{valor:02X}, recebido 0x{lido:02X}"
        )
