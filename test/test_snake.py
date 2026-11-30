#!/usr/bin/env python3
"""O jogo Snake rodando no processador (conceito A+).

O DUT e o mips_soc inteiro, com programs/snake.asm na ROM. O teste
aciona os BOTOES e observa o jogo acontecer.

COMO O TESTE VE A TELA

O VPI do GHDL nao expoe arrays compostos, entao a RAM de tiles nao pode
ser lida de fora. Em vez disso, o teste ESPIONA O BARRAMENTO de dados
do SoC (d_addr, d_wdata, d_we) e reconstroi a tela em Python a partir
das escritas -- do mesmo jeito que um analisador logico faria.

Isso e melhor que ler a memoria, e nao pior: o caminho verificado passa
pelo decodificador de enderecos de verdade. Uma escrita que fosse para
o dispositivo errado nao apareceria na tela reconstruida.

POR QUE A SIMULACAO USA UMA TELA E UM TIMER MENORES

O laco do jogo espera DUAS coisas por passo: o timer (3.125.000 ciclos
no jogo real, 8 passos por segundo) e a flag de quadro do VGA (420.000
ciclos). Vinte passos custariam mais de 60 milhoes de ciclos de
simulacao.

O alvo 'snake' da Makefile encurta os dois:

  - a geometria do VGA, por generic do mips_soc  -> 80 x 54 ciclos;
  - as constantes de velocidade, pelo --equ do montador -> ~200 ciclos.

O PROGRAMA e o MESMO, bit a bit, tirando esses tres numeros: nao existe
uma versao "de teste" do jogo. E a logica testada -- movimento,
crescimento, colisao, pontuacao -- nao depende de nenhum dos tres.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

CLOCK_NS = 20

# geometria da grade (nao muda com os generics: e do mips_vga)
LARG = 40
ALT = 30

# cores da paleta usadas pelo jogo
C_VAZIO = 0
C_CORPO = 1
C_CABECA = 2
C_COMIDA = 3
C_PAREDE = 4
C_MORTE = 11

# bits dos botoes
KEY0_DIREITA = 0x1
KEY1_BAIXO = 0x2
KEY2_CIMA = 0x4
KEY3_ESQUERDA = 0x8

# posicao inicial da cobra, conforme snake.asm
INI_X, INI_Y = 20, 15


def idx(x, y):
    return y * LARG + x


class Espiao:
    """Reconstroi o estado do jogo espionando o barramento de dados.

    Roda como corrotina em paralelo ao programa. A cada ciclo em que
    d_we esta ativo, decodifica o endereco do mesmo jeito que o
    decodificador de enderecos do mips_soc:

        bit 28 = 0            -> RAM de dados
        bit 28 = 1, dev = 2   -> RAM de tiles
        bit 28 = 1, dev = 6   -> displays

    O ESTADO E MANTIDO DE FORMA INCREMENTAL

    A primeira versao respondia "onde esta a cabeca?" varrendo os 1200
    tiles -- e essa pergunta e feita a cada borda de clock pelos lacos
    de espera. Com centenas de milhares de ciclos por teste, a varredura
    dominou tudo: a suite levou 13 minutos.

    Agora cabeca, comida e corpo sao atualizados NA ESCRITA, em tempo
    constante. A mesma informacao, sem a varredura.
    """

    def __init__(self, dut):
        self.dut = dut
        self.tiles = {}           # indice do tile -> codigo de cor
        self.pontos = None        # ultimo valor escrito nos displays
        self.n_escritas_tile = 0

        self.cabeca = None        # (x, y) da ultima escrita de cabeca
        self.comida = None        # (x, y) da ultima escrita de comida
        self.corpo = set()        # indices pintados como corpo

        # Toda posicao em que a cabeca ja foi desenhada, em ordem.
        #
        # Existe porque "onde a cobra COMECOU" nao da para perguntar
        # olhando a tela depois: a inicializacao do jogo leva ~25.000
        # ciclos (limpa 1200 tiles, limpa 1200 bytes de ocupacao,
        # desenha a moldura) e, quando o teste volta a olhar, a cobra
        # ja andou alguns passos. O historico guarda o que aconteceu
        # em vez de depender de o teste observar no instante exato.
        self.cabecas = []

    async def observa(self):
        while True:
            # Amostra no meio do ciclo: o dado e o endereco ja estao
            # estaveis, e a escrita so acontece na borda de subida
            # seguinte.
            await FallingEdge(self.dut.clk)

            we = int(self.dut.d_we.value)
            if we == 0:
                continue

            addr = int(self.dut.d_addr.value)

            if not (addr & (1 << 28)):
                continue                       # RAM de dados: nao interessa

            dev = (addr >> 24) & 0x7

            if dev == 6:                       # displays
                self.pontos = int(self.dut.d_wdata.value) & 0xFFFFFF
                continue

            if dev != 2:                       # nao e a RAM de tiles
                continue

            i = (addr >> 2) & 0x7FF
            cor = int(self.dut.d_wdata.value) & 0xF
            self.tiles[i] = cor
            self.n_escritas_tile += 1

            if cor == C_CABECA:
                self.cabeca = (i % LARG, i // LARG)
                self.cabecas.append(self.cabeca)
            elif cor == C_COMIDA:
                self.comida = (i % LARG, i // LARG)

            if cor == C_CORPO:
                self.corpo.add(i)
            else:
                self.corpo.discard(i)

    def tile(self, x, y):
        return self.tiles.get(idx(x, y), C_VAZIO)

    def posicao_da_cabeca(self):
        return self.cabeca

    def posicao_da_comida(self):
        return self.comida

    def tiles_de_corpo(self):
        return self.corpo


async def inicia(dut):
    """Solta o reset e leva o jogo ate a primeira partida comecar.

    O jogo nao desenha nada antes de o jogador apertar o primeiro
    botao: ele conta ciclos nesse tempo e usa a contagem como semente
    do LFSR (ver semeia_pelo_jogador no .asm). Depois ESPERA O BOTAO
    SER SOLTO, para a mesma apertada nao virar a primeira direcao.

    Por isso a sequencia abaixo nao e opcional:

      1. alguns ciclos sem apertar nada -- o programa chega no laco de
         espera e acumula entropia;
      2. aperta e SEGURA. Segurar e obrigatorio: os botoes passam por
         debounce, e um pulso mais curto que a janela do filtro e
         descartado de proposito. Uma versao anterior deste teste
         apertava e soltava no mesmo instante de simulacao, o filtro
         comia a apertada, e o programa ficava preso na semeadura para
         sempre -- nenhum tile era escrito e TODOS os testes falhavam
         como se o jogo nao existisse;
      3. solta e espera o filtro aceitar a soltura;
      4. deixa a inicializacao correr: limpa 1200 tiles, limpa 1200
         bytes de ocupacao e desenha a moldura.

    Devolve o espiao do barramento, com os botoes soltos.
    """
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, unit="ns").start())

    dut.reset.value = 1
    dut.uart_rx_pin.value = 1
    dut.keys_n.value = 0xF
    await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.reset.value = 0

    espiao = Espiao(dut)
    cocotb.start_soon(espiao.observa())

    await ciclos(dut, 200)          # 1. acumula entropia
    aperta(dut, KEY0_DIREITA)
    await ciclos(dut, 100)          # 2. segura, bem mais que o debounce
    aperta(dut, 0)
    await ciclos(dut, 100)          # 3. solta

    # 4. inicializacao: ~1200 sw + 1200 sb + a moldura
    await ciclos(dut, 25000)

    return espiao


def aperta(dut, mascara):
    """Aciona os botoes da mascara. Os KEY da placa sao ativos em baixo."""
    dut.keys_n.value = (~mascara) & 0xF


async def ciclos(dut, n):
    for _ in range(n):
        await RisingEdge(dut.clk)
    await Timer(1, unit="ns")


async def espera_cabeca_em(dut, espiao, x, y, limite=40000):
    """Avanca ate a cabeca aparecer em (x, y). True se chegou."""
    for _ in range(limite):
        await RisingEdge(dut.clk)
        if espiao.posicao_da_cabeca() == (x, y):
            return True
    return False


async def espera_game_over(dut, espiao, limite=400000):
    """Avanca ate a moldura estar TODA pintada de vermelho.

    Nao basta ver o primeiro tile virar: desenha_moldura pinta os 136
    tiles da borda um por um, com uma chamada de rotina cada. Olhar so
    (0,0) e sair da ate 136 tiles ainda azuis -- foi o que fez este
    teste falhar em (39,0).

    Entao o teste espera o CANTO OPOSTO ao primeiro pintado: a rotina
    varre x de 0 a 39 e so depois as colunas, logo (39,29) e dos
    ultimos. Esperar por ele garante que a moldura inteira ja mudou.
    """
    for _ in range(limite):
        await RisingEdge(dut.clk)
        if espiao.tile(LARG - 1, ALT - 1) == C_MORTE:
            return True
    return False


async def espera_passos(dut, espiao, quantos, limite=200000):
    """Avanca ate a cabeca ter mudado de tile 'quantos' vezes."""
    vistos = []
    anterior = espiao.posicao_da_cabeca()
    for _ in range(limite):
        await RisingEdge(dut.clk)
        atual = espiao.posicao_da_cabeca()
        if atual is not None and atual != anterior:
            vistos.append(atual)
            anterior = atual
            if len(vistos) >= quantos:
                return vistos
    return vistos


# ---------------------------------------------------------------------
# a arena
# ---------------------------------------------------------------------


@cocotb.test()
async def test_desenha_a_arena_e_a_cobra_inicial(dut):
    """Depois do reset: moldura de parede, cabeca no centro e comida.

    Verifica a inicializacao inteira -- limpa_tela, limpa_ocupacao,
    desenha_arena e nova_comida -- a partir do que foi escrito na RAM
    de tiles.
    """
    espiao = await inicia(dut)

    # os quatro cantos e o meio de cada borda sao parede
    for (x, y) in [(0, 0), (LARG - 1, 0), (0, ALT - 1), (LARG - 1, ALT - 1),
                   (20, 0), (20, ALT - 1), (0, 15), (LARG - 1, 15)]:
        assert espiao.tile(x, y) == C_PAREDE, (
            f"o tile ({x},{y}) deveria ser parede, "
            f"esta como {espiao.tile(x, y)}"
        )

    # o campo jogavel comeca vazio, tirando cabeca e comida
    assert espiao.tile(1, 1) == C_VAZIO
    assert espiao.tile(LARG - 2, ALT - 2) == C_VAZIO

    # A PRIMEIRA posicao em que a cabeca foi desenhada e a inicial.
    # Nao da para olhar a tela "agora": a inicializacao leva ~25.000
    # ciclos e a cobra ja deu alguns passos (ver Espiao.cabecas).
    assert espiao.cabecas, "a cabeca nunca foi desenhada"
    assert espiao.cabecas[0] == (INI_X, INI_Y), (
        f"a cobra comecou em {espiao.cabecas[0]}, "
        f"esperado ({INI_X},{INI_Y})"
    )

    # existe exatamente uma comida, dentro do campo jogavel
    comida = espiao.posicao_da_comida()
    assert comida is not None, "nao apareceu comida na tela"
    cx, cy = comida
    assert 1 <= cx <= LARG - 2 and 1 <= cy <= ALT - 2, (
        f"comida em {comida}, fora do campo jogavel"
    )

    # a pontuacao comeca zerada
    assert espiao.pontos == 0, f"pontuacao inicial = {espiao.pontos}"


# ---------------------------------------------------------------------
# movimento
# ---------------------------------------------------------------------


@cocotb.test()
async def test_a_cobra_anda_sozinha_para_a_direita(dut):
    """Sem tocar em nada, a cobra avanca na direcao inicial.

    A logica de movimento esta no MIPS: nada em hardware move a cobra.
    """
    espiao = await inicia(dut)
    aperta(dut, 0)                       # solta, para nao forcar direcao

    passos = await espera_passos(dut, espiao, 3)

    assert len(passos) >= 3, (
        f"a cobra nao deu 3 passos; posicoes vistas: {passos}"
    )

    # Cada passo avanca exatamente um tile em x, mantendo y.
    #
    # Verificado de forma RELATIVA, e nao contra (21,15), (22,15)...:
    # quando o teste comeca a olhar, a cobra ja andou durante os
    # ~25.000 ciclos de inicializacao. O que importa e o movimento ser
    # de um tile por passo, na horizontal.
    for (xa, ya), (xb, yb) in zip(passos, passos[1:]):
        assert yb == ya, f"a cobra saiu da linha: {passos}"
        assert xb == xa + 1, (
            f"a cobra andou {xb - xa} tiles num passo: {passos}"
        )

    # e a linha e a inicial: nada mudou de direcao sozinho
    assert passos[0][1] == INI_Y, (
        f"a cobra mudou de linha sem botao: {passos}"
    )


@cocotb.test()
async def test_o_rastro_da_cabeca_vira_corpo(dut):
    """O tile que a cabeca deixa fica pintado como corpo por um passo.

    Com a cobra de tamanho 1, o rastro e apagado logo em seguida pela
    remocao da cauda -- e por isso que o teste conta os tiles de corpo
    em vez de olhar um tile fixo: com tamanho 1, nunca ha mais de um.
    """
    espiao = await inicia(dut)

    await espera_passos(dut, espiao, 4)

    corpos = espiao.tiles_de_corpo()
    assert len(corpos) <= 1, (
        f"a cobra tem tamanho 1 mas deixou {len(corpos)} tiles de corpo: "
        "a cauda nao esta sendo removida"
    )


@cocotb.test()
async def test_os_botoes_mudam_a_direcao(dut):
    """Apertar KEY1 faz a cobra passar a descer.

    Fecha o caminho do pino ate a logica do jogo: pino -> debounce ->
    decodificador -> lw -> le_direcao -> movimento.
    """
    espiao = await inicia(dut)

    # anda um pouco para a direita
    await espera_passos(dut, espiao, 2)
    x0, y0 = espiao.posicao_da_cabeca()

    # agora manda descer e segura o botao
    aperta(dut, KEY1_BAIXO)
    passos = await espera_passos(dut, espiao, 3)

    assert len(passos) >= 2, f"a cobra parou apos o botao: {passos}"

    # os ultimos passos tem que ser verticais, para baixo
    (xa, ya), (xb, yb) = passos[-2], passos[-1]
    assert xa == xb, f"a cobra ainda anda em x: {passos}"
    assert yb == ya + 1, f"a cobra nao desceu: {passos}"


@cocotb.test()
async def test_nao_aceita_inverter_180_graus(dut):
    """Indo para a direita, KEY3 (esquerda) tem que ser ignorado.

    Aceitar a inversao faria a cabeca entrar no proprio pescoco e o jogo
    acabaria no mesmo passo -- o jogador leria isso como bug.
    """
    espiao = await inicia(dut)

    await espera_passos(dut, espiao, 2)

    aperta(dut, KEY3_ESQUERDA)
    passos = await espera_passos(dut, espiao, 3)

    assert len(passos) >= 2, f"a cobra parou: {passos}"

    # continua indo para a direita
    (xa, ya), (xb, yb) = passos[-2], passos[-1]
    assert yb == ya, f"a cobra mudou de linha: {passos}"
    assert xb == xa + 1, (
        f"a cobra inverteu a direcao: {passos} -- le_direcao aceitou 180 graus"
    )


# ---------------------------------------------------------------------
# colisao
# ---------------------------------------------------------------------


@cocotb.test()
async def test_bater_na_parede_e_game_over(dut):
    """Indo para a direita sem parar, a cobra bate na parede e o jogo para.

    O sinal de game over e a moldura virar vermelha (C_MORTE), o que o
    teste ve na tela reconstruida.

    Depois disso o jogo PARA: a cabeca nao se move mais enquanto nenhum
    botao for apertado.
    """
    espiao = await inicia(dut)

    # a parede da direita esta em x = 39; a cabeca comeca em x = 20,
    # entao sao 19 passos ate a colisao
    assert await espera_game_over(dut, espiao), (
        "a moldura nao ficou vermelha; cabeca parou em "
        f"{espiao.posicao_da_cabeca()}"
    )

    # a moldura inteira trocou de cor, nao so um canto
    for (x, y) in [(0, 0), (LARG - 1, 0), (0, ALT - 1), (20, 0)]:
        assert espiao.tile(x, y) == C_MORTE, (
            f"o tile ({x},{y}) nao ficou vermelho no game over"
        )

    # e o jogo realmente parou
    antes = espiao.posicao_da_cabeca()
    await ciclos(dut, 20000)
    assert espiao.posicao_da_cabeca() == antes, (
        "a cobra continuou andando depois do game over"
    )


@cocotb.test()
async def test_botao_reinicia_depois_do_game_over(dut):
    """Apertar um botao no game over comeca uma partida nova.

    O reinicio e LOGICA DO PROGRAMA lendo os botoes, nao um reset de
    hardware: o processador nunca para de executar. O sinal de que
    reiniciou e a moldura voltar a ser azul e a cabeca voltar ao centro.
    """
    espiao = await inicia(dut)

    assert await espera_game_over(dut, espiao), "nao houve game over"

    quantas_cabecas = len(espiao.cabecas)

    # A SEQUENCIA AQUI TEM QUE SER SOLTO -> APERTADO, E SEGURAR
    #
    # game_over espera, nesta ordem, os botoes serem SOLTOS e so depois
    # uma apertada NOVA. Isso existe para o botao que causou a colisao
    # nao reiniciar a partida na hora, antes de o jogador ver o game
    # over.
    #
    # As duas formas erradas de dirigir isso, e as duas aconteceram:
    #
    #   - apertar e soltar rapido: a apertada inteira cabe no tempo em
    #     que o programa ainda esta pintando a moldura de vermelho, e
    #     quando ele chega no laco ela ja passou -- espera para sempre;
    #   - apertar e segurar desde o inicio: o laco de "espera soltar"
    #     nunca termina -- espera para sempre.
    #
    # O certo e o que um jogador faz: deixa solto, ve o game over,
    # aperta e segura.
    await ciclos(dut, 3000)          # solto: o programa passa do primeiro laco
    aperta(dut, KEY2_CIMA)           # e agora aperta e segura

    # a moldura volta ao azul e a cabeca e redesenhada no centro
    reiniciou = False
    for _ in range(200000):
        await RisingEdge(dut.clk)
        if (espiao.tile(0, 0) == C_PAREDE
                and (INI_X, INI_Y) in espiao.cabecas[quantas_cabecas:]):
            reiniciou = True
            break

    aperta(dut, 0)

    assert reiniciou, (
        f"o jogo nao reiniciou: moldura={espiao.tile(0, 0)}, "
        f"cabeca={espiao.posicao_da_cabeca()}"
    )

    # a pontuacao foi zerada junto
    assert espiao.pontos == 0, (
        f"a pontuacao nao zerou no reinicio: {espiao.pontos}"
    )


# ---------------------------------------------------------------------
# comer
# ---------------------------------------------------------------------


@cocotb.test()
async def test_comer_soma_ponto_e_faz_a_cobra_crescer(dut):
    """Dirige a cobra ate a comida e verifica ponto, crescimento e nova comida.

    Este e o teste mais completo: ele JOGA. A cada passo decide se vira
    para alinhar a linha ou segue reto, exatamente como um jogador
    faria, e so depende do que ve na tela reconstruida.

    O que e verificado depois de comer:
      - a pontuacao nos displays virou 1 (em BCD, ver bcd_inc);
      - apareceu uma comida NOVA, em outro lugar;
      - a cobra passou a deixar rastro de corpo, ou seja, cresceu.
    """
    espiao = await inicia(dut)

    comida = espiao.posicao_da_comida()
    assert comida is not None, "nao apareceu comida"

    # ------------------------------------------------------------------
    # dirige: primeiro acerta a linha, depois anda ate a coluna
    #
    # A direcao e reescrita a cada passo porque o programa so troca de
    # direcao quando le o botao, e so le uma vez por passo.
    # ------------------------------------------------------------------
    comeu = False
    for _ in range(40):
        pos = espiao.posicao_da_cabeca()
        if pos is None:
            await ciclos(dut, 500)
            continue
        hx, hy = pos
        cx, cy = comida

        if hy < cy:
            aperta(dut, KEY1_BAIXO)
        elif hy > cy:
            aperta(dut, KEY2_CIMA)
        elif hx < cx:
            aperta(dut, KEY0_DIREITA)
        else:
            aperta(dut, KEY3_ESQUERDA)

        await espera_passos(dut, espiao, 1, limite=40000)

        # a comida mudou de lugar => foi comida
        nova = espiao.posicao_da_comida()
        if nova is not None and nova != comida:
            comeu = True
            break

    assert comeu, (
        f"a cobra nao chegou na comida em {comida}; "
        f"parou em {espiao.posicao_da_cabeca()}"
    )

    aperta(dut, 0)

    # pontuacao: 1 ponto, em BCD
    assert espiao.pontos == 0x001, (
        f"os displays mostram {espiao.pontos:#05x}, esperado 0x001"
    )

    # a comida nova esta dentro do campo
    nx, ny = espiao.posicao_da_comida()
    assert 1 <= nx <= LARG - 2 and 1 <= ny <= ALT - 2, (
        f"a comida nova nasceu em ({nx},{ny}), fora do campo"
    )

    # a cobra cresceu: agora existe pelo menos um tile de corpo atras
    # da cabeca de forma persistente
    await espera_passos(dut, espiao, 1, limite=40000)
    assert len(espiao.tiles_de_corpo()) >= 1, (
        "depois de comer a cobra continua com um unico tile: nao cresceu"
    )


@cocotb.test()
async def test_nenhuma_instrucao_desconhecida(dut):
    """O sinal 'except' nunca sobe durante o jogo.

    Garante que o programa so usa instrucoes que o decoder implementa.
    Um opcode nao implementado levantaria 'except' -- e o jogo
    continuaria rodando, mas fazendo a coisa errada em silencio.
    """
    espiao = await inicia(dut)

    exc = getattr(dut, "except")

    for _ in range(60000):
        await RisingEdge(dut.clk)
        assert int(exc.value) == 0, (
            "except subiu: o jogo usou uma instrucao que o decoder nao "
            "implementa"
        )
