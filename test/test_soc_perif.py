#!/usr/bin/env python3
"""Decodificador de enderecos e todos os perifericos, vistos pelo MIPS.

O DUT e o mips_soc inteiro -- processador, ROM, RAM, UART, VGA, botoes,
timer, LFSR e displays -- rodando programs/perif_test.asm. Nada e
modelado em Python.

COMO O TESTE OBSERVA O QUE ACONTECEU

O VPI do GHDL nao expoe arrays compostos, entao de fora nao se le a RAM
de dados nem a RAM de tiles. A saida usada e a serial: o programa
escreve em cada periferico, le de volta, e envia um byte dizendo se
bateu. O teste decodifica o pino tx bit a bit, como um receptor real.

O processador se torna a testemunha do proprio barramento -- e, de
quebra, cada verificacao passa pelo caminho completo
CPU -> decodificador -> periferico -> mux de leitura -> banco.

O QUE ESTE TESTE PEGA, E QUE OS TESTES DE BLOCO NAO PEGAM

Os testes de periph_timer, periph_lfsr e mips_vga acionam os pinos de
cada bloco diretamente, com sel ja no valor certo. Eles nao podem pegar
erro NO DECODIFICADOR: um bit trocado em d_addr(26 downto 24) mandaria
o acesso para o periferico vizinho e todos continuariam passando.

Aqui os enderecos vem de verdade de instrucoes lw/sw, com o
decodificador no meio.

A ESCOLHA DO OFFSET 0x20

O programa escreve em TODOS os perifericos no offset 0x20, que e
exatamente o endereco usado como sentinela na RAM. Se o decodificador
ignorasse os bits que separam os dispositivos, as escritas cairiam uma
sobre a outra -- e e isso que o byte 'R' verifica.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

CLOCK_NS = 20                 # 50 MHz
CLKS_PER_BIT = 8              # reduzido pela Makefile (-gCLKS_PER_BIT)

# o que o programa escreve nos displays
HEX_ESPERADO = 0x123456

# relatorio esperado, na ordem em que perif_test.asm emite.
# Maiuscula = passou. A minuscula correspondente e a falha, e o
# significado de cada uma esta no cabecalho do .asm.
RELATORIO = "RHTLVB"

FALHAS = {
    "r": "uma escrita de periferico invadiu a faixa da RAM",
    "h": "o registrador dos displays nao devolveu o valor escrito",
    "t": "o timer nunca estourou",
    "l": "duas leituras do LFSR deram o mesmo valor",
    "v": "o CONTROL do VGA nao devolveu o valor escrito",
}


async def solta_reset(dut):
    dut.reset.value = 1
    dut.uart_rx_pin.value = 1       # linha serial em repouso
    dut.keys_n.value = 0xF          # nenhum botao apertado
    await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.reset.value = 0
    await RisingEdge(dut.clk)


async def decodifica_byte(dut, limite_ciclos: int = 20000):
    """Espera e decodifica um byte do pino tx. None se nada vier."""
    bit_ns = CLKS_PER_BIT * CLOCK_NS

    esperou = 0
    while dut.uart_tx_pin.value == 1:
        await Timer(CLOCK_NS, unit="ns")
        esperou += 1
        if esperou > limite_ciclos:
            return None

    # centro do start bit
    await Timer(bit_ns // 2, unit="ns")
    assert dut.uart_tx_pin.value == 0, "start bit invalido"

    byte = 0
    for i in range(8):
        await Timer(bit_ns, unit="ns")
        if dut.uart_tx_pin.value == 1:
            byte |= 1 << i

    await Timer(bit_ns, unit="ns")
    assert dut.uart_tx_pin.value == 1, "stop bit invalido"

    return byte


async def coleta_relatorio(dut, quantos):
    recebidos = []
    for _ in range(quantos):
        b = await decodifica_byte(dut)
        if b is None:
            break
        recebidos.append(chr(b))
    return recebidos


@cocotb.test()
async def test_cada_periferico_responde_pelo_barramento(dut):
    """O programa confere cada periferico e relata tudo como esperado.

    Um byte em minuscula identifica exatamente qual periferico falhou;
    a mensagem de erro traduz.
    """
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, unit="ns").start())
    await solta_reset(dut)

    # os 6 bytes do relatorio mais o digito dos botoes
    recebidos = await coleta_relatorio(dut, len(RELATORIO) + 1)

    assert len(recebidos) >= len(RELATORIO), (
        f"a serial parou depois de {len(recebidos)} bytes "
        f"(recebido: {''.join(recebidos)!r}, esperado {RELATORIO!r})"
    )

    obtido = "".join(recebidos[: len(RELATORIO)])

    for i, (esperado, veio) in enumerate(zip(RELATORIO, obtido)):
        if veio != esperado:
            motivo = FALHAS.get(veio, f"byte inesperado {veio!r}")
            raise AssertionError(
                f"verificacao {i + 1} falhou: {motivo} "
                f"(relatorio completo: {obtido!r})"
            )

    # nenhuma instrucao desconhecida em todo o programa
    exc = getattr(dut, "except")
    assert int(exc.value) == 0, "except levantado durante o programa"


@cocotb.test()
async def test_escrita_do_mips_chega_nos_displays(dut):
    """Um sw em 0x1600_0000 aparece no pino que vai para os HEX.

    Verificacao independente da serial: hex_value e uma saida do SoC,
    entao o teste ve o efeito do store diretamente, sem depender de o
    programa relatar.
    """
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, unit="ns").start())
    await solta_reset(dut)

    # roda ate o programa ter passado da escrita nos displays, que
    # acontece antes do primeiro byte da serial
    await coleta_relatorio(dut, 2)

    valor = int(dut.hex_value.value)
    assert valor == HEX_ESPERADO, (
        f"os displays mostram {valor:#08x}, "
        f"esperado {HEX_ESPERADO:#08x}"
    )


@cocotb.test()
async def test_botoes_lidos_pelo_programa_sao_os_pinos_reais(dut):
    """O digito relatado tem que ser o estado dos pinos KEY.

    Fecha o caminho do pino fisico ate o registrador lido por lw:
    sincronizacao, debounce, decodificador e mux de leitura. Os botoes
    da placa sao ATIVOS EM BAIXO, e o periferico inverte -- se a
    inversao estivesse errada, aqui chegaria 0 em vez de 5.
    """
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, unit="ns").start())

    dut.reset.value = 1
    dut.uart_rx_pin.value = 1
    dut.keys_n.value = 0xF
    await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.reset.value = 0

    # KEY0 e KEY2 apertados (ativos em baixo) -> o programa deve ler 0b0101
    dut.keys_n.value = 0xF & ~0b0101
    await RisingEdge(dut.clk)

    recebidos = await coleta_relatorio(dut, len(RELATORIO) + 1)

    assert len(recebidos) == len(RELATORIO) + 1, (
        f"faltou o digito dos botoes (recebido: {''.join(recebidos)!r})"
    )

    assert recebidos[-2] == "B", (
        f"esperado o marcador 'B' antes do digito, veio {recebidos[-2]!r}"
    )

    digito = recebidos[-1]
    assert digito == "5", (
        f"o programa leu os botoes como {digito!r}, esperado '5' "
        "(KEY0 e KEY2 = 0b0101)"
    )

    # o pino de depuracao que vai para os LEDs tem que concordar
    assert int(dut.buttons.value) == 0b0101
