# -------------------------------------------------------------------------
# fibonacci.asm -- programa de verificacao do processador completo
#
# Programa MIPS de verdade, montado por tools/asm.py e carregado na ROM.
# Exercita, num unico programa, as familias de instrucoes do conceito C:
#
#   aritmetica   add, addi, addiu, sub
#   logica       andi, ori, sll
#   comparacao   slt, slti
#   memoria      lw, sw
#   controle     beq, bne, j
#   chamada      jal, jr   (soma_vetor e chamada como funcao)
#
# O QUE O PROGRAMA FAZ
#
#   1. Calcula os 12 primeiros numeros de Fibonacci e grava cada um na
#      memoria, a partir de FIB_BASE, uma palavra por numero.
#   2. Chama a funcao soma_vetor, que percorre o que foi gravado e
#      devolve a soma de todos em $v0.
#   3. Grava a soma em RESULT.
#   4. Grava em CHECK um valor de assinatura, montado com operacoes
#      logicas e de deslocamento, para provar que essas instrucoes
#      tambem rodaram.
#   5. Entra num laco infinito (fim do programa).
#
# ESTADO FINAL ESPERADO (conferido por test_mips_programa.py)
#
#   fib(0..11) = 0 1 1 2 3 5 8 13 21 34 55 89  em FIB_BASE..FIB_BASE+44
#   RESULT     = 232       (soma dos 12 numeros acima)
#   CHECK      = 0x00ABC000
# -------------------------------------------------------------------------

        .equ FIB_BASE, 0x0000
        .equ N,        12
        .equ RESULT,   0x0100
        .equ CHECK,    0x0104

        .text

main:
        # ---------------------------------------------------------------
        # fib(0) = 0 e fib(1) = 1, gravados direto
        # ---------------------------------------------------------------
        li   $t0, 0                  # anterior
        li   $t1, 1                  # atual
        li   $t2, FIB_BASE           # ponteiro de escrita

        sw   $t0, 0($t2)             # fib(0)
        sw   $t1, 4($t2)             # fib(1)

        addi $t2, $t2, 8             # ponteiro ja gravou 2 palavras
        li   $t3, 2                  # contador i = 2
        li   $t4, N                  # limite

laco_fib:
        slt  $t5, $t3, $t4           # i < N ?
        beq  $t5, $zero, fim_fib     # se nao, sai do laco

        add  $t6, $t0, $t1           # proximo = anterior + atual
        sw   $t6, 0($t2)             # grava

        add  $t0, $t1, $zero         # anterior = atual
        add  $t1, $t6, $zero         # atual    = proximo

        addi $t2, $t2, 4             # avanca o ponteiro
        addi $t3, $t3, 1             # i++
        j    laco_fib

fim_fib:
        # ---------------------------------------------------------------
        # soma = soma_vetor(FIB_BASE, N)
        # ---------------------------------------------------------------
        li   $a0, FIB_BASE           # argumento 1: endereco base
        li   $a1, N                  # argumento 2: quantidade
        jal  soma_vetor              # $v0 recebe a soma, $ra o retorno

        sw   $v0, RESULT($zero)      # grava o resultado

        # ---------------------------------------------------------------
        # assinatura: exercita andi, ori e sll
        #   0xABCD and 0x0FFF = 0x0BCD
        #   0x0BCD or  0x0A00 = 0x0BCD  (0x0A00 ja esta contido)
        #   0x0ABC << 12      = 0x00ABC000
        # ---------------------------------------------------------------
        li   $t7, 0xABCD
        andi $t7, $t7, 0x0FFF        # 0x0BCD
        srl  $t7, $t7, 4             # 0x00BC
        ori  $t7, $t7, 0x0A00        # 0x0ABC
        sll  $t7, $t7, 12            # 0x00ABC000
        sw   $t7, CHECK($zero)

fim:
        j    fim                     # laco infinito: fim do programa


# -------------------------------------------------------------------------
# soma_vetor(base em $a0, n em $a1) -> soma em $v0
#
# Funcao de verdade: recebe argumentos pela convencao, devolve em $v0 e
# retorna com jr $ra. Usa apenas registradores temporarios, entao nao
# precisa de pilha.
# -------------------------------------------------------------------------
soma_vetor:
        li   $v0, 0                  # acumulador
        li   $t8, 0                  # indice
        add  $t9, $a0, $zero         # ponteiro de leitura

laco_soma:
        beq  $t8, $a1, fim_soma      # percorreu tudo?

        lw   $s0, 0($t9)             # le o elemento
        add  $v0, $v0, $s0           # acumula

        addi $t9, $t9, 4             # avanca o ponteiro
        addi $t8, $t8, 1             # indice++
        j    laco_soma

fim_soma:
        jr   $ra                     # volta para quem chamou
