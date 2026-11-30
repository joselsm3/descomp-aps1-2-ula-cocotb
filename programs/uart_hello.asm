# -------------------------------------------------------------------------
# uart_hello.asm -- programa usado pelo teste automatizado do SoC
#
# Curto de proposito: envia "MIPS!" pela serial, escreve uma marca na
# RAM e para num laco. O teste test_mips_soc.py decodifica o pino tx e
# confere os bytes.
#
# O que este programa prova, junto com o teste:
#
#   - o decodificador de enderecos funciona: 0x1000_0000 chega na UART
#     e 0x0000_0000 chega na RAM, no mesmo programa;
#   - o laco de espera por TX_READY sincroniza o processador com o
#     periferico;
#   - o caminho lw de um registrador de periferico funciona (ler
#     STATUS), que e diferente de ler da RAM.
#
# E mais curto que o uart_echo.asm porque o teste precisa simular cada
# bit serial: cada byte custa 10 periodos de bit.
# -------------------------------------------------------------------------

        .equ UART_BASE,   0x10000000
        .equ UART_DATA,   0x0
        .equ UART_STATUS, 0x4
        .equ TX_READY,    0x1

        .equ MARCA,       0x0040

        .text

main:
        li   $s7, UART_BASE

        li   $a0, 'M'
        jal  envia_byte
        li   $a0, 'I'
        jal  envia_byte
        li   $a0, 'P'
        jal  envia_byte
        li   $a0, 'S'
        jal  envia_byte
        li   $a0, '!'
        jal  envia_byte

        # grava uma marca na RAM: prova que o MESMO programa acessa os
        # dois dispositivos, cada um na sua faixa de endereco
        li   $t0, 0xABCD1234
        sw   $t0, MARCA($zero)

fim:
        j    fim


# envia_byte(byte em $a0): espera TX_READY e escreve em DATA
envia_byte:
        lw   $t8, UART_STATUS($s7)
        andi $t8, $t8, TX_READY
        beqz $t8, envia_byte
        sw   $a0, UART_DATA($s7)
        jr   $ra
