# -------------------------------------------------------------------------
# snake.asm -- o jogo do conceito A+
#
# Snake completo, escrito em assembly MIPS e executado pelo processador
# deste repo. TODA a logica roda no MIPS: nao existe animacao em
# hardware nem sequencia pre-definida. O hardware oferece mecanismos
# (uma grade de tiles, botoes, um timer, um gerador aleatorio, displays)
# e este programa decide tudo.
#
# =========================================================================
# O JOGO
# =========================================================================
#
#   - a cobra anda sozinha na direcao atual, um tile por passo;
#   - KEY3/KEY0 viram para esquerda/direita, KEY2/KEY1 para cima/baixo,
#     na mesma ordem fisica dos botoes na placa;
#   - comer a comida (bloco vermelho) aumenta a cobra, soma um ponto e
#     ACELERA o jogo;
#   - bater na parede azul ou no proprio corpo e game over: a moldura
#     fica vermelha e o jogo para;
#   - no game over, qualquer botao reinicia a partida.
#
#   Os displays HEX mostram a pontuacao em DECIMAL (ver bcd_inc).
#
# =========================================================================
# CONTROLES E CHAVES
# =========================================================================
#
#   SW(9)       reset do hardware
#   SW(8) = 0   displays mostram a pontuacao  <- deixe assim para jogar
#   KEY3        esquerda      KEY2  cima
#   KEY0        direita       KEY1  baixo
#
# =========================================================================
# ESTRUTURAS DE DADOS NA RAM
# =========================================================================
#
#   0x000 - 0x07F   variaveis do jogo
#   0x080 - 0x87F   corpo da cobra: fila circular de 512 posicoes,
#                   uma PALAVRA por segmento, guardando o INDICE do
#                   tile (y * 40 + x)
#   0x880 - 0xD2F   grade de ocupacao: 1200 BYTES, um por tile
#   0xD30 - 0xFFC   pilha (cresce para baixo a partir de 0xFFC)
#
# A RAM de dados tem 1024 palavras (4 KB), e o mapa acima usa tudo sem
# sobreposicao. A fila do corpo tem 512 entradas porque o campo jogavel
# e 38 x 28 = 1064 tiles: uma cobra de 512 segmentos e inalcancavel na
# pratica, e a fila circular nao precisa de uma entrada por tile.
#
# POR QUE O CORPO GUARDA O INDICE DO TILE, E NAO (x, y)
#
# Para apagar a cauda o programa precisa do endereco do tile e do byte
# de ocupacao -- os dois saem do indice por uma multiplicacao por 4 e
# por nada, respectivamente. Guardar (x,y) obrigaria a recalcular
# y * 40 + x em cada passo, para nada.
#
# POR QUE A GRADE DE OCUPACAO E DE BYTES
#
# Ela so guarda "tem corpo aqui ou nao", entao um byte basta -- e com
# byte usa 1200 bytes em vez de 4800. E o uso natural de lb/sb
# (conceito C+): a grade e um array de bytes indexado por um indice
# calculado, exatamente o caso que byte enables existem para servir.
#
# A alternativa seria varrer a fila do corpo a cada passo para saber se
# o novo tile esta ocupado: com 256 segmentos isso custaria ate 256
# iteracoes por passo, contra UM lbu.
#
# POR QUE EXISTE UMA PILHA
#
# As rotinas se chamam umas as outras (passo -> come_comida ->
# nova_comida -> escreve_idx), e jal sobrescreve $ra. Sem pilha, cada
# nivel precisaria de um registrador $s diferente para guardar o
# retorno, e acrescentar um nivel quebraria o de cima. Com $sp em
# 0xFFC e um push/pop de $ra nas rotinas que chamam outras, o
# aninhamento e livre.
#
# =========================================================================
# A CADENCIA: TIMER E FLAG DE QUADRO FAZEM COISAS DIFERENTES
# =========================================================================
#
# A 25 MHz o processador executa ~420.000 instrucoes em cada quadro de
# video. Sem nada que o segure, a cobra andaria milhares de tiles por
# segundo.
#
#   O TIMER decide QUANDO o jogo avanca um passo. O periodo e um numero
#   que o programa escreve, entao a velocidade e um parametro -- e e
#   assim que o jogo acelera quando a cobra cresce.
#
#   A FLAG DE QUADRO do VGA decide QUANDO e seguro desenhar. Desenhar
#   durante o apagamento vertical evita que a varredura leia a RAM de
#   tiles no meio de uma atualizacao (tearing).
#
# Os dois sao necessarios: so o timer daria tearing, so a flag de
# quadro prenderia a velocidade em 59,5 passos por segundo.
#
# =========================================================================
# COMO MONTAR E GRAVAR
# =========================================================================
#
#   python tools/asm.py programs/snake.asm --vhdl src/mips_rom_init.vhd
#   cd quartus && quartus_sh --flow compile mips
#   # grave quartus/mips.sof pelo Programmer (JTAG)
#
# Veja o README para o passo a passo completo.
# -------------------------------------------------------------------------

        # --- perifericos (ver mips_soc.vhd) ---------------------------
        .equ VGA_BASE,     0x11000000
        .equ VGA_STATUS,   0x0
        .equ VGA_CONTROL,  0x4
        .equ ST_FRAME,     0x2
        .equ CT_ENABLE,    0x1
        .equ CT_CLR_FRAME, 0x2

        .equ TILE_BASE,    0x12000000
        .equ BTN_BASE,     0x13000000

        .equ TMR_BASE,     0x14000000
        .equ TMR_PERIOD,   0x0
        .equ TMR_STATUS,   0x4
        .equ TMR_CONTROL,  0x8
        .equ TMR_EXPIRED,  0x1
        .equ TMR_CLEAR,    0x1

        .equ LFSR_BASE,    0x15000000
        .equ HEX_BASE,     0x16000000

        # --- geometria ------------------------------------------------
        .equ LARG,         40
        .equ ALT,          30
        .equ N_TILES,      1200

        # --- cores da paleta (ver mips_vga.vhd) -----------------------
        .equ C_VAZIO,      0
        .equ C_CORPO,      1
        .equ C_CABECA,     2
        .equ C_COMIDA,     3
        .equ C_PAREDE,     4
        .equ C_MORTE,      11      # vermelho escuro

        # --- direcoes -------------------------------------------------
        .equ DIR_DIR,      0
        .equ DIR_BAIXO,    1
        .equ DIR_ESQ,      2
        .equ DIR_CIMA,     3

        # --- bits dos botoes ------------------------------------------
        .equ KEY0,         0x1     # direita
        .equ KEY1,         0x2     # baixo
        .equ KEY2,         0x4     # cima
        .equ KEY3,         0x8     # esquerda

        # --- variaveis na RAM -----------------------------------------
        .equ V_DIR,        0x00
        .equ V_HX,         0x04
        .equ V_HY,         0x08
        .equ V_LEN,        0x0C
        .equ V_HEAD,       0x10
        .equ V_TAIL,       0x14
        .equ V_UNI,        0x18
        .equ V_DEZ,        0x1C
        .equ V_CEN,        0x20
        .equ V_COMIDA,     0x24    # indice do tile da comida
        .equ V_VEL,        0x28    # periodo do timer

        # --- areas ----------------------------------------------------
        .equ CORPO,        0x080
        .equ CORPO_MASC,   0x1FF   # fila circular de 512 entradas
        .equ OCC,          0x880
        .equ TOPO_PILHA,   0xFFC

        # --- velocidade -----------------------------------------------
        # 25.000.000 ciclos = 1 s. 3.125.000 = 8 passos por segundo.
        .equ VEL_INICIAL,  3125000
        # cada comida tira 150.000 ciclos do periodo...
        .equ VEL_PASSO,    150000
        # ...mas nunca abaixo de 600.000 (~41 passos por segundo), que
        # ja e mais rapido do que da para jogar
        .equ VEL_MINIMA,   600000

        .text

# =========================================================================
# main
# =========================================================================

main:
        # bases dos perifericos, fixas em registradores durante todo o
        # programa: economiza um lui+ori em cada acesso
        li   $s0, TILE_BASE
        li   $s1, VGA_BASE
        li   $s2, BTN_BASE
        li   $s3, TMR_BASE
        li   $s4, LFSR_BASE
        li   $s5, HEX_BASE

        li   $sp, TOPO_PILHA

        # liga a imagem, fundo preto
        li   $t0, CT_ENABLE
        sw   $t0, VGA_CONTROL($s1)

        # Semeia o gerador com a contagem de ciclos ate o jogador
        # apertar o primeiro botao. Sem isso toda partida teria a mesma
        # sequencia de comidas, porque o LFSR nasce com uma semente fixa
        # (nao existe relogio de tempo real na placa).
        jal  semeia_pelo_jogador

nova_partida:
        jal  reinicia

laco_do_jogo:
        jal  espera_passo
        jal  le_direcao
        jal  passo

        # $v0 = 0 continua, 1 morreu
        beqz $v0, laco_do_jogo

        jal  game_over
        b    nova_partida

# =========================================================================
# reinicia -- monta o estado inicial de uma partida
# =========================================================================

reinicia:
        addiu $sp, $sp, -4
        sw   $ra, 0($sp)

        jal  limpa_tela
        jal  limpa_ocupacao
        jal  desenha_arena

        # cobra de 1 segmento no meio da tela, andando para a direita
        li   $t0, DIR_DIR
        sw   $t0, V_DIR($zero)
        li   $t0, 20
        sw   $t0, V_HX($zero)
        li   $t0, 15
        sw   $t0, V_HY($zero)
        li   $t0, 1
        sw   $t0, V_LEN($zero)
        sw   $zero, V_HEAD($zero)
        sw   $zero, V_TAIL($zero)

        # pontuacao zerada
        sw   $zero, V_UNI($zero)
        sw   $zero, V_DEZ($zero)
        sw   $zero, V_CEN($zero)
        jal  mostra_pontos

        # velocidade inicial
        li   $t0, VEL_INICIAL
        sw   $t0, V_VEL($zero)
        sw   $t0, TMR_PERIOD($s3)

        # a cabeca ocupa o seu tile e aparece na tela
        lw   $a0, V_HX($zero)
        lw   $a1, V_HY($zero)
        jal  idx_tile
        move $s6, $v0

        move $a0, $s6
        li   $a1, 1
        jal  occ_set_idx

        move $a0, $s6
        li   $a1, C_CABECA
        jal  escreve_idx

        # e entra na fila do corpo, na posicao 0
        sw   $s6, CORPO($zero)

        jal  nova_comida

        lw   $ra, 0($sp)
        addiu $sp, $sp, 4
        jr   $ra

# =========================================================================
# passo -- avanca o jogo um tile
#
# Devolve $v0 = 0 se a cobra continua viva, 1 se morreu.
#
# A ORDEM DAS OPERACOES IMPORTA
#
#   1. calcula a nova cabeca;
#   2. testa PAREDE antes de qualquer acesso a grade de ocupacao --
#      um indice fora da grade leria/escreveria memoria de outra
#      estrutura;
#   3. testa o proprio corpo;
#   4. so entao mexe na tela e nas estruturas.
# =========================================================================

passo:
        addiu $sp, $sp, -4
        sw   $ra, 0($sp)

        lw   $t0, V_HX($zero)
        lw   $t1, V_HY($zero)
        lw   $t2, V_DIR($zero)

        # --- 1. aplica a direcao ---------------------------------------
        li   $t3, DIR_DIR
        bne  $t2, $t3, passo_nao_dir
        addiu $t0, $t0, 1
        b    passo_moveu
passo_nao_dir:
        li   $t3, DIR_ESQ
        bne  $t2, $t3, passo_nao_esq
        addiu $t0, $t0, -1
        b    passo_moveu
passo_nao_esq:
        li   $t3, DIR_BAIXO
        bne  $t2, $t3, passo_nao_baixo
        addiu $t1, $t1, 1
        b    passo_moveu
passo_nao_baixo:
        addiu $t1, $t1, -1      # so sobra DIR_CIMA

passo_moveu:
        # --- 2. bateu na parede? ---------------------------------------
        #
        # A moldura ocupa x = 0, x = 39, y = 0 e y = 29, entao o campo
        # jogavel e 1..38 por 1..28. Testado com sltiu/slti antes de
        # tocar na grade de ocupacao.
        blez $t0, passo_morreu          # x <= 0
        blez $t1, passo_morreu          # y <= 0
        li   $t3, LARG
        addiu $t3, $t3, -1              # 39
        beq  $t0, $t3, passo_morreu
        li   $t3, ALT
        addiu $t3, $t3, -1              # 29
        beq  $t1, $t3, passo_morreu

        # guarda a nova cabeca
        sw   $t0, V_HX($zero)
        sw   $t1, V_HY($zero)

        move $a0, $t0
        move $a1, $t1
        jal  idx_tile
        move $s7, $v0                   # $s7 = indice da nova cabeca

        # --- 3. bateu no proprio corpo? --------------------------------
        #
        # Inclusive na propria cauda, que neste passo ainda esta la. Um
        # Snake "generoso" liberaria a cauda antes de testar; aqui a
        # regra e a mais simples e a mais severa, e esta documentada.
        move $a0, $s7
        jal  occ_get_idx
        bnez $v0, passo_morreu

        # --- 4. desenha ------------------------------------------------
        # o tile onde a cabeca estava passa a ser corpo
        lw   $t4, V_HEAD($zero)
        sll  $t5, $t4, 2
        lw   $a0, CORPO($t5)
        li   $a1, C_CORPO
        jal  escreve_idx

        # a nova cabeca
        move $a0, $s7
        li   $a1, C_CABECA
        jal  escreve_idx

        move $a0, $s7
        li   $a1, 1
        jal  occ_set_idx

        # entra na fila
        lw   $t4, V_HEAD($zero)
        addiu $t4, $t4, 1
        andi $t4, $t4, CORPO_MASC
        sw   $t4, V_HEAD($zero)
        sll  $t5, $t4, 2
        sw   $s7, CORPO($t5)

        # --- comeu? ----------------------------------------------------
        lw   $t6, V_COMIDA($zero)
        beq  $s7, $t6, passo_comeu

        # nao comeu: a cauda sai, e o comprimento fica igual
        jal  remove_cauda
        b    passo_vivo

passo_comeu:
        lw   $t0, V_LEN($zero)
        addiu $t0, $t0, 1
        sw   $t0, V_LEN($zero)

        jal  bcd_inc
        jal  mostra_pontos
        jal  acelera
        jal  nova_comida

passo_vivo:
        li   $v0, 0
        lw   $ra, 0($sp)
        addiu $sp, $sp, 4
        jr   $ra

passo_morreu:
        li   $v0, 1
        lw   $ra, 0($sp)
        addiu $sp, $sp, 4
        jr   $ra

# =========================================================================
# remove_cauda -- apaga o ultimo segmento da cobra
#
# A fila circular tem cabeca e cauda; remover e apagar o tile da cauda,
# liberar o byte de ocupacao e avancar o indice. Custa tempo constante,
# independente do tamanho da cobra.
# =========================================================================

remove_cauda:
        addiu $sp, $sp, -4
        sw   $ra, 0($sp)

        lw   $t0, V_TAIL($zero)
        sll  $t1, $t0, 2
        lw   $t2, CORPO($t1)            # indice do tile da cauda

        move $a0, $t2
        li   $a1, C_VAZIO
        jal  escreve_idx

        move $a0, $t2
        li   $a1, 0
        jal  occ_set_idx

        lw   $t0, V_TAIL($zero)
        addiu $t0, $t0, 1
        andi $t0, $t0, CORPO_MASC
        sw   $t0, V_TAIL($zero)

        lw   $ra, 0($sp)
        addiu $sp, $sp, 4
        jr   $ra

# =========================================================================
# nova_comida -- sorteia uma posicao livre e desenha a comida
#
# METODO DA REJEICAO
#
# Nao existe divisor em hardware, e o campo e 38 x 28 -- nenhuma
# potencia de 2. Em vez de "dobrar" o numero sorteado (x mod 38, que
# daria vies para as posicoes baixas), o programa mascara os bits
# baixos e DESCARTA o que cair fora do campo ou em cima da cobra,
# sorteando de novo. A distribuicao fica uniforme.
#
# O laco tem um limite de tentativas: numa tela quase cheia a chance de
# acertar um tile livre fica baixa, e sem limite o jogo travaria. No
# limite, a comida vai para a primeira posicao livre encontrada por
# varredura.
# =========================================================================

nova_comida:
        addiu $sp, $sp, -4
        sw   $ra, 0($sp)

        li   $t7, 200                   # tentativas

comida_tenta:
        lw   $t0, 0($s4)                # ler o LFSR avanca o gerador

        # x = bits 5..0  (0..63), y = bits 12..8 (0..31)
        andi $t1, $t0, 0x3F
        srl  $t2, $t0, 8
        andi $t2, $t2, 0x1F

        # dentro do campo jogavel? 1..38 por 1..28
        blez $t1, comida_proxima
        li   $t3, LARG
        addiu $t3, $t3, -1
        beq  $t1, $t3, comida_proxima
        slt  $t4, $t1, $t3
        beqz $t4, comida_proxima        # x > 38

        blez $t2, comida_proxima
        li   $t3, ALT
        addiu $t3, $t3, -1
        beq  $t2, $t3, comida_proxima
        slt  $t4, $t2, $t3
        beqz $t4, comida_proxima        # y > 28

        # livre?
        move $a0, $t1
        move $a1, $t2
        jal  idx_tile
        move $s7, $v0

        move $a0, $s7
        jal  occ_get_idx
        beqz $v0, comida_achou

comida_proxima:
        addiu $t7, $t7, -1
        bnez $t7, comida_tenta

        # Esgotou o sorteio: varre a grade e usa a primeira livre.
        # Garante que o jogo nunca trava, mesmo com a tela cheia.
        jal  primeira_livre
        move $s7, $v0

comida_achou:
        sw   $s7, V_COMIDA($zero)

        move $a0, $s7
        li   $a1, C_COMIDA
        jal  escreve_idx

        lw   $ra, 0($sp)
        addiu $sp, $sp, 4
        jr   $ra

# =========================================================================
# primeira_livre -- $v0 = indice do primeiro tile livre do campo
#
# Varredura linear da grade de ocupacao, pulando a moldura. So e
# chamada quando o sorteio aleatorio desiste.
# =========================================================================

primeira_livre:
        li   $t0, 1                     # y
livre_y:
        li   $t1, 1                     # x
livre_x:
        # indice = y * 40 + x, calculado aqui para nao chamar idx_tile
        # dentro de um laco duplo
        sll  $t2, $t0, 5
        sll  $t3, $t0, 3
        addu $t2, $t2, $t3
        addu $t2, $t2, $t1

        addu $t4, $t2, $zero
        li   $t5, OCC
        addu $t4, $t4, $t5
        lbu  $t6, 0($t4)
        beqz $t6, livre_achou

        addiu $t1, $t1, 1
        li    $t5, LARG
        addiu $t5, $t5, -1
        bne  $t1, $t5, livre_x

        addiu $t0, $t0, 1
        li    $t5, ALT
        addiu $t5, $t5, -1
        bne  $t0, $t5, livre_y

        # tela completamente cheia: devolve o centro e aceita o
        # comportamento degenerado (o jogador ja ganhou, de todo modo)
        li   $v0, 620
        jr   $ra

livre_achou:
        move $v0, $t2
        jr   $ra

# =========================================================================
# le_direcao -- le os botoes e atualiza a direcao
#
# NAO PERMITE INVERSAO DE 180 GRAUS
#
# Virar para o lado oposto faria a cabeca entrar no proprio pescoco e o
# jogo acabaria no mesmo passo, o que o jogador leria como bug. Duas
# direcoes sao opostas quando diferem em 2 modulo 4, e e isso que o
# teste de xor com 2 verifica.
#
# Se mais de um botao estiver apertado, vale o primeiro testado.
# =========================================================================

le_direcao:
        lw   $t0, 0($s2)                # estado dos botoes

        andi $t1, $t0, KEY0
        bnez $t1, dir_direita
        andi $t1, $t0, KEY1
        bnez $t1, dir_baixo
        andi $t1, $t0, KEY2
        bnez $t1, dir_cima
        andi $t1, $t0, KEY3
        bnez $t1, dir_esquerda
        jr   $ra                        # nenhum botao: segue em frente

dir_direita:
        li   $a0, DIR_DIR
        b    dir_aplica
dir_baixo:
        li   $a0, DIR_BAIXO
        b    dir_aplica
dir_cima:
        li   $a0, DIR_CIMA
        b    dir_aplica
dir_esquerda:
        li   $a0, DIR_ESQ

dir_aplica:
        lw   $t2, V_DIR($zero)
        xori $t3, $a0, 2                # a direcao oposta a pedida
        beq  $t2, $t3, dir_recusa       # pediu inverter: ignora
        sw   $a0, V_DIR($zero)
dir_recusa:
        jr   $ra

# =========================================================================
# espera_passo -- bloqueia ate ser hora do proximo passo
#
# Duas esperas em sequencia, e cada uma faz uma coisa diferente (ver o
# cabecalho do arquivo):
#
#   1. o TIMER define a velocidade do jogo;
#   2. a FLAG DE QUADRO garante que o desenho acontece durante o
#      apagamento vertical.
#
# As duas flags sao PEGAJOSAS, entao nenhuma das duas esperas pode
# perder o evento por chegar tarde.
# =========================================================================

espera_passo:
        # 1. o timer
espera_timer:
        lw   $t0, TMR_STATUS($s3)
        andi $t0, $t0, TMR_EXPIRED
        beqz $t0, espera_timer

        li   $t0, TMR_CLEAR
        sw   $t0, TMR_CONTROL($s3)

        # 2. o quadro
espera_quadro:
        lw   $t0, VGA_STATUS($s1)
        andi $t0, $t0, ST_FRAME
        beqz $t0, espera_quadro

        li   $t0, CT_ENABLE
        ori  $t0, $t0, CT_CLR_FRAME
        sw   $t0, VGA_CONTROL($s1)

        jr   $ra

# =========================================================================
# acelera -- diminui o periodo do timer, com piso
# =========================================================================

acelera:
        lw   $t0, V_VEL($zero)
        li   $t1, VEL_PASSO
        subu $t0, $t0, $t1

        li   $t1, VEL_MINIMA
        slt  $t2, $t0, $t1              # periodo < minimo ?
        beqz $t2, acelera_grava
        move $t0, $t1

acelera_grava:
        sw   $t0, V_VEL($zero)
        sw   $t0, TMR_PERIOD($s3)
        jr   $ra

# =========================================================================
# bcd_inc -- soma um ponto, mantendo a pontuacao em DECIMAL
#
# Os displays mostram nibbles, ou seja, hexadecimal: 12 pontos
# apareceriam como "0C". Mantendo cada digito num registrador separado
# e compondo na hora de mostrar, o numero sai legivel sem precisar de um
# conversor binario-para-decimal no hardware (que exigiria o algoritmo
# de double-dabble -- bem mais logica do que a tarefa merece).
#
# Satura em 999: a cobra nao caberia na tela muito antes disso.
# =========================================================================

bcd_inc:
        lw   $t0, V_UNI($zero)
        addiu $t0, $t0, 1
        li   $t1, 10
        bne  $t0, $t1, bcd_grava_uni

        li   $t0, 0
        lw   $t2, V_DEZ($zero)
        addiu $t2, $t2, 1
        bne  $t2, $t1, bcd_grava_dez

        li   $t2, 0
        lw   $t3, V_CEN($zero)
        addiu $t3, $t3, 1
        bne  $t3, $t1, bcd_grava_cen
        li   $t3, 9                     # satura
bcd_grava_cen:
        sw   $t3, V_CEN($zero)
bcd_grava_dez:
        sw   $t2, V_DEZ($zero)
bcd_grava_uni:
        sw   $t0, V_UNI($zero)
        jr   $ra

# =========================================================================
# mostra_pontos -- compoe os tres digitos e escreve nos displays
# =========================================================================

mostra_pontos:
        lw   $t0, V_CEN($zero)
        lw   $t1, V_DEZ($zero)
        lw   $t2, V_UNI($zero)

        sll  $t0, $t0, 8
        sll  $t1, $t1, 4
        or   $t0, $t0, $t1
        or   $t0, $t0, $t2

        sw   $t0, 0($s5)
        jr   $ra

# =========================================================================
# game_over -- pinta a moldura de vermelho e espera um botao
#
# O reinicio e LOGICA DO PROGRAMA lendo os botoes pelo periferico, e
# nao um pulso de reset do hardware: o processador continua executando
# o tempo todo.
#
# Espera os botoes serem SOLTOS antes de aceitar a nova apertada. Sem
# isso, o botao que causou a colisao (ainda apertado) reiniciaria a
# partida na hora, e o jogador nem veria o game over.
# =========================================================================

game_over:
        addiu $sp, $sp, -4
        sw   $ra, 0($sp)

        jal  moldura_vermelha

go_espera_soltar:
        lw   $t0, 0($s2)
        bnez $t0, go_espera_soltar

go_espera_aperto:
        lw   $t0, 0($s2)
        beqz $t0, go_espera_aperto

        lw   $ra, 0($sp)
        addiu $sp, $sp, 4
        jr   $ra

# =========================================================================
# moldura_vermelha / desenha_arena
#
# As duas pintam a moldura; a cor vem em $a0 em desenha_moldura, que e a
# rotina de verdade.
# =========================================================================

desenha_arena:
        addiu $sp, $sp, -4
        sw   $ra, 0($sp)
        li   $a0, C_PAREDE
        jal  desenha_moldura
        lw   $ra, 0($sp)
        addiu $sp, $sp, 4
        jr   $ra

moldura_vermelha:
        addiu $sp, $sp, -4
        sw   $ra, 0($sp)
        li   $a0, C_MORTE
        jal  desenha_moldura
        lw   $ra, 0($sp)
        addiu $sp, $sp, 4
        jr   $ra

# -------------------------------------------------------------------------
# desenha_moldura -- pinta as quatro bordas com a cor de $a0
#
# A moldura E a parede: a deteccao de colisao nao consulta a tela, ela
# testa as coordenadas (ver 'passo'). Os dois tem que concordar, e e por
# isso que os limites aqui e la saem das MESMAS constantes LARG e ALT.
# -------------------------------------------------------------------------

desenha_moldura:
        addiu $sp, $sp, -8
        sw   $ra, 0($sp)
        sw   $s7, 4($sp)

        move $s7, $a0                   # guarda a cor

        # linhas de cima e de baixo
        li   $t7, 0
moldura_h:
        move $a0, $t7
        li   $a1, 0
        move $a2, $s7
        jal  escreve_tile

        move $a0, $t7
        li   $a1, ALT
        addiu $a1, $a1, -1
        move $a2, $s7
        jal  escreve_tile

        addiu $t7, $t7, 1
        li   $t8, LARG
        bne  $t7, $t8, moldura_h

        # colunas da esquerda e da direita
        li   $t7, 0
moldura_v:
        li   $a0, 0
        move $a1, $t7
        move $a2, $s7
        jal  escreve_tile

        li   $a0, LARG
        addiu $a0, $a0, -1
        move $a1, $t7
        move $a2, $s7
        jal  escreve_tile

        addiu $t7, $t7, 1
        li   $t8, ALT
        bne  $t7, $t8, moldura_v

        lw   $s7, 4($sp)
        lw   $ra, 0($sp)
        addiu $sp, $sp, 8
        jr   $ra

# =========================================================================
# idx_tile -- $v0 = $a1 * 40 + $a0        (y * LARG + x)
#
# 40 nao e potencia de 2, mas 40 = 32 + 8: dois deslocamentos e uma
# soma. Mais barato que mult, e sem passar por HI/LO.
# =========================================================================

idx_tile:
        sll  $v0, $a1, 5                # y * 32
        sll  $t8, $a1, 3                # y * 8
        addu $v0, $v0, $t8              # y * 40
        addu $v0, $v0, $a0
        jr   $ra

# =========================================================================
# escreve_tile -- pinta o tile (x, y) com a cor $a2
# escreve_idx  -- pinta o tile de indice $a0 com a cor $a1
# =========================================================================

escreve_tile:
        addiu $sp, $sp, -4
        sw   $ra, 0($sp)

        jal  idx_tile
        move $a0, $v0
        # $a2 ainda tem a cor; escreve_idx espera em $a1
        move $a1, $a2
        jal  escreve_idx

        lw   $ra, 0($sp)
        addiu $sp, $sp, 4
        jr   $ra

escreve_idx:
        sll  $t8, $a0, 2                # uma palavra por tile
        addu $t8, $t8, $s0
        sw   $a1, 0($t8)
        jr   $ra

# =========================================================================
# occ_set_idx -- grade_de_ocupacao[$a0] = $a1      (um BYTE, com sb)
# occ_get_idx -- $v0 = grade_de_ocupacao[$a0]      (um BYTE, com lbu)
#
# lbu e nao lb: o valor e 0 ou 1, nao tem sinal. Usar lb daria o mesmo
# resultado aqui, mas lbu diz o que se quer.
# =========================================================================

occ_set_idx:
        li   $t8, OCC
        addu $t8, $t8, $a0
        sb   $a1, 0($t8)
        jr   $ra

occ_get_idx:
        li   $t8, OCC
        addu $t8, $t8, $a0
        lbu  $v0, 0($t8)
        jr   $ra

# =========================================================================
# limpa_tela -- zera os 1200 tiles
# limpa_ocupacao -- zera os 1200 bytes da grade
#
# As duas varrem linearmente, sem calcular (x, y): as posicoes sao
# consecutivas.
# =========================================================================

limpa_tela:
        move $t0, $s0
        li   $t1, N_TILES
limpa_tela_laco:
        sw   $zero, 0($t0)
        addiu $t0, $t0, 4
        addiu $t1, $t1, -1
        bnez $t1, limpa_tela_laco
        jr   $ra

limpa_ocupacao:
        li   $t0, OCC
        li   $t1, N_TILES
limpa_occ_laco:
        sb   $zero, 0($t0)
        addiu $t0, $t0, 1
        addiu $t1, $t1, -1
        bnez $t1, limpa_occ_laco
        jr   $ra

# =========================================================================
# semeia_pelo_jogador -- semeia o LFSR com a espera do primeiro botao
#
# O LFSR nasce sempre com a mesma semente (0x0000_0001) e a placa nao
# tem relogio de tempo real, entao toda partida teria exatamente a
# mesma sequencia de comidas.
#
# A fonte de entropia usada e o JOGADOR: o programa conta ciclos
# enquanto espera a primeira apertada. Ninguem aperta um botao no mesmo
# ciclo de 40 ns duas vezes, e a contagem passa facil de um milhao, o
# que da bits de sobra.
#
# A contagem e escrita como semente; o periferico ja troca zero por 1
# se a conta der zero, entao nao e preciso tratar aqui.
# =========================================================================

semeia_pelo_jogador:
        li   $t0, 0
semeia_laco:
        addiu $t0, $t0, 1
        lw   $t1, 0($s2)
        beqz $t1, semeia_laco

        sw   $t0, 0($s4)                # carrega a semente

        # espera soltar, para a apertada nao virar a primeira direcao
semeia_soltar:
        lw   $t1, 0($s2)
        bnez $t1, semeia_soltar

        jr   $ra
