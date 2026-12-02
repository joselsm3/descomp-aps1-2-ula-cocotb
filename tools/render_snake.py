#!/usr/bin/env python3
"""Converte a captura do jogo em imagem.

Le os arquivos que o alvo 'captura' da Makefile grava em build/ e
escreve em docs/:

    snake.gif        animacao do jogo, 320x240 (8 px por tile)
    snake.png        um quadro, 640x480 (16 px por tile, tamanho real)
    vga_frame.png    o quadro capturado dos PINOS VGA, se existir

POR QUE ISTO RODA FORA DO CONTAINER

A imagem do CI (rafaelcorsi/pl-descomp-cocotb) nao tem Pillow. Em vez
de instalar algo no container, a simulacao grava texto puro e a
conversao acontece aqui -- que tambem e mais facil de inspecionar: o
build/snake_frames.txt e legivel, uma linha por quadro.

A PALETA E A MESMA DO HARDWARE

Os valores abaixo sao os de src/mips_vga.vhd, com cada nibble
replicado para 8 bits (0xA -> 0xAA), que e o que o DAC resistivo de 4
bits da DE0-CV faz. Entao a cor na imagem e a cor que sai no pino.

O QUE ESTA IMAGEM E, E O QUE NAO E

E o conteudo da RAM de tiles, reconstruido das escritas que o
processador fez no barramento durante a simulacao -- ou seja, o que o
programa desenhou. NAO e uma foto da placa.

Para fechar essa lacuna existe o alvo 'captura-vga', que amostra os
pinos vga_r/g/b pixel por pixel na geometria real e grava um PPM. Se o
vga_frame.png bate com o snake.png, o caminho
tile -> paleta -> pixel -> pino esta provado de ponta a ponta.

USO

    python tools/render_snake.py
    python tools/render_snake.py --tile 16 --ms 125
"""

import argparse
import sys
from pathlib import Path

try:
    from PIL import Image
except ImportError:
    print(
        "erro: este script precisa do Pillow.\n"
        "      pip install Pillow",
        file=sys.stderr,
    )
    raise SystemExit(1)

RAIZ = Path(__file__).resolve().parent.parent
ENTRADA = RAIZ / "build" / "snake_frames.txt"
PPM = RAIZ / "build" / "vga_frame.ppm"
DESTINO = RAIZ / "docs"


def nib(v: int) -> int:
    """Replica um nibble em 8 bits: 0xA -> 0xAA. E o que o DAC faz."""
    return (v << 4) | v


# paleta de src/mips_vga.vhd
PALETA = [
    (nib(0x0), nib(0x0), nib(0x0)),   # 0  vazio / fundo
    (nib(0x0), nib(0xF), nib(0x0)),   # 1  corpo da cobra
    (nib(0x8), nib(0xF), nib(0x8)),   # 2  cabeca
    (nib(0xF), nib(0x0), nib(0x0)),   # 3  comida
    (nib(0x0), nib(0x0), nib(0xF)),   # 4  parede
    (nib(0xF), nib(0xF), nib(0xF)),   # 5  branco
    (nib(0xF), nib(0xF), nib(0x0)),   # 6  amarelo
    (nib(0x0), nib(0xF), nib(0xF)),   # 7  ciano
    (nib(0xF), nib(0x0), nib(0xF)),   # 8  magenta
    (nib(0x8), nib(0x8), nib(0x8)),   # 9  cinza
    (nib(0x0), nib(0x8), nib(0x0)),   # 10 verde escuro
    (nib(0x8), nib(0x0), nib(0x0)),   # 11 vermelho escuro (game over)
    (nib(0x0), nib(0x0), nib(0x8)),   # 12 azul escuro
    (nib(0xF), nib(0x8), nib(0x0)),   # 13 laranja
    (nib(0x8), nib(0x4), nib(0x0)),   # 14 marrom
    (nib(0xC), nib(0xC), nib(0xC)),   # 15 cinza claro
]


def le_captura(caminho: Path):
    """Devolve (largura, altura, [(pontos, [codigos])])."""
    if not caminho.exists():
        print(
            f"erro: {caminho} nao existe.\n"
            "      Rode primeiro:  ./run_tests.sh captura",
            file=sys.stderr,
        )
        raise SystemExit(1)

    largura = altura = None
    quadros = []

    for linha in caminho.read_text(encoding="ascii").splitlines():
        linha = linha.strip()
        if not linha:
            continue
        if linha.startswith("#"):
            for campo in linha.lstrip("#").split():
                chave, _, valor = campo.partition("=")
                if chave == "largura":
                    largura = int(valor)
                elif chave == "altura":
                    altura = int(valor)
            continue

        pontos_hex, _, grade = linha.partition(" ")
        quadros.append((int(pontos_hex, 16), [int(c, 16) for c in grade]))

    if largura is None or altura is None:
        raise SystemExit("erro: cabecalho da captura sem largura/altura")

    esperado = largura * altura
    for i, (_, grade) in enumerate(quadros):
        if len(grade) != esperado:
            raise SystemExit(
                f"erro: quadro {i} tem {len(grade)} tiles, esperado {esperado}"
            )

    return largura, altura, quadros


def desenha(grade, largura, altura, px):
    """Um quadro como imagem RGB, px pixels por tile."""
    # monta na resolucao da GRADE e amplia com NEAREST: cada tile vira
    # um quadrado de cor solida, sem suavizar a borda -- que e
    # exatamente o que o hardware faz
    pequena = Image.new("RGB", (largura, altura))
    pequena.putdata([PALETA[c & 0xF] for c in grade])
    return pequena.resize((largura * px, altura * px), Image.NEAREST)


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--tile", type=int, default=8,
                    help="pixels por tile no GIF (padrao 8 -> 320x240)")
    ap.add_argument("--ms", type=int, default=100,
                    help="duracao de cada quadro no GIF, em ms (padrao 100)")
    args = ap.parse_args(argv)

    largura, altura, quadros = le_captura(ENTRADA)
    DESTINO.mkdir(parents=True, exist_ok=True)

    print(f"{len(quadros)} quadros de {largura}x{altura} tiles")

    # --- animacao ----------------------------------------------------
    imagens = [desenha(g, largura, altura, args.tile) for _, g in quadros]
    gif = DESTINO / "snake.gif"
    imagens[0].save(
        gif,
        save_all=True,
        append_images=imagens[1:],
        duration=args.ms,
        loop=0,
        optimize=True,
    )
    tam = gif.stat().st_size / 1024
    print(f"  {gif.relative_to(RAIZ)}  "
          f"{imagens[0].width}x{imagens[0].height}, {tam:.0f} KB")

    # --- um quadro em tamanho real -----------------------------------
    #
    # Escolhe o quadro de maior pontuacao: e o que tem mais cobra na
    # tela, ou seja, o mais informativo.
    melhor = max(range(len(quadros)), key=lambda i: quadros[i][0])
    pontos, grade = quadros[melhor]
    png = DESTINO / "snake.png"
    desenha(grade, largura, altura, 16).save(png)
    print(f"  {png.relative_to(RAIZ)}  640x480, quadro {melhor} "
          f"(pontuacao {pontos:#05x})")

    # --- o quadro capturado dos pinos, se existir ---------------------
    if PPM.exists():
        with Image.open(PPM) as im:
            saida = DESTINO / "vga_frame.png"
            im.convert("RGB").save(saida)
            print(f"  {saida.relative_to(RAIZ)}  {im.width}x{im.height}  "
                  "<- captura dos PINOS VGA")
    else:
        print("  (sem build/vga_frame.ppm; rode './run_tests.sh captura-vga' "
              "para a captura dos pinos)")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
