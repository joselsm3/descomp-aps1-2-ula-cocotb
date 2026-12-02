#!/usr/bin/env python3
"""Captura o que o jogo desenha, para virar imagem.

Este modulo nao e um teste de corretude -- os testes do jogo estao em
test_snake.py. Ele existe para GRAVAR o que o processador produz, de
duas formas diferentes e complementares:

  1. captura_tiles      le as escritas na RAM de tiles, quadro a quadro,
                        e grava a grade 40x30 em texto. Roda com a
                        geometria de video REDUZIDA, entao da para
                        capturar centenas de passos do jogo em segundos;

  2. captura_vga_real   amostra os PINOS vga_r/vga_g/vga_b pixel por
                        pixel, na geometria REAL de 800x525, e grava um
                        quadro inteiro. E literalmente o que o monitor
                        receberia.

A (1) e rapida e da a animacao; a (2) e lenta (um quadro sao 420.000
amostras) e serve de prova de que o caminho
tile -> paleta -> pixel -> pino esta certo de ponta a ponta. As duas
juntas respondem a pergunta "a imagem na animacao e mesmo a que sai da
placa?" -- se a (2) bate com a (1) renderizada, sim.

Os arquivos saem em ../build/ e sao convertidos em imagem por
tools/render_snake.py, que roda fora do container (o Pillow nao esta
instalado na imagem do CI).

O JOGADOR AUTOMATICO

Para a animacao ter conteudo, o teste JOGA: a cada passo olha onde esta
a comida e aperta o botao que aproxima a cabeca dela. E uma estrategia
gulosa, sem desvio de obstaculo, entao eventualmente a cobra se fecha e
morre -- o que e bom para a gravacao, porque mostra tambem o game over e
o reinicio.
"""

import os
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

CLOCK_NS = 20

LARG = 40
ALT = 30

C_VAZIO, C_CORPO, C_CABECA, C_COMIDA, C_PAREDE = 0, 1, 2, 3, 4

KEY0_DIREITA = 0x1
KEY1_BAIXO = 0x2
KEY2_CIMA = 0x4
KEY3_ESQUERDA = 0x8

SAIDA = Path(__file__).resolve().parent.parent / "build"

# quantos passos do jogo capturar (um quadro de animacao por passo)
PASSOS = int(os.environ.get("CAPTURA_PASSOS", "160"))

# geometria real, usada so pela captura dos pinos
H_VISIBLE, H_FRONT, H_SYNC, H_BACK = 640, 16, 96, 48
V_VISIBLE, V_FRONT, V_SYNC, V_BACK = 480, 10, 2, 33
H_TOTAL = H_VISIBLE + H_FRONT + H_SYNC + H_BACK
V_TOTAL = V_VISIBLE + V_FRONT + V_SYNC + V_BACK


class Tela:
    """Reconstroi a grade de tiles espionando o barramento de dados."""

    def __init__(self, dut):
        self.dut = dut
        self.tiles = [C_VAZIO] * (LARG * ALT)
        self.pontos = 0
        self.cabeca = None
        self.comida = None

    async def observa(self):
        while True:
            await FallingEdge(self.dut.clk)

            if int(self.dut.d_we.value) == 0:
                continue

            addr = int(self.dut.d_addr.value)
            if not (addr & (1 << 28)):
                continue

            dev = (addr >> 24) & 0x7

            if dev == 6:
                self.pontos = int(self.dut.d_wdata.value) & 0xFFFFFF
                continue
            if dev != 2:
                continue

            i = (addr >> 2) & 0x7FF
            cor = int(self.dut.d_wdata.value) & 0xF
            if i < len(self.tiles):
                self.tiles[i] = cor
            if cor == C_CABECA:
                self.cabeca = (i % LARG, i // LARG)
            elif cor == C_COMIDA:
                self.comida = (i % LARG, i // LARG)

    def linha_de_texto(self):
        """A grade inteira como 1200 digitos hexadecimais."""
        return "".join(f"{c:X}" for c in self.tiles)


def aperta(dut, mascara):
    dut.keys_n.value = (~mascara) & 0xF


async def ciclos(dut, n):
    for _ in range(n):
        await RisingEdge(dut.clk)
    await Timer(1, unit="ns")


async def inicia(dut):
    """Solta o reset e leva o jogo ate a primeira partida comecar.

    A sequencia de botao (espera, aperta e SEGURA, solta) nao e
    opcional: o jogo usa a contagem de ciclos ate a primeira apertada
    como semente, e depois espera o botao ser solto. E o debounce
    descarta pulso mais curto que a janela do filtro. Ver o docstring
    de inicia() em test_snake.py.
    """
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, unit="ns").start())

    dut.reset.value = 1
    dut.uart_rx_pin.value = 1
    dut.keys_n.value = 0xF
    await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.reset.value = 0

    tela = Tela(dut)
    cocotb.start_soon(tela.observa())

    await ciclos(dut, 200)
    aperta(dut, KEY0_DIREITA)
    await ciclos(dut, 100)
    aperta(dut, 0)
    await ciclos(dut, 100)
    await ciclos(dut, 25000)      # limpa a tela, limpa a ocupacao, moldura

    return tela


async def espera_passo(dut, tela, limite=60000):
    """Avanca ate a cabeca mudar de tile. True se mudou."""
    antes = tela.cabeca
    for _ in range(limite):
        await RisingEdge(dut.clk)
        if tela.cabeca is not None and tela.cabeca != antes:
            return True
    return False


def botao_para_a_comida(cabeca, comida):
    """Estrategia gulosa: acerta a linha, depois a coluna."""
    if cabeca is None or comida is None:
        return 0
    hx, hy = cabeca
    cx, cy = comida
    if hy < cy:
        return KEY1_BAIXO
    if hy > cy:
        return KEY2_CIMA
    if hx < cx:
        return KEY0_DIREITA
    if hx > cx:
        return KEY3_ESQUERDA
    return 0


@cocotb.test(skip=os.environ.get("CAPTURA_VGA", "0") == "1")
async def captura_tiles(dut):
    """Grava a grade de tiles a cada passo do jogo, jogando sozinho.

    PULADO quando CAPTURA_VGA=1, para os dois alvos nao se atropelarem.
    O alvo 'captura-vga' roda com CAPTURA_PASSOS=4 (um quadro real sao
    420.000 ciclos, entao jogar muito ali e caro) -- e sem este skip
    esta captura reescrevia o snake_frames.txt com 4 quadros, apagando
    a animacao de 160 que o alvo 'captura' tinha acabado de gravar.
    Os dois testes gravam arquivos diferentes, mas rodavam no mesmo
    processo.
    """
    tela = await inicia(dut)

    SAIDA.mkdir(parents=True, exist_ok=True)
    destino = SAIDA / "snake_frames.txt"

    quadros = []
    pontos = []
    mortes = 0

    for passo in range(PASSOS):
        aperta(dut, botao_para_a_comida(tela.cabeca, tela.comida))

        if not await espera_passo(dut, tela):
            # a cabeca parou de se mover: game over. Solta, espera o
            # jogo pintar a moldura vermelha, e aperta para reiniciar.
            mortes += 1
            quadros.append(tela.linha_de_texto())
            pontos.append(tela.pontos)

            aperta(dut, 0)
            await ciclos(dut, 20000)
            quadros.append(tela.linha_de_texto())   # moldura vermelha
            pontos.append(tela.pontos)

            aperta(dut, KEY2_CIMA)
            await ciclos(dut, 60000)
            aperta(dut, 0)
            continue

        quadros.append(tela.linha_de_texto())
        pontos.append(tela.pontos)

    with destino.open("w", encoding="ascii") as f:
        f.write(f"# largura={LARG} altura={ALT} quadros={len(quadros)}\n")
        for grade, p in zip(quadros, pontos):
            f.write(f"{p:06X} {grade}\n")

    dut._log.info(
        f"{len(quadros)} quadros, {mortes} game over(s), "
        f"pontuacao final {pontos[-1]:#06x} -> {destino}"
    )

    assert len(quadros) > 20, "capturou quadros de menos para uma animacao"
    assert any(p != 0 for p in pontos), (
        "o jogador automatico nao comeu nada: a animacao ficaria sem graca"
    )


@cocotb.test(skip=os.environ.get("CAPTURA_VGA", "0") != "1")
async def captura_vga_real(dut):
    """Amostra os PINOS VGA pixel por pixel, na geometria real.

    Um quadro sao 800 x 525 = 420.000 amostras, entao isto leva
    minutos. So roda com CAPTURA_VGA=1, e o alvo 'captura' da Makefile
    passa isso junto com a geometria real.

    O que sai e um PPM (P6, 24 bits por pixel) com a area VISIVEL de
    640x480 -- exatamente o que o monitor receberia. Os 4 bits de cada
    canal sao replicados para 8 bits (0xA -> 0xAA), que e o que o DAC
    resistivo da placa faz na pratica.
    """
    tela = await inicia(dut)

    # deixa o jogo rodar alguns passos para ter cobra na tela
    for _ in range(6):
        aperta(dut, botao_para_a_comida(tela.cabeca, tela.comida))
        if not await espera_passo(dut, tela, limite=2_000_000):
            break
    aperta(dut, 0)

    # Sincroniza no inicio de um quadro: espera a descida de vsync
    # (linha 490) e anda ate o pixel (0,0) do quadro seguinte.
    await FallingEdge(dut.vga_vs)
    await ciclos(dut, (V_TOTAL - (V_VISIBLE + V_FRONT)) * H_TOTAL)

    pixels = bytearray()
    for y in range(V_VISIBLE):
        for x in range(H_VISIBLE):
            r = int(dut.vga_r.value)
            g = int(dut.vga_g.value)
            b = int(dut.vga_b.value)
            # 4 bits -> 8 bits replicando o nibble
            pixels += bytes(((r << 4) | r, (g << 4) | g, (b << 4) | b))
            await RisingEdge(dut.clk)
        # o resto da linha (front porch, sync, back porch) e apagamento
        await ciclos(dut, H_TOTAL - H_VISIBLE)

    SAIDA.mkdir(parents=True, exist_ok=True)
    destino = SAIDA / "vga_frame.ppm"
    with destino.open("wb") as f:
        f.write(f"P6\n{H_VISIBLE} {V_VISIBLE}\n255\n".encode("ascii"))
        f.write(bytes(pixels))

    dut._log.info(f"quadro VGA real de {H_VISIBLE}x{V_VISIBLE} -> {destino}")

    # Sanidade: a tela nao pode estar toda preta, e tem que haver a
    # moldura. Se estiver preta, ou o ENABLE caiu ou o alinhamento do
    # sincronismo esta errado -- os dois dariam um PPM inutil.
    assert any(pixels), "o quadro capturado esta todo preto"

    def pixel(x, y):
        i = (y * H_VISIBLE + x) * 3
        return tuple(pixels[i:i + 3])

    azul = (0x00, 0x00, 0xFF)
    assert pixel(8, 8) == azul, (
        f"o canto superior esquerdo deveria ser parede azul, "
        f"saiu {pixel(8, 8)}"
    )
    assert pixel(H_VISIBLE - 8, V_VISIBLE - 8) == azul, (
        "o canto inferior direito deveria ser parede azul"
    )
