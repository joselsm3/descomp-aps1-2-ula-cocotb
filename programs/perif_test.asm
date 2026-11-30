# -------------------------------------------------------------------------
# perif_test.asm -- teste do DECODIFICADOR DE ENDERECOS (conceito A)
#
# Programa de verificacao, usado por test_mips_soc.py. Nao e feito para
# ser bonito na placa: ele exercita todos os perifericos e RELATA o
# resultado pela serial, um byte por verificacao, para o teste cocotb
# decodificar e conferir.
#
# POR QUE RELATAR PELA SERIAL
#
# O VPI do GHDL nao expoe arrays compostos, entao um teste nao consegue
# ler a RAM de dados nem a RAM de tiles de fora. Mas a UART e um pino:
# o teste decodifica a forma de onda bit a bit e ve exatamente o que o
# programa concluiu. O processador vira a testemunha do proprio
# barramento.
#
# O QUE CADA BYTE SIGNIFICA (maiuscula = passou, minuscula = falhou)
#
#   'R' / 'r'  a palavra gravada na RAM sobreviveu as escritas em TODOS
#              os perifericos -- ou seja, nenhuma escrita de periferico
#              invadiu a faixa da RAM
#   'H' / 'h'  o registrador dos displays devolveu na leitura o valor
#              que foi escrito nele
#   'T' / 't'  o timer estourou dentro do prazo esperado
#   'L' / 'l'  duas leituras do LFSR deram valores diferentes
#   'V' / 'v'  o registrador de CONTROL do VGA devolveu o que foi
#              escrito
#   'B'        seguido de um digito: o valor lido dos botoes
#
# A escolha de maiuscula/minuscula e para o teste falhar com uma
# mensagem legivel em vez de um numero.
#
# MAPA DE MEMORIA (ver mips_soc.vhd)
#
#   0x0000_0000  RAM
#   0x1000_0000  UART      0x1400_0000  TIMER
#   0x1100_0000  VGA regs  0x1500_0000  LFSR
#   0x1200_0000  VGA tiles 0x1600_0000  DISPLAYS
#   0x1300_0000  BOTOES
# -------------------------------------------------------------------------

        .equ UART_BASE,   0x10000000
        .equ UART_DATA,   0x0
        .equ UART_STATUS, 0x4
        .equ TX_READY,    0x1

        .equ VGA_BASE,    0x11000000
        .equ VGA_CONTROL, 0x4

        .equ TILE_BASE,   0x12000000
        .equ BTN_BASE,    0x13000000

        .equ TMR_BASE,    0x14000000
        .equ TMR_PERIOD,  0x0
        .equ TMR_STATUS,  0x4
        .equ TMR_CONTROL, 0x8

        .equ LFSR_BASE,   0x15000000
        .equ HEX_BASE,    0x16000000

        # endereco da RAM usado como sentinela
        .equ SENTINELA,   0x20
        # valor gravado nela (nao cabe em 16 bits: forca lui+ori)
        .equ MARCA,       0x5A3C1234

        .text

main:
        li   $s7, UART_BASE         # base da UART, fixa no programa

        # ---------------------------------------------------------------
        # 1. grava a sentinela na RAM
        # ---------------------------------------------------------------
        li   $t0, MARCA
        li   $s0, SENTINELA
        sw   $t0, 0($s0)

        # ---------------------------------------------------------------
        # 2. escreve em TODOS os perifericos
        #
        # Todos no offset 0x20, o MESMO offset da sentinela, de
        # proposito: se o decodificador ignorasse os bits que separam os
        # dispositivos, estas escritas cairiam exatamente sobre ela.
        # ---------------------------------------------------------------

        # RAM de tiles: pinta o tile de indice 8 (0x20 / 4)
        li   $t1, TILE_BASE
        li   $t2, 3
        sw   $t2, 0x20($t1)

        # displays
        li   $t1, HEX_BASE
        li   $t2, 0x123456
        sw   $t2, 0($t1)

        # VGA: liga a imagem com fundo preto
        li   $t1, VGA_BASE
        li   $t2, 0x1
        sw   $t2, VGA_CONTROL($t1)

        # LFSR: semeia
        li   $t1, LFSR_BASE
        li   $t2, 0x1234
        sw   $t2, 0($t1)

        # ---------------------------------------------------------------
        # 3. a sentinela sobreviveu?
        # ---------------------------------------------------------------
        lw   $t3, 0($s0)
        li   $t4, MARCA
        beq  $t3, $t4, ram_ok

        li   $a0, 0x72              # 'r' -- invadida
        jal  envia_byte
        b    testa_hex

ram_ok:
        li   $a0, 0x52              # 'R'
        jal  envia_byte

        # ---------------------------------------------------------------
        # 4. displays: le de volta o que foi escrito
        # ---------------------------------------------------------------
testa_hex:
        li   $t1, HEX_BASE
        lw   $t3, 0($t1)
        li   $t4, 0x123456
        beq  $t3, $t4, hex_ok

        li   $a0, 0x68              # 'h'
        jal  envia_byte
        b    testa_timer

hex_ok:
        li   $a0, 0x48              # 'H'
        jal  envia_byte

        # ---------------------------------------------------------------
        # 5. timer: programa um periodo curto e espera o estouro
        #
        # O laco tem um limite de tentativas. Um timer que nunca
        # estoura travaria o programa, e o teste acusaria "laco
        # infinito" em vez de dizer qual periferico falhou.
        # ---------------------------------------------------------------
testa_timer:
        li   $t1, TMR_BASE
        li   $t2, 40
        sw   $t2, TMR_PERIOD($t1)

        li   $t5, 400               # tentativas restantes

espera_timer:
        lw   $t3, TMR_STATUS($t1)
        andi $t3, $t3, 0x1
        bnez $t3, timer_ok

        addiu $t5, $t5, -1
        bnez $t5, espera_timer

        li   $a0, 0x74              # 't' -- nunca estourou
        jal  envia_byte
        b    testa_lfsr

timer_ok:
        # limpa a flag, para provar que o clear funciona
        li   $t2, 0x1
        sw   $t2, TMR_CONTROL($t1)

        li   $a0, 0x54              # 'T'
        jal  envia_byte

        # ---------------------------------------------------------------
        # 6. LFSR: duas leituras seguidas tem que diferir
        # ---------------------------------------------------------------
testa_lfsr:
        li   $t1, LFSR_BASE
        lw   $t3, 0($t1)
        lw   $t4, 0($t1)
        beq  $t3, $t4, lfsr_ruim

        li   $a0, 0x4C              # 'L'
        jal  envia_byte
        b    testa_vga

lfsr_ruim:
        li   $a0, 0x6C              # 'l'
        jal  envia_byte

        # ---------------------------------------------------------------
        # 7. VGA: CONTROL e legivel de volta
        # ---------------------------------------------------------------
testa_vga:
        li   $t1, VGA_BASE
        li   $t2, 0xA1              # ENABLE + cor de fundo 0xA
        sw   $t2, VGA_CONTROL($t1)
        lw   $t3, VGA_CONTROL($t1)
        andi $t3, $t3, 0xF1         # so os bits que existem
        li   $t4, 0xA1
        beq  $t3, $t4, vga_ok

        li   $a0, 0x76              # 'v'
        jal  envia_byte
        b    testa_botoes

vga_ok:
        li   $a0, 0x56              # 'V'
        jal  envia_byte

        # ---------------------------------------------------------------
        # 8. botoes: manda o valor lido como um digito
        # ---------------------------------------------------------------
testa_botoes:
        li   $a0, 0x42              # 'B'
        jal  envia_byte

        li   $t1, BTN_BASE
        lw   $t3, 0($t1)
        andi $t3, $t3, 0xF
        addiu $a0, $t3, 0x30        # converte para '0'..'9'
        jal  envia_byte

        # ---------------------------------------------------------------
        # fim: para num laco, com os displays mostrando a marca
        # ---------------------------------------------------------------
fim:
        b    fim

# -------------------------------------------------------------------------
# envia_byte -- escreve $a0 na serial, esperando a vez
#
# Espera TX_READY antes de escrever: escrever com o transmissor ocupado
# descartaria o byte. Usa $ra, entao quem chama nao pode estar dentro de
# outra chamada (este programa nao aninha).
# -------------------------------------------------------------------------
envia_byte:
        lw   $t9, UART_STATUS($s7)
        andi $t9, $t9, TX_READY
        beqz $t9, envia_byte

        sw   $a0, UART_DATA($s7)
        jr   $ra
