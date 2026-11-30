# -------------------------------------------------------------------------
# smoke.asm -- programa de fumaca da ROM
#
# Reproduz, palavra por palavra, o conteudo que antes estava escrito a mao
# dentro de mips_rom.vhd. Serve para dois propositos:
#
#   1. provar que tools/asm.py gera exatamente o mesmo codigo de maquina
#      que foi escrito a mao (test_mips_rom.py continua valendo sem mudanca);
#   2. ser o conteudo padrao da ROM enquanto o processador nao tem um
#      programa de verdade.
#
# NAO e um programa que faz algo util: as instrucoes foram escolhidas so
# para exercitar os 4 formatos (R, I, branch e J) em posicoes espalhadas
# da memoria. Ele sera substituido na Etapa 1 por programas reais.
#
# Codigo de maquina esperado:
#   0x000  012E4820   add $t1, $t1, $t6
#   0x001  01497022   sub $t6, $t2, $t1
#   0x03F  110BFFFA   beq $t0, $t3, -6
#   0x3FF  08000000   j   0x0
# -------------------------------------------------------------------------

        .text

        .org 0x00000000
start:
        add  $t1, $t1, $t6          # 0x000
        sub  $t6, $t2, $t1          # 0x001

        .org 0x000000FC
        beq  $t0, $t3, alvo         # 0x03F, offset -6 palavras

        .org 0x000000E8
alvo:
        # destino do beq acima. Fica num buraco deixado pelo .org, ou seja,
        # a ROM guarda zero aqui -- o que o processador le como sll $0,$0,0
        # (nop). Intencional: o programa de fumaca nao precisa executar.

        .org 0x00000FFC
        j    start                  # 0x3FF, ultima palavra da ROM
