#!/usr/bin/env python3
"""Conteudo da tela do controlador VGA: tiles, paleta e registradores.

O DUT e o mesmo mips_vga, mas com a geometria ENCOLHIDA por generic
(ver o alvo 'vga_tela' da Makefile):

    80 ciclos por linha   x   54 linhas por quadro   =   4.320 ciclos

em vez dos 420.000 ciclos de um quadro real. O motivo esta no
docstring de test_vga.py: para saber em que pixel a varredura esta e
preciso ancorar na descida de vsync, e num quadro real isso custa ~25 s
de simulacao POR TESTE.

O QUE A TELA PEQUENA NAO MUDA

O que esta sendo testado aqui nao depende do tamanho da tela:

  - o tile continua tendo 16x16 pixels;
  - o passo de linha da RAM de tiles continua sendo 40 (o indice e
    y * 40 + x), porque e uma constante do mips_vga e nao um generic --
    entao o calculo de endereco exercitado e o mesmo da FPGA;
  - a paleta, os registradores e a logica de ENABLE e cor de fundo sao
    identicos.

A geometria REAL de 640x480 esta verificada em test_vga.py.

Com 64x48 pixels visiveis a grade fica com 4 x 3 tiles, e o ultimo
tile visivel e o (3,2).

A RAM DE TILES NAO ZERA NO RESET

Pelo mesmo motivo da RAM de dados (ver mips_ram.vhd): um bloco M10K nao
tem reset de conteudo, e exigi-lo impede a inferencia. Como o cocotb
roda todos os testes na MESMA simulacao, os tiles escritos por um teste
sobrevivem ao reset do teste seguinte -- foi exatamente o que fez duas
falhas aparecerem na primeira versao destes testes.

Por isso cada teste comeca com limpa_tela(), que e tambem o que um
programa de verdade faz na inicializacao.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, FallingEdge, Timer
from cocotb.utils import get_sim_time

CLOCK_NS = 40

# geometria reduzida -- TEM que casar com os -g do alvo 'vga_tela'
H_VISIBLE, H_FRONT, H_SYNC, H_BACK = 64, 4, 8, 4
V_VISIBLE, V_FRONT, V_SYNC, V_BACK = 48, 2, 2, 2

H_TOTAL = H_VISIBLE + H_FRONT + H_SYNC + H_BACK      # 80
V_TOTAL = V_VISIBLE + V_FRONT + V_SYNC + V_BACK      # 54

LINHA_DO_VSYNC = V_VISIBLE + V_FRONT                 # 50

# registradores
REG_STATUS = 0x0
REG_CONTROL = 0x4

# bits de STATUS
ST_VBLANK = 0x1
ST_FRAME = 0x2

# bits de CONTROL
CT_ENABLE = 0x1
CT_CLR_FRAME = 0x2

# paleta de mips_vga.vhd, para conferir a cor que sai
PALETA = {
    0x0: (0x0, 0x0, 0x0),     # vazio / fundo
    0x1: (0x0, 0xF, 0x0),     # corpo da cobra
    0x2: (0x8, 0xF, 0x8),     # cabeca
    0x3: (0xF, 0x0, 0x0),     # comida
    0x4: (0x0, 0x0, 0xF),     # parede
    0x5: (0xF, 0xF, 0xF),     # branco
    0x6: (0xF, 0xF, 0x0),     # amarelo
}

# passo de linha da RAM de tiles: constante do mips_vga, nao generic
TILES_X = 40
N_TILES = 2048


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


async def escreve_reg(dut, addr, data):
    dut.reg_sel.value = 1
    dut.reg_addr.value = addr
    dut.reg_din.value = data
    dut.reg_we.value = 1
    await RisingEdge(dut.clk)
    dut.reg_we.value = 0
    dut.reg_sel.value = 0
    await Timer(1, unit="ns")


async def le_reg(dut, addr):
    dut.reg_sel.value = 1
    dut.reg_addr.value = addr
    await Timer(1, unit="ns")
    valor = int(dut.reg_dout.value)
    dut.reg_sel.value = 0
    return valor


async def escreve_tile(dut, x, y, codigo):
    """Pinta o tile (x, y). E o que um sw do MIPS faz."""
    dut.tile_sel.value = 1
    dut.tile_addr.value = y * TILES_X + x
    dut.tile_din.value = codigo
    dut.tile_we.value = 1
    await RisingEdge(dut.clk)
    dut.tile_we.value = 0
    dut.tile_sel.value = 0
    await Timer(1, unit="ns")


async def limpa_tela(dut):
    """Zera a RAM de tiles inteira.

    Necessario porque a RAM nao zera no reset e o cocotb roda todos os
    testes na mesma simulacao (ver o docstring do modulo).
    """
    dut.tile_sel.value = 1
    dut.tile_din.value = 0
    dut.tile_we.value = 1
    for i in range(N_TILES):
        dut.tile_addr.value = i
        await RisingEdge(dut.clk)
    dut.tile_we.value = 0
    dut.tile_sel.value = 0
    await Timer(1, unit="ns")


def rgb(dut):
    return (int(dut.vga_r.value), int(dut.vga_g.value), int(dut.vga_b.value))


class Varredura:
    """Acompanha onde a varredura esta, contando ciclos de clock.

    Ancora na descida de vsync (pixel 0 da linha 50 nesta geometria) e
    dali em diante so soma ciclos: cada ciclo e um pixel, cada H_TOTAL
    ciclos uma linha.

    Ancorar numa borda tambem resolve, de graca, o atraso de um ciclo
    que o mips_vga aplica ao sincronismo para casar com a leitura
    registrada da RAM de tiles: hsync, vsync e RGB saem todos atrasados
    do MESMO ciclo, logo uma contagem relativa a uma borda ja esta
    compensada.

    Os pontos devem ser pedidos em ORDEM DE VARREDURA. Pedir um ponto
    que ja passou e permitido, mas custa esperar o quadro seguinte.

    A POSICAO VEM DO TEMPO DE SIMULACAO, NAO DE UM CONTADOR PROPRIO

    A primeira versao guardava "quantos ciclos andei desde a ancora" e
    somava a cada pixel() -- e errava, porque entre a ancora e a amostra
    o teste tambem gasta ciclos escrevendo tiles e registradores (cada
    escreve_tile e uma borda de clock). Com quatro escritas o teste
    amostrava quatro pixels adiante e acusava a cor do tile vizinho: um
    erro que PARECE bug de hardware.

    Derivando a posicao do tempo de simulacao, qualquer ciclo gasto por
    fora ja esta contabilizado.
    """

    def __init__(self, dut):
        self.dut = dut
        self.t_ancora = 0       # tempo (ns) em que a ancora aconteceu
        self.pos_ancora = 0     # pixel que estava na saida naquele momento
        self.base = 0           # inicio do quadro que esta sendo amostrado

    async def ancora(self):
        await FallingEdge(self.dut.vga_vs)
        self.t_ancora = get_sim_time("ns")
        self.pos_ancora = LINHA_DO_VSYNC * H_TOTAL
        # as amostras vao para o quadro SEGUINTE, que ainda nao comecou
        self.base = V_TOTAL * H_TOTAL

    def _posicao(self):
        """Em que pixel a saida esta agora, contado desde a ancora."""
        decorrido = get_sim_time("ns") - self.t_ancora
        return self.pos_ancora + round(decorrido / CLOCK_NS)

    async def pixel(self, x, y):
        """Avanca ate o pixel (x, y) e devolve a cor que esta saindo."""
        alvo = self.base + y * H_TOTAL + x
        while alvo < self._posicao():
            # ponto ja passou: so no proximo quadro
            self.base += V_TOTAL * H_TOTAL
            alvo += V_TOTAL * H_TOTAL

        for _ in range(alvo - self._posicao()):
            await RisingEdge(self.dut.clk)
        await Timer(1, unit="ns")
        return rgb(self.dut)


# ---------------------------------------------------------------------
# a geometria reduzida e a que o teste acha que e
# ---------------------------------------------------------------------


@cocotb.test()
async def test_geometria_reduzida_bate_com_os_generics(dut):
    """Trava a correspondencia entre este arquivo e os -g da Makefile.

    Se alguem mudar os generics do alvo 'vga_tela' e esquecer de mudar
    as constantes aqui, todos os outros testes deste arquivo passariam a
    amostrar o pixel errado -- e falhariam com mensagens de cor, que
    apontam para o lugar errado. Este teste falha primeiro, e com a
    mensagem certa.
    """
    await inicia(dut)

    await FallingEdge(dut.vga_hs)
    t0 = get_sim_time("ns")
    await FallingEdge(dut.vga_hs)
    t1 = get_sim_time("ns")

    ciclos = round((t1 - t0) / CLOCK_NS)
    assert ciclos == H_TOTAL, (
        f"a linha tem {ciclos} ciclos, mas este arquivo assume "
        f"{H_TOTAL}: os generics do alvo 'vga_tela' mudaram?"
    )


# ---------------------------------------------------------------------
# RAM de tiles e paleta
# ---------------------------------------------------------------------


@cocotb.test()
async def test_tile_escrito_aparece_no_pixel_certo(dut):
    """Um tile escrito pelo processador pinta seus 16x16 pixels.

    Confere os quatro cantos de um tile, o primeiro pixel do tile
    seguinte e o primeiro pixel da linha de tiles de baixo. E o teste
    que pega erro no calculo do indice (y * 40 + x) e troca de eixo.
    """
    await inicia(dut)
    await limpa_tela(dut)

    varredura = Varredura(dut)

    # escreve durante o apagamento vertical, como o jogo faz
    await varredura.ancora()
    await escreve_tile(dut, 0, 0, 0x3)      # vermelho
    await escreve_tile(dut, 1, 0, 0x4)      # azul
    await escreve_tile(dut, 0, 1, 0x1)      # verde  -> indice 40
    await escreve_tile(dut, 3, 2, 0x6)      # amarelo, ultimo tile visivel

    # Pontos em ORDEM DE VARREDURA, para tudo sair num unico quadro.
    esperado = [
        # cantos e centro do tile (0,0), todo vermelho
        ((0, 0), 0x3), ((15, 0), 0x3),
        # o tile (1,0) comeca exatamente no pixel 16
        ((16, 0), 0x4),
        ((7, 7), 0x3),
        ((0, 15), 0x3), ((15, 15), 0x3),
        # a linha 16 ja e o tile (0,1): se os eixos estiverem trocados,
        # aqui sai azul em vez de verde
        ((0, 16), 0x1),
        # um tile nunca escrito continua vazio
        ((32, 32), 0x0),
        # ultimo tile visivel, pixels (48..63, 32..47)
        ((63, 47), 0x6),
    ]

    for (x, y), codigo in esperado:
        cor = await varredura.pixel(x, y)
        assert cor == PALETA[codigo], (
            f"pixel ({x},{y}) deveria ser o codigo {codigo:X} "
            f"{PALETA[codigo]}, saiu {cor}"
        )


@cocotb.test()
async def test_cor_de_fundo_vale_para_os_tiles_vazios(dut):
    """CONTROL(7..4) troca a cor dos tiles de codigo 0.

    Permite limpar a tela inteira sem escrever 1200 palavras.
    """
    await inicia(dut)
    await limpa_tela(dut)

    varredura = Varredura(dut)
    await varredura.ancora()
    await escreve_tile(dut, 0, 0, 0x3)                            # pintado
    await escreve_reg(dut, REG_CONTROL, CT_ENABLE | (0x4 << 4))   # fundo azul

    # o tile pintado NAO muda
    cor = await varredura.pixel(0, 0)
    assert cor == PALETA[0x3], f"tile pintado saiu {cor}"

    # e o tile vazio passa a usar a cor de fundo
    cor = await varredura.pixel(32, 32)
    assert cor == PALETA[0x4], f"fundo saiu {cor}"


@cocotb.test()
async def test_escrita_sem_select_nao_altera_a_tela(dut):
    """Sem tile_sel, we nao pode escrever.

    E o que garante que uma escrita destinada a outro periferico (ou a
    RAM de dados) nao suje a tela -- o decodificador de enderecos do
    mips_soc depende disso.
    """
    await inicia(dut)
    await limpa_tela(dut)

    # a cor de fundo pode ter sobrado do teste anterior
    await escreve_reg(dut, REG_CONTROL, CT_ENABLE)

    varredura = Varredura(dut)
    await varredura.ancora()

    # we ativo, sel INATIVO: tem que ser ignorado
    dut.tile_sel.value = 0
    dut.tile_addr.value = 0
    dut.tile_din.value = 0x5
    dut.tile_we.value = 1
    await RisingEdge(dut.clk)
    dut.tile_we.value = 0
    await Timer(1, unit="ns")

    cor = await varredura.pixel(0, 0)
    assert cor == PALETA[0x0], f"a tela foi escrita sem select: {cor}"


@cocotb.test()
async def test_rgb_e_preto_fora_da_regiao_visivel(dut):
    """Durante o apagamento o RGB TEM que ser zero.

    O monitor usa o nivel do apagamento como referencia de preto. Mandar
    cor ali desregula o ganho e a imagem sai lavada.
    """
    await inicia(dut)
    await limpa_tela(dut)
    await escreve_reg(dut, REG_CONTROL, CT_ENABLE)

    # pinta a tela toda de branco, para o teste ter o que errar
    for y in range(3):
        for x in range(4):
            await escreve_tile(dut, x, y, 0x5)

    # no meio do pulso de hsync, bem dentro do apagamento horizontal
    await FallingEdge(dut.vga_hs)
    for _ in range(H_SYNC // 2):
        await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert rgb(dut) == (0, 0, 0), f"RGB {rgb(dut)} no apagamento horizontal"

    # e no meio do apagamento vertical
    await FallingEdge(dut.vga_vs)
    for _ in range(H_TOTAL + H_TOTAL // 2):
        await RisingEdge(dut.clk)
    await Timer(1, unit="ns")
    assert rgb(dut) == (0, 0, 0), f"RGB {rgb(dut)} no apagamento vertical"


# ---------------------------------------------------------------------
# registradores
# ---------------------------------------------------------------------


@cocotb.test()
async def test_flag_de_quadro_e_pegajosa_e_limpa_por_escrita(dut):
    """A flag FRAME sobe uma vez por quadro e espera ser reconhecida.

    E o mecanismo que o jogo usa para rodar a 59,5 passos por segundo em
    vez de milhares. Se a flag fosse um pulso de um ciclo, o programa
    teria 40 ns para ve-la e perderia praticamente todos os quadros.
    """
    await inicia(dut)

    # o apagamento vertical comeca na linha V_VISIBLE e a flag sobe ali
    await FallingEdge(dut.vga_vs)
    st = await le_reg(dut, REG_STATUS)
    assert st & ST_FRAME, "a flag de quadro nao subiu"
    assert st & ST_VBLANK, "VBLANK deveria estar em 1 durante o vsync"

    # pegajosa: continua la varios ciclos depois
    for _ in range(50):
        await RisingEdge(dut.clk)
    st = await le_reg(dut, REG_STATUS)
    assert st & ST_FRAME, "a flag nao e pegajosa: caiu sozinha"

    # o programa reconhece escrevendo o bit de clear
    await escreve_reg(dut, REG_CONTROL, CT_ENABLE | CT_CLR_FRAME)
    st = await le_reg(dut, REG_STATUS)
    assert not (st & ST_FRAME), "a escrita nao limpou a flag"

    # e sobe de novo no quadro seguinte
    await FallingEdge(dut.vga_vs)
    st = await le_reg(dut, REG_STATUS)
    assert st & ST_FRAME, "a flag nao voltou no quadro seguinte"


@cocotb.test()
async def test_vblank_acompanha_a_regiao_visivel(dut):
    """VBLANK e nivel: '1' fora da area visivel, '0' dentro."""
    await inicia(dut)

    # dentro da area visivel
    varredura = Varredura(dut)
    await varredura.ancora()
    await varredura.pixel(32, 24)
    st = await le_reg(dut, REG_STATUS)
    assert not (st & ST_VBLANK), "VBLANK em 1 no meio da tela"

    # no apagamento
    await FallingEdge(dut.vga_vs)
    st = await le_reg(dut, REG_STATUS)
    assert st & ST_VBLANK, "VBLANK em 0 durante o apagamento"


@cocotb.test()
async def test_control_e_legivel_de_volta(dut):
    """O que foi escrito em CONTROL volta na leitura."""
    await inicia(dut)

    await escreve_reg(dut, REG_CONTROL, CT_ENABLE | (0xA << 4))
    valor = await le_reg(dut, REG_CONTROL)

    assert valor & CT_ENABLE, "ENABLE nao ficou ligado"
    assert (valor >> 4) & 0xF == 0xA, (
        f"cor de fundo voltou como {(valor >> 4) & 0xF:X}, esperado A"
    )


@cocotb.test()
async def test_enable_apaga_a_imagem_mas_nao_o_sincronismo(dut):
    """ENABLE = 0 deixa a tela preta e MANTEM hsync/vsync.

    Cortar o sincronismo faria o monitor perder o modo de video e
    mostrar "sem sinal", que demora segundos para voltar. Apagando so o
    RGB, a tela fica preta e o monitor continua travado.
    """
    await inicia(dut)
    await limpa_tela(dut)

    varredura = Varredura(dut)
    await varredura.ancora()
    await escreve_tile(dut, 0, 0, 0x5)                 # branco
    await escreve_reg(dut, REG_CONTROL, 0)             # ENABLE = 0

    cor = await varredura.pixel(0, 0)
    assert cor == (0, 0, 0), f"ENABLE=0 mas saiu {cor}"

    # O sincronismo continua. Medido pelo TEMPO entre duas descidas de
    # hsync, que e uma linha inteira.
    await FallingEdge(dut.vga_hs)
    t0 = get_sim_time("ns")
    await FallingEdge(dut.vga_hs)
    t1 = get_sim_time("ns")

    ciclos = round((t1 - t0) / CLOCK_NS)
    assert ciclos == H_TOTAL, (
        f"com ENABLE=0 a linha passou a ter {ciclos} ciclos"
    )

    # Religando, a imagem volta. Reancora porque a medicao acima andou
    # no tempo sem a Varredura acompanhar.
    await escreve_reg(dut, REG_CONTROL, CT_ENABLE)
    await varredura.ancora()
    cor = await varredura.pixel(0, 0)
    assert cor == PALETA[0x5], f"apos religar saiu {cor}"
