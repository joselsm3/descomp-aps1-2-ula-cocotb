#!/usr/bin/env python3
"""Testes cocotb do periferico de botoes (conceito A).

O DUT e o periph_buttons: sincronizacao de dois estagios mais debounce
por estabilidade.

DEBOUNCE_CYCLES e reduzido para 8 pelo alvo 'botoes' da Makefile. Com
os 250.000 ciclos reais (10 ms a 25 MHz) cada apertada custaria 10 ms
de tempo simulado, e estes testes apertam os botoes dezenas de vezes.
O COMPORTAMENTO testado e o mesmo; so a janela do filtro e mais curta.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

CLOCK_NS = 40                 # 25 MHz
DEBOUNCE = 8                  # tem que casar com o -g do alvo 'botoes'

# atraso dos dois flip-flops de sincronizacao
SYNC = 2


async def inicia(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, unit="ns").start())
    dut.keys_n.value = 0xF        # nenhum botao apertado (ativo em baixo)
    dut.sel.value = 0
    dut.reset.value = 1
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.reset.value = 0
    await RisingEdge(dut.clk)


async def le(dut) -> int:
    """Le o registrador de botoes, como um lw do MIPS."""
    dut.sel.value = 1
    await Timer(1, unit="ns")
    valor = int(dut.data_out.value) & 0xF
    dut.sel.value = 0
    await Timer(1, unit="ns")
    return valor


def aperta(dut, quais: int):
    """Aciona os botoes da mascara (bit 0 = KEY0). Ativos em baixo."""
    dut.keys_n.value = (~quais) & 0xF


async def espera(dut, ciclos: int):
    for _ in range(ciclos):
        await RisingEdge(dut.clk)
    await Timer(1, unit="ns")


async def estabiliza(dut):
    """Tempo de sobra para o sincronizador e o filtro assentarem."""
    await espera(dut, SYNC + DEBOUNCE + 4)


@cocotb.test()
async def test_repouso_nao_acusa_botao(dut):
    """Com todos os pinos em alto, nenhum bit pode estar ligado.

    Os botoes da DE0-CV sao ATIVOS EM BAIXO. Esquecer a inversao faz o
    jogo ler as quatro direcoes apertadas o tempo todo -- e a inversao
    tem que estar no hardware, uma vez, nao espalhada pelo assembly.
    """
    await inicia(dut)
    await estabiliza(dut)

    assert await le(dut) == 0x0, "pinos em repouso, mas o registrador acusa"


@cocotb.test()
async def test_cada_botao_aparece_no_seu_bit(dut):
    """KEY0..KEY3 vao para os bits 0..3, um a um.

    Pega troca de ordem e espelhamento dos bits -- o erro que faz a
    cobra virar para o lado errado.
    """
    await inicia(dut)

    for i in range(4):
        aperta(dut, 1 << i)
        await estabiliza(dut)
        assert await le(dut) == (1 << i), (
            f"KEY{i} apertado deveria dar {1 << i:#x}, "
            f"deu {await le(dut):#x}"
        )

        aperta(dut, 0)
        await estabiliza(dut)
        assert await le(dut) == 0, f"KEY{i} nao soltou"


@cocotb.test()
async def test_dois_botoes_ao_mesmo_tempo(dut):
    """Os bits sao independentes: dois apertados aparecem juntos."""
    await inicia(dut)

    aperta(dut, 0b1010)
    await estabiliza(dut)
    assert await le(dut) == 0b1010

    aperta(dut, 0b1111)
    await estabiliza(dut)
    assert await le(dut) == 0b1111


@cocotb.test()
async def test_quique_curto_nao_passa(dut):
    """Um pulso mais curto que a janela do filtro e ignorado.

    E a razao de existir o debounce: um botao mecanico nao fecha o
    contato de uma vez, as laminas quicam e o sinal oscila dezenas de
    vezes em poucos milissegundos. Sem o filtro, uma unica apertada
    viraria varias para o programa.
    """
    await inicia(dut)
    await estabiliza(dut)

    # aperta por menos tempo que o filtro exige e solta
    aperta(dut, 0b0001)
    await espera(dut, SYNC + DEBOUNCE - 2)
    aperta(dut, 0)
    await estabiliza(dut)

    assert await le(dut) == 0, "um quique curto passou pelo filtro"


@cocotb.test()
async def test_trem_de_quiques_nao_passa(dut):
    """Oscilacao continua zera a contagem e nunca e aceita.

    O filtro e por ESTABILIDADE: qualquer mudanca reinicia o contador.
    Um sinal que oscila sem parar nunca fica estavel o suficiente.
    """
    await inicia(dut)
    await estabiliza(dut)

    for _ in range(10):
        aperta(dut, 0b0001)
        await espera(dut, 2)
        aperta(dut, 0)
        await espera(dut, 2)

    # a leitura pode pegar o sinal em qualquer fase do quique, mas
    # depois de solto e estabilizado TEM que estar em zero
    aperta(dut, 0)
    await estabiliza(dut)
    assert await le(dut) == 0, "o trem de quiques foi aceito como apertada"


@cocotb.test()
async def test_apertada_firme_passa(dut):
    """Um nivel estavel por tempo suficiente E aceito.

    O par deste teste com o do quique: um filtro que rejeita tudo
    tambem rejeitaria os quiques, e passaria nos outros testes.
    """
    await inicia(dut)
    await estabiliza(dut)

    aperta(dut, 0b0100)
    await espera(dut, SYNC + DEBOUNCE + 1)

    assert await le(dut) == 0b0100, "a apertada firme nao foi aceita"


@cocotb.test()
async def test_a_saida_para_os_leds_acompanha_o_registrador(dut):
    """O pino 'buttons' tem que mostrar o MESMO nivel filtrado.

    Ele vai para LEDR(7..4) no top_de0cv, e serve para depurar na
    placa: se o LED nao acende, o processador tambem nao viu a
    apertada. Se os dois caminhos divergissem, o LED mentiria.
    """
    await inicia(dut)

    aperta(dut, 0b1001)
    await estabiliza(dut)

    assert int(dut.buttons.value) == 0b1001
    assert await le(dut) == int(dut.buttons.value)


@cocotb.test()
async def test_leitura_sem_select_devolve_zero(dut):
    """Sem sel, o periferico nao dirige o barramento.

    O mux de leitura do mips_soc escolhe a fonte pelo endereco, mas
    cada periferico tambem zera a propria saida quando nao esta
    selecionado -- assim um bit esquecido no decodificador aparece como
    zero, e nao como o valor de outro dispositivo.
    """
    await inicia(dut)

    aperta(dut, 0b1111)
    await estabiliza(dut)

    dut.sel.value = 0
    await Timer(1, unit="ns")
    assert int(dut.data_out.value) == 0, "dirigiu o barramento sem select"
