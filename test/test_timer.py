#!/usr/bin/env python3
"""Testes cocotb do timer programavel (conceito A).

O DUT e o periph_timer. Os testes acionam o barramento como um sw/lw do
MIPS aciona, e conferem a contagem ciclo a ciclo -- um timer que erra
em um ciclo nao atrapalha um jogo, mas um que erra na flag trava o laco
principal para sempre.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

CLOCK_NS = 40                 # 25 MHz

REG_PERIOD = 0x0
REG_STATUS = 0x4
REG_CONTROL = 0x8
REG_COUNT = 0xC

ST_EXPIRED = 0x1
CT_CLEAR = 0x1


async def inicia(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, unit="ns").start())
    dut.sel.value = 0
    dut.we.value = 0
    dut.addr.value = 0
    dut.data_in.value = 0
    dut.reset.value = 1
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.reset.value = 0
    await RisingEdge(dut.clk)


async def escreve(dut, addr, data):
    dut.sel.value = 1
    dut.addr.value = addr
    dut.data_in.value = data
    dut.we.value = 1
    await RisingEdge(dut.clk)
    dut.we.value = 0
    dut.sel.value = 0
    await Timer(1, unit="ns")


async def le(dut, addr) -> int:
    dut.sel.value = 1
    dut.addr.value = addr
    await Timer(1, unit="ns")
    valor = int(dut.data_out.value)
    dut.sel.value = 0
    await Timer(1, unit="ns")
    return valor


async def espera(dut, ciclos):
    for _ in range(ciclos):
        await RisingEdge(dut.clk)
    await Timer(1, unit="ns")


@cocotb.test()
async def test_periodo_zero_deixa_o_timer_parado(dut):
    """Com PERIOD = 0 o timer nao conta e nunca estoura.

    E o estado de reset: um timer que comecasse contando levantaria a
    flag antes de o programa configurar qualquer coisa, e o primeiro
    passo do jogo aconteceria na hora errada.
    """
    await inicia(dut)

    await espera(dut, 50)

    assert await le(dut, REG_COUNT) == 0, "contou com PERIOD = 0"
    assert not (await le(dut, REG_STATUS) & ST_EXPIRED), (
        "estourou com PERIOD = 0"
    )


@cocotb.test()
async def test_periodo_e_legivel_de_volta(dut):
    """O que foi escrito em PERIOD volta na leitura."""
    await inicia(dut)

    await escreve(dut, REG_PERIOD, 1234)
    assert await le(dut, REG_PERIOD) == 1234


@cocotb.test()
async def test_contador_avanca_um_por_ciclo(dut):
    """COUNT soma 1 por ciclo de clock.

    E o que da significado ao PERIOD: um periodo de N e N ciclos de
    clock, ou seja, N * 40 ns a 25 MHz. Sem isso o programa nao pode
    calcular um tempo.
    """
    await inicia(dut)

    await escreve(dut, REG_PERIOD, 1000)

    # a escrita reinicia a contagem, entao aqui COUNT e pequeno
    c0 = await le(dut, REG_COUNT)
    await espera(dut, 10)
    c1 = await le(dut, REG_COUNT)

    assert c1 - c0 == 10, f"em 10 ciclos o contador andou {c1 - c0}"


@cocotb.test()
async def test_flag_sobe_depois_de_period_ciclos(dut):
    """A flag estoura exatamente ao completar o periodo.

    Confere tambem que ela NAO sobe antes -- um timer que estoura cedo
    deixa o jogo rapido demais e e dificil de perceber como bug.
    """
    await inicia(dut)

    PERIODO = 20
    await escreve(dut, REG_PERIOD, PERIODO)

    # antes de completar, nada
    await espera(dut, PERIODO - 3)
    assert not (await le(dut, REG_STATUS) & ST_EXPIRED), (
        "a flag subiu antes de completar o periodo"
    )

    # depois de completar, sim
    await espera(dut, 6)
    assert await le(dut, REG_STATUS) & ST_EXPIRED, (
        "a flag nao subiu ao completar o periodo"
    )


@cocotb.test()
async def test_contador_volta_a_zero_e_recomeca(dut):
    """O timer e periodico: estoura, zera e conta de novo."""
    await inicia(dut)

    PERIODO = 16
    await escreve(dut, REG_PERIOD, PERIODO)

    # primeiro estouro
    await espera(dut, PERIODO + 2)
    assert await le(dut, REG_STATUS) & ST_EXPIRED
    await escreve(dut, REG_CONTROL, CT_CLEAR)

    # o contador nao ficou travado no fim
    assert await le(dut, REG_COUNT) < PERIODO

    # e o segundo estouro vem
    await espera(dut, PERIODO + 2)
    assert await le(dut, REG_STATUS) & ST_EXPIRED, (
        "o timer nao e periodico: nao houve segundo estouro"
    )


@cocotb.test()
async def test_flag_e_pegajosa(dut):
    """A flag espera ser reconhecida, nao e um pulso.

    Se fosse um pulso de um ciclo, o programa teria 40 ns para ve-la e
    perderia praticamente todos os estouros -- o laco de espera ficaria
    preso. Pegajosa, o estouro fica guardado.
    """
    await inicia(dut)

    await escreve(dut, REG_PERIOD, 8)
    await espera(dut, 60)       # varios periodos se passaram

    assert await le(dut, REG_STATUS) & ST_EXPIRED, (
        "a flag nao sobreviveu a varios periodos"
    )


@cocotb.test()
async def test_escrita_em_control_limpa_a_flag(dut):
    """CONTROL bit0 = 1 limpa; bit0 = 0 nao mexe."""
    await inicia(dut)

    await escreve(dut, REG_PERIOD, 8)
    await espera(dut, 12)
    assert await le(dut, REG_STATUS) & ST_EXPIRED

    # escrever sem o bit nao limpa
    await escreve(dut, REG_CONTROL, 0)
    assert await le(dut, REG_STATUS) & ST_EXPIRED, (
        "limpou sem o bit de clear"
    )

    # com o bit, limpa
    await escreve(dut, REG_PERIOD, 100000)   # periodo longo: nao estoura de novo
    await escreve(dut, REG_CONTROL, CT_CLEAR)
    assert not (await le(dut, REG_STATUS) & ST_EXPIRED), (
        "o bit de clear nao limpou a flag"
    )


@cocotb.test()
async def test_reprogramar_o_periodo_reinicia_a_contagem(dut):
    """Escrever PERIOD zera COUNT.

    Sem isso, baixar o periodo com o contador ja alem do novo valor
    faria o timer estourar imediatamente e so voltar ao normal depois de
    uma volta completa de 32 bits -- 171 segundos a 25 MHz.
    """
    await inicia(dut)

    await escreve(dut, REG_PERIOD, 100000)
    await espera(dut, 500)
    assert await le(dut, REG_COUNT) > 400

    await escreve(dut, REG_PERIOD, 50)
    assert await le(dut, REG_COUNT) < 5, (
        "reprogramar o periodo nao reiniciou a contagem"
    )


@cocotb.test()
async def test_periodo_um_estoura_todo_ciclo(dut):
    """Caso de borda: PERIOD = 1.

    E o menor periodo valido. Com a comparacao escrita como
    'cont = periodo' em vez de 'cont >= periodo - 1', este caso conta
    dois ciclos em vez de um.
    """
    await inicia(dut)

    await escreve(dut, REG_PERIOD, 1)
    await espera(dut, 2)

    assert await le(dut, REG_STATUS) & ST_EXPIRED, (
        "PERIOD = 1 nao estourou"
    )


@cocotb.test()
async def test_escrita_sem_select_e_ignorada(dut):
    """Sem sel, we nao pode escrever.

    Garante que um sw destinado a outro periferico nao reprograme o
    timer -- o decodificador do mips_soc depende disso.
    """
    await inicia(dut)

    dut.sel.value = 0
    dut.addr.value = REG_PERIOD
    dut.data_in.value = 999
    dut.we.value = 1
    await RisingEdge(dut.clk)
    dut.we.value = 0
    await Timer(1, unit="ns")

    assert await le(dut, REG_PERIOD) == 0, (
        "o periodo foi escrito sem select"
    )
