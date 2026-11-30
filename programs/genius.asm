# -------------------------------------------------------------------------
# genius.asm -- aplicacao interativa do conceito A+
#
# Jogo da memoria (Genius / Simon) rodando NO PROCESSADOR MIPS, com
# entrada e saida pela UART. Toda a logica -- geracao da sequencia,
# comparacao, pontuacao, mensagens -- e executada pelo MIPS; o
# hardware so serializa bytes.
#
# COMO JOGA
#
#   1. O jogo mostra uma sequencia de letras (A, B, C ou D), uma por
#      rodada, cada vez mais longa.
#   2. Voce digita a sequencia inteira de volta.
#   3. Acertou: a sequencia cresce e o jogo continua.
#      Errou: fim de jogo, com a pontuacao.
#   4. A cada partida a sequencia e diferente (ver "aleatoriedade").
#
# POR QUE ISSO E INTERATIVO DE VERDADE
#
# A sequencia nao e fixa: ela depende de QUANDO o jogador aperta a
# tecla. O programa conta ciclos enquanto espera a entrada e usa essa
# contagem para semear o gerador pseudoaleatorio. Duas partidas nunca
# saem iguais, e o jogo reage ao que o jogador digita, caractere por
# caractere.
#
# ALEATORIEDADE
#
# Gerador congruencial linear (LCG):
#
#     semente = (semente * 1103515245 + 12345) mod 2^32
#
# e os bits 17 e 16 escolhem a letra. Multiplicacao de 32 bits usa
# mult/mflo (conceito B+); os bits saem com srl + andi.
#
# Usar os bits ALTOS, e nao os baixos, e importante: num LCG os bits
# menos significativos tem periodo curtissimo (o bit 0 alterna
# 0,1,0,1...). Com os bits baixos a "sequencia aleatoria" seria quase
# periodica e o jogo ficaria previsivel.
#
# MEMORIA USADA
#
#   0x0000..0x00FF  sequencia sorteada (1 byte por rodada, max 256)
#   0x0200          semente do gerador
#
# MAPA DE I/O (ver mips_soc.vhd)
#
#   0x1000_0000  UART DATA
#   0x1000_0004  UART STATUS   bit0 TX_READY, bit1 RX_VALID
# -------------------------------------------------------------------------

        .equ UART_BASE,   0x10000000
        .equ UART_DATA,   0x0
        .equ UART_STATUS, 0x4
        .equ TX_READY,    0x1
        .equ RX_VALID,    0x2

        .equ SEQ_BASE,    0x0000
        .equ SEMENTE,     0x0200
        .equ MAX_RODADAS, 32

        .text

main:
        li   $s7, UART_BASE         # base da UART, fixa todo o programa

        jal  msg_titulo

        # ---------------------------------------------------------------
        # Semeia o gerador com o tempo de reacao do jogador.
        # Enquanto espera a tecla, conta ciclos: o valor final depende
        # de quando a pessoa aperta, o que da partidas diferentes.
        # ---------------------------------------------------------------
        li   $s6, 0                 # contador de ciclos
semeia:
        addi $s6, $s6, 1
        lw   $t8, UART_STATUS($s7)
        andi $t8, $t8, RX_VALID
        beqz $t8, semeia

        lw   $t0, UART_DATA($s7)    # consome a tecla
        add  $s6, $s6, $t0          # mistura o valor da tecla tambem
        sw   $s6, SEMENTE($zero)

        # ---------------------------------------------------------------
        # $s5 = numero de rodadas ja vencidas (= tamanho da sequencia)
        # ---------------------------------------------------------------
        li   $s5, 0

nova_rodada:
        # sorteia UMA letra nova e a acrescenta ao fim da sequencia
        jal  sorteia_letra          # $v0 = 0..3
        add  $t1, $s5, $zero
        sb   $v0, SEQ_BASE($t1)     # guarda com sb (conceito C+)

        addi $s5, $s5, 1

        # fim do jogo por limite de rodadas
        li   $t0, MAX_RODADAS
        beq  $s5, $t0, venceu

        # ---------------------------------------------------------------
        # mostra a sequencia inteira
        # ---------------------------------------------------------------
        jal  msg_rodada

        li   $s4, 0                 # indice
mostra_laco:
        beq  $s4, $s5, fim_mostra
        add  $t1, $s4, $zero
        lbu  $a0, SEQ_BASE($t1)     # le com lbu (conceito C+)
        addi $a0, $a0, 0x41         # 0..3 -> 'A'..'D'
        jal  envia_byte
        li   $a0, ' '
        jal  envia_byte
        addi $s4, $s4, 1
        j    mostra_laco

fim_mostra:
        jal  msg_sua_vez

        # ---------------------------------------------------------------
        # le a sequencia do jogador e compara, posicao por posicao
        # ---------------------------------------------------------------
        li   $s4, 0
confere_laco:
        beq  $s4, $s5, acertou_tudo

        jal  recebe_letra           # $v0 = 0..3 (so aceita A-D)
        move $t2, $v0

        # eco da letra digitada
        addi $a0, $t2, 0x41
        jal  envia_byte

        add  $t1, $s4, $zero
        lbu  $t3, SEQ_BASE($t1)     # letra esperada
        bne  $t2, $t3, errou

        addi $s4, $s4, 1
        j    confere_laco

acertou_tudo:
        jal  msg_certo
        j    nova_rodada


# -------------------------------------------------------------------------
# fins de jogo
# -------------------------------------------------------------------------
errou:
        jal  msg_errou
        jal  mostra_pontos
        j    fim

venceu:
        jal  msg_venceu
        jal  mostra_pontos

fim:
        j    fim                    # laco final: aperte KEY(0) para jogar de novo


# -------------------------------------------------------------------------
# sorteia_letra() -> 0..3 em $v0
#
# LCG de 32 bits. Usa os bits 17..16 do novo valor, nao os bits baixos:
# num LCG os menos significativos tem periodo curto demais.
# -------------------------------------------------------------------------
sorteia_letra:
        lw   $t0, SEMENTE($zero)

        li   $t1, 1103515245
        mult $t0, $t1               # multiplicacao de verdade (B+)
        mflo $t0
        addi $t0, $t0, 12345

        sw   $t0, SEMENTE($zero)

        srl  $v0, $t0, 16           # pega os bits altos
        andi $v0, $v0, 3            # 0..3
        jr   $ra


# -------------------------------------------------------------------------
# recebe_letra() -> 0..3 em $v0
#
# Le da serial ate chegar uma letra valida. Aceita minuscula tambem;
# qualquer outra tecla e ignorada em silencio.
# -------------------------------------------------------------------------
recebe_letra:
        move $s3, $ra
tenta_letra:
        jal  recebe_byte            # $v0 = byte cru
        move $t4, $v0

        # minuscula 'a'..'d' -> maiuscula
        slti $t5, $t4, 0x61
        bnez $t5, ja_maiuscula
        slti $t5, $t4, 0x65
        beqz $t5, ja_maiuscula
        addi $t4, $t4, -32

ja_maiuscula:
        # aceita so 'A'..'D'
        slti $t5, $t4, 0x41
        bnez $t5, tenta_letra
        slti $t5, $t4, 0x45
        beqz $t5, tenta_letra

        addi $v0, $t4, -0x41        # 'A'..'D' -> 0..3
        move $ra, $s3
        jr   $ra


# -------------------------------------------------------------------------
# mostra_pontos()  imprime " pontos: <n>" (n = $s5)
#
# Converte o numero em decimal por subtracoes sucessivas, porque este
# processador nao tem divisao.
# -------------------------------------------------------------------------
mostra_pontos:
        move $s2, $ra

        li   $a0, ' '
        jal  envia_byte
        li   $a0, '='
        jal  envia_byte
        li   $a0, ' '
        jal  envia_byte

        move $t6, $s5               # valor a imprimir
        li   $t7, 0                 # dezenas

        li   $t0, 10
conta_dez:
        slt  $t1, $t6, $t0
        bnez $t1, imprime_num
        sub  $t6, $t6, $t0
        addi $t7, $t7, 1
        j    conta_dez

imprime_num:
        beqz $t7, so_unidades
        addi $a0, $t7, 0x30
        jal  envia_byte

so_unidades:
        addi $a0, $t6, 0x30
        jal  envia_byte

        jal  nova_linha

        move $ra, $s2
        jr   $ra


# -------------------------------------------------------------------------
# rotinas de saida na serial
# -------------------------------------------------------------------------

# envia_byte(byte em $a0)
#
# Espera TX_READY antes de escrever. Esse laco e a sincronizacao com o
# periferico: um byte a 115200 bps leva ~87 us, uns 4300 ciclos.
envia_byte:
        lw   $t8, UART_STATUS($s7)
        andi $t8, $t8, TX_READY
        beqz $t8, envia_byte
        sw   $a0, UART_DATA($s7)
        jr   $ra

# recebe_byte() -> byte em $v0
recebe_byte:
        lw   $t8, UART_STATUS($s7)
        andi $t8, $t8, RX_VALID
        beqz $t8, recebe_byte
        lw   $v0, UART_DATA($s7)
        jr   $ra

nova_linha:
        move $s1, $ra
        li   $a0, 13
        jal  envia_byte
        li   $a0, 10
        jal  envia_byte
        move $ra, $s1
        jr   $ra


# -------------------------------------------------------------------------
# mensagens
#
# As strings sao emitidas caractere por caractere com li+jal em vez de
# vir da secao .data: a RAM da FPGA nasce zerada e este processador nao
# copia .data para a RAM no boot (seria preciso um loader). Para textos
# curtos sai mais simples e nao gasta RAM.
# -------------------------------------------------------------------------

msg_titulo:
        move $s0, $ra
        jal  nova_linha
        li   $a0, 'G'
        jal  envia_byte
        li   $a0, 'E'
        jal  envia_byte
        li   $a0, 'N'
        jal  envia_byte
        li   $a0, 'I'
        jal  envia_byte
        li   $a0, 'U'
        jal  envia_byte
        li   $a0, 'S'
        jal  envia_byte
        jal  nova_linha
        li   $a0, 'A'
        jal  envia_byte
        li   $a0, '-'
        jal  envia_byte
        li   $a0, 'D'
        jal  envia_byte
        li   $a0, '?'
        jal  envia_byte
        jal  nova_linha
        move $ra, $s0
        jr   $ra

msg_rodada:
        move $s0, $ra
        jal  nova_linha
        li   $a0, 'V'
        jal  envia_byte
        li   $a0, 'E'
        jal  envia_byte
        li   $a0, 'J'
        jal  envia_byte
        li   $a0, 'A'
        jal  envia_byte
        li   $a0, ':'
        jal  envia_byte
        li   $a0, ' '
        jal  envia_byte
        move $ra, $s0
        jr   $ra

msg_sua_vez:
        move $s0, $ra
        jal  nova_linha
        li   $a0, '>'
        jal  envia_byte
        li   $a0, ' '
        jal  envia_byte
        move $ra, $s0
        jr   $ra

msg_certo:
        move $s0, $ra
        li   $a0, ' '
        jal  envia_byte
        li   $a0, 'O'
        jal  envia_byte
        li   $a0, 'K'
        jal  envia_byte
        jal  nova_linha
        move $ra, $s0
        jr   $ra

msg_errou:
        move $s0, $ra
        jal  nova_linha
        li   $a0, 'X'
        jal  envia_byte
        li   $a0, ' '
        jal  envia_byte
        li   $a0, 'F'
        jal  envia_byte
        li   $a0, 'I'
        jal  envia_byte
        li   $a0, 'M'
        jal  envia_byte
        move $ra, $s0
        jr   $ra

msg_venceu:
        move $s0, $ra
        jal  nova_linha
        li   $a0, 'W'
        jal  envia_byte
        li   $a0, 'I'
        jal  envia_byte
        li   $a0, 'N'
        jal  envia_byte
        move $ra, $s0
        jr   $ra
