#!/usr/bin/env python3
"""Temporizacao do controlador VGA, na resolucao REAL (conceito A).

O DUT e o mips_vga com os generics PADRAO, ou seja, exatamente a
geometria que vai para a FPGA: 640x480 @ 60 Hz, 800 ciclos por linha e
525 linhas por quadro.

Estes testes nao olham sinal interno nenhum. Eles medem a temporizacao
pelas bordas dos pinos hsync e vsync, que e o unico sinal que o monitor
recebe -- se a contagem estiver certa, o monitor trava e a imagem
aparece.

POR QUE ESTE ARQUIVO SO TEM A TEMPORIZACAO

Para saber em que pixel a varredura esta, sem acesso aos contadores
internos, e preciso ancorar numa borda conhecida -- e a unica borda que
identifica uma LINHA especifica e a descida de vsync, na linha 490.
Depois do reset a varredura comeca na linha 0, logo cada teste que
precisa se ancorar gasta 490 linhas = 392.000 ciclos = ~25 s de
simulacao so para chegar la.

Com onze testes isso dava 6,5 minutos. Por isso os testes de CONTEUDO
(tiles, paleta, registradores) foram para test_vga_tela.py, que
encolhe a tela por generic e roda instantaneo. A geometria real
continua verificada aqui, que e onde ela importa.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, FallingEdge, Timer
from cocotb.utils import get_sim_time

CLOCK_NS = 40                # 25 MHz: o pixel clock, igual a placa

# padrao VESA para 640x480 @ 60 Hz -- os generics PADRAO de vga_sync
H_VISIBLE, H_FRONT, H_SYNC, H_BACK = 640, 16, 96, 48
V_VISIBLE, V_FRONT, V_SYNC, V_BACK = 480, 10, 2, 33

H_TOTAL = H_VISIBLE + H_FRONT + H_SYNC + H_BACK      # 800
V_TOTAL = V_VISIBLE + V_FRONT + V_SYNC + V_BACK      # 525


async def inicia(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, unit="ns").start())
    dut.reset.value = 1
    dut.reg_sel.value = 0
    dut.reg_we.value = 0
    dut.reg_addr.value = 0
    dut.reg_din.value = 0
    dut.tile_sel.value = 0
    dut.tile_we.value = 0
    dut.tile_addr.value = 0
    dut.tile_din.value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.reset.value = 0
    await RisingEdge(dut.clk)


@cocotb.test()
async def test_temporizacao_da_linha(dut):
    """Cada linha tem 800 ciclos, com 96 de pulso de sincronismo.

    Sao os numeros do padrao VESA. Errar o total da linha faz o monitor
    nao travar na horizontal (imagem rolando ou "fora de sincronia");
    errar a largura do pulso deixa a imagem deslocada.
    """
    await inicia(dut)

    await FallingEdge(dut.vga_hs)

    baixo = 0
    while dut.vga_hs.value == 0:
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        baixo += 1

    periodo = baixo
    while dut.vga_hs.value == 1:
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        periodo += 1

    assert baixo == H_SYNC, (
        f"pulso de hsync tem {baixo} ciclos, esperado {H_SYNC}"
    )
    assert periodo == H_TOTAL, (
        f"linha tem {periodo} ciclos, esperado {H_TOTAL}"
    )


@cocotb.test()
async def test_temporizacao_do_quadro(dut):
    """Cada quadro tem 525 linhas, com 2 linhas de pulso de vsync.

    Conta LINHAS -- bordas de descida de hsync -- entre duas descidas de
    vsync, que e exatamente como o monitor conta. A contagem roda numa
    corrotina em paralelo para nao haver duvida de borda: entre duas
    descidas consecutivas de vsync passam, por definicao, todas as
    linhas de um quadro.
    """
    await inicia(dut)

    linhas = {"n": 0}

    async def conta_linhas():
        while True:
            await FallingEdge(dut.vga_hs)
            linhas["n"] += 1

    cocotb.start_soon(conta_linhas())

    # Um quadro inteiro, de uma descida de vsync a proxima, e em
    # seguida a largura do pulso -- tudo numa unica passagem. Medir as
    # duas coisas em passagens separadas custaria meio quadro a mais, e
    # um quadro aqui sao 420.000 ciclos de simulacao.
    await FallingEdge(dut.vga_vs)
    linhas["n"] = 0
    t0 = get_sim_time("ns")

    await FallingEdge(dut.vga_vs)
    t1 = get_sim_time("ns")
    # retrato AGORA: a corrotina continua contando durante a espera
    # pela borda de subida, que sao duas linhas a mais
    linhas_no_quadro = linhas["n"]

    await RisingEdge(dut.vga_vs)
    t2 = get_sim_time("ns")

    assert linhas_no_quadro == V_TOTAL, (
        f"o quadro tem {linhas_no_quadro} linhas, esperado {V_TOTAL}"
    )

    ciclos = round((t1 - t0) / CLOCK_NS)
    assert ciclos == H_TOTAL * V_TOTAL, (
        f"o quadro tem {ciclos} ciclos, esperado {H_TOTAL * V_TOTAL}"
    )

    ciclos_de_sync = round((t2 - t1) / CLOCK_NS)
    assert ciclos_de_sync == V_SYNC * H_TOTAL, (
        f"pulso de vsync tem {ciclos_de_sync} ciclos, "
        f"esperado {V_SYNC * H_TOTAL} ({V_SYNC} linhas)"
    )

    # 25 MHz / (800 * 525) = 59,52 Hz.
    #
    # O padrao pede 60,0 Hz com pixel clock de 25,175 MHz; aqui o clock
    # e o de 25,000 MHz que o processador ja usa, um desvio de 0,7%.
    # Todo monitor VGA sincroniza nessa faixa, e usar o mesmo clock do
    # processador elimina o segundo dominio de clock (ver vga_sync.vhd).
    taxa = 1e9 / (t1 - t0)
    assert 59.0 < taxa < 60.5, f"taxa de quadro de {taxa:.2f} Hz"


@cocotb.test()
async def test_sync_e_ativo_em_baixo(dut):
    """Os dois pulsos sao ativos em BAIXO neste modo de video.

    A polaridade nao e um detalhe de estilo: o monitor a usa para
    identificar o modo de video. Invertida, a tela fica preta ou
    "fora de sincronia" mesmo com todas as contagens corretas.
    """
    await inicia(dut)

    # durante o pulso, em baixo
    await FallingEdge(dut.vga_hs)
    await Timer(1, unit="ns")
    assert dut.vga_hs.value == 0, "hsync nao vai a zero no pulso"
    assert dut.vga_vs.value == 1, "vsync deveria estar em repouso aqui"

    # e fora do pulso, em alto
    for _ in range(H_SYNC):
        await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert dut.vga_hs.value == 1, "hsync nao voltou para alto apos o pulso"
