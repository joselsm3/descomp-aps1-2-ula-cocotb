# -------------------------------------------------------------------------
# demo_bmais.asm -- programa de demonstracao dos conceitos C a B+
#
# Um programa so que exercita TODOS os grupos de instrucao exigidos ate
# o conceito B+, e grava cada resultado num endereco conhecido da RAM
# para o teste conferir valor por valor.
#
# Nao usa periferico nenhum: roda no mips_word_toplevel (core + ROM +
# RAM), que e exatamente o escopo do conceito B+.
#
# =========================================================================
# O QUE CADA PARTE DEMONSTRA
# =========================================================================
#
#   fatorial recursivo   jal / jr com PILHA de verdade, e mult (B+)
#   bubble sort          lb / sb em um array de BYTES (C+)
#   multiplicacao        mult, multu, mfhi, mflo nos limites de 32 bits
#   HI/LO                mthi / mtlo, o caminho de escrita
#   shifts variaveis     sllv / srlv / srav, quantidade vinda de rs (B)
#   branches de zero     bltz / bgez / blez / bgtz contra -1, 0 e 1 (B)
#   jalr                 salto por registrador que salva o retorno (B)
#   loads parciais       lb / lbu / lh / lhu, extensao de sinal vs zero
#
# =========================================================================
# MAPA DA RAM
# =========================================================================
#
#   0x100 - 0x107   array de 8 bytes que o bubble sort ordena
#   0x200 - 0x23F   resultados, um por endereco (ver os .equ abaixo)
#   0x3FC           topo da pilha (cresce para baixo)
#
# Cada resultado tem um valor esperado FIXO, calculado a mao e travado
# em test/test_demo_bmais.py. Nenhum deles depende de temporizacao.
# -------------------------------------------------------------------------

        .equ ARRAY,      0x100
        .equ N_BYTES,    8

        .equ R_FAT,      0x200    # fatorial(10)
        .equ R_SORT_LO,  0x204    # 4 primeiros bytes ordenados
        .equ R_SORT_HI,  0x208    # 4 ultimos bytes ordenados
        .equ R_MULT_LO,  0x20C    # LO de 0x12345 * 0x1000
        .equ R_MULT_HI,  0x210    # HI de 0x7FFFFFFF * 0x7FFFFFFF
        .equ R_MULTU_HI, 0x214    # HI de 0xFFFFFFFF * 0xFFFFFFFF (sem sinal)
        .equ R_MULTU_LO, 0x218    # LO do mesmo
        .equ R_MULT_SHI, 0x21C    # HI de 0xFFFFFFFF * 0xFFFFFFFF (com sinal)
        .equ R_MTHI,     0x220    # mthi -> mfhi
        .equ R_MTLO,     0x224    # mtlo -> mflo
        .equ R_SLLV,     0x228
        .equ R_SRLV,     0x22C
        .equ R_SRAV,     0x230
        .equ R_BRANCH,   0x234    # bitmap dos 12 branches
        .equ R_JALR,     0x238    # 1 se jalr voltou no lugar certo
        .equ R_LB,       0x23C    # lb de 0xFF  (estende sinal)
        .equ R_LBU,      0x240    # lbu de 0xFF (estende zero)
        .equ R_LH,       0x244    # lh de 0x8000
        .equ R_LHU,      0x248    # lhu de 0x8000
        .equ R_FIM,      0x24C    # marca de "chegou ao fim"

        .equ MARCA_FIM,  0xB2B2B2

        .equ TOPO_PILHA, 0x3FC

        .text

main:
        li   $sp, TOPO_PILHA

# -------------------------------------------------------------------------
# 1. FATORIAL RECURSIVO -- jal/jr com pilha, e mult
#
# fatorial(10) = 3.628.800 = 0x375F00. A recursao vai a 10 niveis de
# profundidade, entao so funciona se o par push/pop de $ra e do
# argumento estiver certo: um erro de pilha aqui nao da resultado
# "quase certo", da lixo.
# -------------------------------------------------------------------------
        li   $a0, 10
        jal  fatorial
        li   $t0, R_FAT
        sw   $v0, 0($t0)

# -------------------------------------------------------------------------
# 2. BUBBLE SORT EM BYTES -- lb/sb
#
# O array nasce como 7 3 9 1 8 2 5 4 e tem que terminar
# 1 2 3 4 5 7 8 9. Os bytes sao gravados um a um com sb, lidos com lb,
# e no fim empacotados em duas palavras para o teste conferir de uma vez.
#
# Usar BYTES aqui nao e enfeite: e o caso de uso natural dos byte
# enables do conceito C+. Cada sb escreve um unico byte e PRESERVA os
# outros tres da palavra -- se os byte enables estivessem errados, o
# vizinho seria destruido e a ordenacao sairia errada.
# -------------------------------------------------------------------------
        jal  monta_array
        jal  bubble_sort
        jal  empacota

# -------------------------------------------------------------------------
# 3. MULTIPLICACAO -- mult, multu, mfhi, mflo
#
# Os tres casos que importam:
#   - um produto que cabe em LO;
#   - o maior positivo ao quadrado, para ver HI;
#   - 0xFFFFFFFF ao quadrado, que e o caso que SEPARA mult de multu:
#     o LO e o mesmo (0x00000001) e o HI e diferente
#     (0xFFFFFFFE sem sinal, 0x00000000 com sinal, porque com sinal
#     0xFFFFFFFF e -1 e (-1)*(-1) = 1).
# -------------------------------------------------------------------------
        li   $t1, 0x12345
        li   $t2, 0x1000
        mult $t1, $t2
        mflo $t3
        li   $t0, R_MULT_LO
        sw   $t3, 0($t0)

        li   $t1, 0x7FFFFFFF
        mult $t1, $t1
        mfhi $t3
        li   $t0, R_MULT_HI
        sw   $t3, 0($t0)

        li   $t1, 0xFFFFFFFF
        multu $t1, $t1
        mfhi $t3
        li   $t0, R_MULTU_HI
        sw   $t3, 0($t0)
        mflo $t3
        li   $t0, R_MULTU_LO
        sw   $t3, 0($t0)

        li   $t1, 0xFFFFFFFF
        mult $t1, $t1              # agora COM sinal: (-1) * (-1) = 1
        mfhi $t3
        li   $t0, R_MULT_SHI
        sw   $t3, 0($t0)

# -------------------------------------------------------------------------
# 4. HI/LO PELO CAMINHO DE ESCRITA -- mthi / mtlo
#
# mult escreve HI e LO pelo multiplicador; mthi/mtlo escrevem pelo
# banco. Sao caminhos diferentes no mips_hilo, e este bloco exercita o
# segundo.
# -------------------------------------------------------------------------
        li   $t1, 0xCAFE0001
        mthi $t1
        mfhi $t3
        li   $t0, R_MTHI
        sw   $t3, 0($t0)

        li   $t1, 0xBEEF0002
        mtlo $t1
        mflo $t3
        li   $t0, R_MTLO
        sw   $t3, 0($t0)

# -------------------------------------------------------------------------
# 5. SHIFTS VARIAVEIS -- sllv / srlv / srav
#
# A quantidade vem de rs[4:0], nao do campo shamt. O caso de 0x80000000
# deslocado 4 separa srlv de srav: um traz zeros, o outro replica o
# bit de sinal.
# -------------------------------------------------------------------------
        li   $t4, 4                # quantidade, num REGISTRADOR

        li   $t1, 0x0000000F
        sllv $t3, $t1, $t4         # 0xF << 4 = 0xF0
        li   $t0, R_SLLV
        sw   $t3, 0($t0)

        li   $t1, 0x80000000
        srlv $t3, $t1, $t4         # logico: 0x08000000
        li   $t0, R_SRLV
        sw   $t3, 0($t0)

        li   $t1, 0x80000000
        srav $t3, $t1, $t4         # aritmetico: 0xF8000000
        li   $t0, R_SRAV
        sw   $t3, 0($t0)

# -------------------------------------------------------------------------
# 6. BRANCHES CONTRA ZERO -- bltz / bgez / blez / bgtz
#
# Monta a tabela verdade COMPLETA num bitmap de 12 bits: para cada um
# dos valores -1, 0 e 1, testa os quatro branches e acende um bit se o
# salto foi tomado.
#
# A ordem dos bits, do mais significativo para o menos:
#
#   v = -1 : bltz bgez blez bgtz   ->  1 0 1 0
#   v =  0 : bltz bgez blez bgtz   ->  0 1 1 0
#   v =  1 : bltz bgez blez bgtz   ->  0 1 0 1
#
# ou seja 1010 0110 0101 = 0xA65. Um unico numero que prova os doze
# casos -- e qualquer branch invertido muda o bitmap.
# -------------------------------------------------------------------------
        li   $s0, 0                # bitmap acumulado

        li   $a0, -1
        jal  testa_branches
        li   $a0, 0
        jal  testa_branches
        li   $a0, 1
        jal  testa_branches

        li   $t0, R_BRANCH
        sw   $s0, 0($t0)

# -------------------------------------------------------------------------
# 7. JALR -- salto por registrador que salva o retorno
#
# Carrega o endereco de uma rotina num registrador, salta com jalr e
# confere que voltou. A rotina grava 1 no resultado; se jalr nao
# salvasse o retorno direito, o programa nao chegaria ate o fim.
# -------------------------------------------------------------------------
        la   $t5, rotina_jalr
        jalr $t5                   # grava o retorno em $ra

# -------------------------------------------------------------------------
# 8. LOADS PARCIAIS -- lb / lbu / lh / lhu
#
# Grava 0xFF num byte e 0x8000 num halfword, e le dos quatro jeitos.
# O que separa lb de lbu (e lh de lhu) e a EXTENSAO: a mesma memoria,
# lida com sinal e sem sinal, tem que dar valores diferentes.
# -------------------------------------------------------------------------
        li   $t6, 0x300

        li   $t1, 0xFF
        sb   $t1, 0($t6)
        lb   $t3, 0($t6)           # 0xFFFFFFFF
        li   $t0, R_LB
        sw   $t3, 0($t0)
        lbu  $t3, 0($t6)           # 0x000000FF
        li   $t0, R_LBU
        sw   $t3, 0($t0)

        li   $t1, 0x8000
        sh   $t1, 4($t6)
        lh   $t3, 4($t6)           # 0xFFFF8000
        li   $t0, R_LH
        sw   $t3, 0($t0)
        lhu  $t3, 4($t6)           # 0x00008000
        li   $t0, R_LHU
        sw   $t3, 0($t0)

# -------------------------------------------------------------------------
# fim: grava a marca e para
# -------------------------------------------------------------------------
        li   $t1, MARCA_FIM
        li   $t0, R_FIM
        sw   $t1, 0($t0)

fim:
        b    fim

# =========================================================================
# fatorial -- $v0 = $a0!, recursivo
#
# Caso base: n <= 1 devolve 1. Senao devolve n * fatorial(n-1).
#
# Salva $ra e $a0 na pilha ANTES da chamada recursiva, porque a
# chamada destroi os dois. E a razao de existir uma pilha: com dez
# niveis de profundidade nao da para guardar o retorno em registrador.
# =========================================================================

fatorial:
        addiu $sp, $sp, -8
        sw   $ra, 0($sp)
        sw   $a0, 4($sp)

        li   $t0, 2
        slt  $t1, $a0, $t0         # n < 2 ?
        beqz $t1, fat_recursao

        li   $v0, 1                # caso base
        b    fat_volta

fat_recursao:
        addiu $a0, $a0, -1
        jal  fatorial              # $v0 = (n-1)!

        lw   $a0, 4($sp)           # recupera n
        mult $v0, $a0
        mflo $v0                   # $v0 = n * (n-1)!

fat_volta:
        lw   $ra, 0($sp)
        addiu $sp, $sp, 8
        jr   $ra

# =========================================================================
# monta_array -- grava 7 3 9 1 8 2 5 4 em bytes consecutivos
#
# Escrito com sb um a um de proposito: quatro bytes por palavra, entao
# os byte enables sao exercitados em todos os offsets.
# =========================================================================

monta_array:
        li   $t0, ARRAY

        li   $t1, 7
        sb   $t1, 0($t0)
        li   $t1, 3
        sb   $t1, 1($t0)
        li   $t1, 9
        sb   $t1, 2($t0)
        li   $t1, 1
        sb   $t1, 3($t0)
        li   $t1, 8
        sb   $t1, 4($t0)
        li   $t1, 2
        sb   $t1, 5($t0)
        li   $t1, 5
        sb   $t1, 6($t0)
        li   $t1, 4
        sb   $t1, 7($t0)

        jr   $ra

# =========================================================================
# bubble_sort -- ordena os N_BYTES bytes do ARRAY, crescente
#
# Dois lacos encaixados, troca por lb/sb. O classico, sem otimizacao:
# o que importa aqui e exercitar acesso a byte, nao ser rapido.
# =========================================================================

bubble_sort:
        li   $t7, 0                # i = 0

sort_externo:
        li   $t8, 0                # j = 0

sort_interno:
        # a[j] e a[j+1]
        li   $t0, ARRAY
        addu $t0, $t0, $t8
        lb   $t1, 0($t0)
        lb   $t2, 1($t0)

        slt  $t3, $t2, $t1         # a[j+1] < a[j] ?
        beqz $t3, sort_sem_troca

        sb   $t2, 0($t0)
        sb   $t1, 1($t0)

sort_sem_troca:
        addiu $t8, $t8, 1
        li   $t4, N_BYTES
        addiu $t4, $t4, -1         # j vai ate N-2
        slt  $t3, $t8, $t4
        bnez $t3, sort_interno

        addiu $t7, $t7, 1
        li    $t4, N_BYTES
        addiu $t4, $t4, -1
        slt  $t3, $t7, $t4
        bnez $t3, sort_externo

        jr   $ra

# =========================================================================
# empacota -- junta os 8 bytes ordenados em duas palavras
#
# Esperado: 0x01020304 e 0x05070809. Um unico par de valores que prova
# a ordenacao inteira, sem o teste precisar ler byte a byte.
# =========================================================================

empacota:
        li   $t0, ARRAY
        li   $s1, 0

        lbu  $t1, 0($t0)
        sll  $s1, $t1, 24
        lbu  $t1, 1($t0)
        sll  $t1, $t1, 16
        or   $s1, $s1, $t1
        lbu  $t1, 2($t0)
        sll  $t1, $t1, 8
        or   $s1, $s1, $t1
        lbu  $t1, 3($t0)
        or   $s1, $s1, $t1

        li   $t2, R_SORT_LO
        sw   $s1, 0($t2)

        li   $s1, 0
        lbu  $t1, 4($t0)
        sll  $s1, $t1, 24
        lbu  $t1, 5($t0)
        sll  $t1, $t1, 16
        or   $s1, $s1, $t1
        lbu  $t1, 6($t0)
        sll  $t1, $t1, 8
        or   $s1, $s1, $t1
        lbu  $t1, 7($t0)
        or   $s1, $s1, $t1

        li   $t2, R_SORT_HI
        sw   $s1, 0($t2)

        jr   $ra

# =========================================================================
# testa_branches -- acrescenta 4 bits ao bitmap em $s0, para o valor $a0
#
# Desloca o bitmap 4 posicoes e acende um bit por branch tomado, na
# ordem bltz, bgez, blez, bgtz. Ver o bloco 6 do main para a tabela.
# =========================================================================

testa_branches:
        sll  $s0, $s0, 4           # abre espaco para os 4 bits novos

        bltz $a0, br_ltz
        b    br_depois_ltz
br_ltz:
        ori  $s0, $s0, 0x8
br_depois_ltz:

        bgez $a0, br_gez
        b    br_depois_gez
br_gez:
        ori  $s0, $s0, 0x4
br_depois_gez:

        blez $a0, br_lez
        b    br_depois_lez
br_lez:
        ori  $s0, $s0, 0x2
br_depois_lez:

        bgtz $a0, br_gtz
        b    br_depois_gtz
br_gtz:
        ori  $s0, $s0, 0x1
br_depois_gtz:

        jr   $ra

# =========================================================================
# rotina_jalr -- alvo do jalr; grava 1 e volta
# =========================================================================

rotina_jalr:
        li   $t1, 1
        li   $t0, R_JALR
        sw   $t1, 0($t0)
        jr   $ra
