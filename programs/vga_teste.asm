# -------------------------------------------------------------------------
# vga_teste.asm -- validacao do hardware na PLACA (conceito A)
#
# Programa para rodar na DE0-CV antes do jogo, e confirmar com os olhos
# que cada pedaco do conceito A funciona. Se este programa der a imagem
# descrita abaixo, o snake.asm tem tudo o que precisa.
#
# O QUE APARECE NA TELA
#
#   - uma MOLDURA azul em volta da grade de 40 x 30 tiles. Prova a
#     geometria: se a moldura nao fechar nos quatro lados, o calculo de
#     endereco do tile (y * 40 + x) esta errado;
#   - uma FAIXA com as 16 cores da paleta, na terceira linha de tiles,
#     da esquerda para a direita. Prova a paleta e a RAM de tiles;
#   - QUATRO BLOCOS no centro, um por botao. Cada bloco acende em
#     branco enquanto o KEY correspondente esta apertado e volta a
#     preto quando solta.
#
#   Os displays HEX mostram, em hexadecimal, quantos quadros ja
#   passaram: eles so avancam se a flag de quadro do VGA estiver
#   subindo, ou seja, se a varredura esta rodando.
#
# COMO TESTAR
#
#   1. SW(9) para cima e para baixo (reset): a imagem aparece.
#   2. SW(8) em '0' para os displays mostrarem o contador de quadros.
#   3. Aperte KEY0..KEY3: cada um acende seu bloco no centro.
#      Os LEDR(7..4) acendem junto -- eles mostram o sinal JA filtrado
#      pelo debounce, entao LED aceso e processador vendo a apertada
#      sao a mesma coisa.
#   4. O contador nos displays avanca ~59 vezes por segundo.
#
# O que cada observacao descarta:
#
#   imagem estavel         -> hsync/vsync e pixel clock corretos
#   moldura fechada        -> endereco do tile correto
#   faixa com 16 cores     -> paleta e escrita na RAM de tiles
#   blocos respondendo     -> botoes, debounce, decodificador
#   contador avancando     -> flag de quadro do VGA
#
# MAPA DE MEMORIA (ver mips_soc.vhd)
#
#   0x1100_0000  VGA STATUS / CONTROL
#   0x1200_0000  RAM de tiles
#   0x1300_0000  botoes
#   0x1600_0000  displays
# -------------------------------------------------------------------------

        .equ VGA_BASE,    0x11000000
        .equ VGA_STATUS,  0x0
        .equ VGA_CONTROL, 0x4
        .equ ST_FRAME,    0x2
        .equ CT_ENABLE,   0x1
        .equ CT_CLR_FRAME, 0x2

        .equ TILE_BASE,   0x12000000
        .equ BTN_BASE,    0x13000000
        .equ HEX_BASE,    0x16000000

        .equ LARGURA,     40
        .equ ALTURA,      30

        # codigos de cor da paleta (ver mips_vga.vhd)
        .equ COR_VAZIO,   0
        .equ COR_PAREDE,  4
        .equ COR_BRANCO,  5

        .text

main:
        # bases que ficam em registradores durante todo o programa
        li   $s0, TILE_BASE
        li   $s1, VGA_BASE
        li   $s2, BTN_BASE
        li   $s3, HEX_BASE

        # liga a imagem, fundo preto
        li   $t0, CT_ENABLE
        sw   $t0, VGA_CONTROL($s1)

        jal  limpa_tela
        jal  desenha_moldura
        jal  desenha_paleta

        # contador de quadros, mostrado nos displays
        li   $s4, 0

laco_principal:
        jal  espera_quadro

        addiu $s4, $s4, 1
        sw   $s4, 0($s3)            # displays = numero do quadro

        jal  mostra_botoes

        b    laco_principal

# -------------------------------------------------------------------------
# escreve_tile -- pinta um tile
#
#   $a0 = x        (0..39)
#   $a1 = y        (0..29)
#   $a2 = codigo   (0..15)
#
# O endereco do tile (x,y) e
#
#     TILE_BASE + 4 * (y * 40 + x)  =  TILE_BASE + y * 160 + x * 4
#
# e y * 160 sai de dois deslocamentos somados:
#
#     y * 160 = y * 128 + y * 32 = (y << 7) + (y << 5)
#
# Nenhuma multiplicacao: 160 nao e potencia de 2, mas e soma de duas.
# Usar mult aqui funcionaria, mas custaria dois ciclos de latencia
# conceitual a mais e um par de instrucoes para tirar o resultado de LO.
# -------------------------------------------------------------------------
escreve_tile:
        sll  $t0, $a1, 7            # y * 128
        sll  $t1, $a1, 5            # y * 32
        addu $t0, $t0, $t1          # y * 160
        sll  $t2, $a0, 2            # x * 4
        addu $t0, $t0, $t2
        addu $t0, $t0, $s0          # + base
        sw   $a2, 0($t0)
        jr   $ra

# -------------------------------------------------------------------------
# limpa_tela -- zera os 1200 tiles
#
# Percorre a RAM de tiles linearmente, sem calcular (x,y): os 1200
# tiles ocupam palavras consecutivas.
# -------------------------------------------------------------------------
limpa_tela:
        move $t0, $s0               # ponteiro
        li   $t1, 1200              # tiles restantes
        li   $t2, COR_VAZIO

limpa_laco:
        sw   $t2, 0($t0)
        addiu $t0, $t0, 4
        addiu $t1, $t1, -1
        bnez $t1, limpa_laco

        jr   $ra

# -------------------------------------------------------------------------
# desenha_moldura -- parede azul nas quatro bordas da grade
#
# Usa $s5 em vez de $ra para poder chamar escreve_tile: este
# processador nao tem pilha montada, e jal sobrescreve $ra.
# -------------------------------------------------------------------------
desenha_moldura:
        move $s5, $ra

        # linhas de cima e de baixo
        li   $s6, 0                 # x
moldura_h:
        move $a0, $s6
        li   $a1, 0
        li   $a2, COR_PAREDE
        jal  escreve_tile

        move $a0, $s6
        li   $a1, ALTURA
        addiu $a1, $a1, -1          # ALTURA - 1
        li   $a2, COR_PAREDE
        jal  escreve_tile

        addiu $s6, $s6, 1
        li   $t0, LARGURA
        bne  $s6, $t0, moldura_h

        # colunas da esquerda e da direita
        li   $s6, 0                 # y
moldura_v:
        li   $a0, 0
        move $a1, $s6
        li   $a2, COR_PAREDE
        jal  escreve_tile

        li   $a0, LARGURA
        addiu $a0, $a0, -1          # LARGURA - 1
        move $a1, $s6
        li   $a2, COR_PAREDE
        jal  escreve_tile

        addiu $s6, $s6, 1
        li   $t0, ALTURA
        bne  $s6, $t0, moldura_v

        move $ra, $s5
        jr   $ra

# -------------------------------------------------------------------------
# desenha_paleta -- as 16 cores em sequencia, na linha 3 da grade
#
# E a prova visual da paleta: 16 blocos de cores diferentes. Dois
# blocos iguais lado a lado denunciam um erro no case da paleta.
# -------------------------------------------------------------------------
desenha_paleta:
        move $s5, $ra

        li   $s6, 0                 # codigo de cor, tambem usado como x
paleta_laco:
        addiu $a0, $s6, 2           # x = codigo + 2, para nao cobrir a borda
        li   $a1, 3
        move $a2, $s6
        jal  escreve_tile

        addiu $s6, $s6, 1
        li   $t0, 16
        bne  $s6, $t0, paleta_laco

        move $ra, $s5
        jr   $ra

# -------------------------------------------------------------------------
# mostra_botoes -- um bloco no centro por botao apertado
#
# Os quatro blocos ficam em (18,14), (20,14), (18,16) e (20,16): um por
# bit do registrador de botoes.
# -------------------------------------------------------------------------
mostra_botoes:
        move $s5, $ra

        lw   $s6, 0($s2)            # estado dos botoes

        # KEY0 -> (18,14)
        li   $a0, 18
        li   $a1, 14
        andi $t0, $s6, 0x1
        jal  cor_do_bit
        jal  escreve_tile

        # KEY1 -> (20,14)
        li   $a0, 20
        li   $a1, 14
        andi $t0, $s6, 0x2
        jal  cor_do_bit
        jal  escreve_tile

        # KEY2 -> (18,16)
        li   $a0, 18
        li   $a1, 16
        andi $t0, $s6, 0x4
        jal  cor_do_bit
        jal  escreve_tile

        # KEY3 -> (20,16)
        li   $a0, 20
        li   $a1, 16
        andi $t0, $s6, 0x8
        jal  cor_do_bit
        jal  escreve_tile

        move $ra, $s5
        jr   $ra

# -------------------------------------------------------------------------
# cor_do_bit -- $a2 = branco se $t0 != 0, preto caso contrario
#
# Nao usa jal nem $ra para nada alem do retorno imediato, e por isso
# pode ser chamada no meio de mostra_botoes (que guardou seu proprio
# retorno em $s5).
# -------------------------------------------------------------------------
cor_do_bit:
        li   $a2, COR_VAZIO
        beqz $t0, cor_pronta
        li   $a2, COR_BRANCO
cor_pronta:
        jr   $ra

# -------------------------------------------------------------------------
# espera_quadro -- bloqueia ate o VGA terminar de desenhar um quadro
#
# A flag FRAME e pegajosa: sobe no inicio do apagamento vertical e fica
# la ate ser reconhecida. Por isso o laco nunca perde um quadro, mesmo
# que o programa demore mais que o apagamento para voltar aqui.
#
# Desenhar durante o apagamento tambem evita "tearing": a varredura nao
# esta lendo a area visivel enquanto os tiles mudam.
# -------------------------------------------------------------------------
espera_quadro:
        lw   $t0, VGA_STATUS($s1)
        andi $t0, $t0, ST_FRAME
        beqz $t0, espera_quadro

        li   $t0, CT_ENABLE
        ori  $t0, $t0, CT_CLR_FRAME
        sw   $t0, VGA_CONTROL($s1)

        jr   $ra
