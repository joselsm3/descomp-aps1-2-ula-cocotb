# -------------------------------------------------------------------------
# uart_echo.asm -- programa do conceito A
#
# Demonstra o periferico memory-mapped: o MIPS fala com a UART usando
# apenas lw e sw, sem nenhuma instrucao especial de I/O.
#
# O QUE FAZ
#
#   1. Envia uma mensagem de boas-vindas pela serial.
#   2. Entra num laco: cada caractere recebido e devolvido (eco), mas
#      convertido para MAIUSCULA se for uma letra minuscula.
#   3. Se receber '0'..'9', responde com a tabuada daquele digito por 2,
#      para provar que a multiplicacao (conceito B+) tambem roda.
#
# O eco com transformacao prova que o processador esta de fato LENDO o
# que chega (e nao apenas ecoando em hardware) e PROCESSANDO antes de
# responder.
#
# COMO TESTAR NA PLACA
#
#   1. Ligue um conversor USB-serial de 3,3 V:
#        GPIO_0(0) -> RXD do modulo
#        GPIO_0(1) <- TXD do modulo
#        GND       -- GND
#   2. Abra um terminal serial a 115200 8N1 (PuTTY, minicom, screen).
#   3. Aperte KEY(0) para resetar: a mensagem aparece.
#   4. Digite letras: elas voltam em maiusculas.
#   5. Digite um digito: aparece a conta.
#
# MAPA DE MEMORIA USADO (ver mips_soc.vhd)
#
#   0x1000_0000  DATA     escrita envia, leitura recebe
#   0x1000_0004  STATUS   bit0 TX_READY, bit1 RX_VALID
# -------------------------------------------------------------------------

        .equ UART_BASE,   0x10000000
        .equ UART_DATA,   0x0
        .equ UART_STATUS, 0x4

        .equ TX_READY,    0x1
        .equ RX_VALID,    0x2

        .text

main:
        # $s7 guarda a base da UART durante todo o programa
        li   $s7, UART_BASE

        # ---------------------------------------------------------------
        # mensagem de boas-vindas
        # ---------------------------------------------------------------
        jal  envia_banner

laco_principal:
        jal  recebe_byte            # $v0 = caractere recebido
        move $s0, $v0               # guarda: ler DATA de novo consumiria

        # ---------------------------------------------------------------
        # digito de '0' a '9' ? entao mostra a conta digito * 2
        # ---------------------------------------------------------------
        slti $t0, $s0, 0x30         # menor que '0' ?
        bnez $t0, nao_digito
        slti $t0, $s0, 0x3A         # menor que ':' (ou seja, <= '9') ?
        beqz $t0, nao_digito

        jal  mostra_tabuada
        j    laco_principal

nao_digito:
        # ---------------------------------------------------------------
        # minuscula de 'a' a 'z' ? converte para maiuscula
        # ---------------------------------------------------------------
        slti $t0, $s0, 0x61         # menor que 'a' ?
        bnez $t0, ecoa
        slti $t0, $s0, 0x7B         # menor que '{' (ou seja, <= 'z') ?
        beqz $t0, ecoa

        addi $s0, $s0, -32          # 'a' - 'A' = 32

ecoa:
        move $a0, $s0
        jal  envia_byte

        # Enter tambem imprime um line feed, para o terminal nao
        # sobrescrever a propria linha
        li   $t0, 13                # CR
        bne  $s0, $t0, laco_principal
        li   $a0, 10                # LF
        jal  envia_byte
        j    laco_principal


# -------------------------------------------------------------------------
# envia_byte(byte em $a0)
#
# Espera o transmissor ficar livre e escreve o byte.
#
# O laco de espera e o coracao do conceito A: o periferico tem tempo
# proprio (um byte a 115200 bps leva ~87 us, uns 4300 ciclos de clock),
# e o processador PRECISA sincronizar com ele lendo o status.
# -------------------------------------------------------------------------
envia_byte:
espera_tx:
        lw   $t8, UART_STATUS($s7)
        andi $t8, $t8, TX_READY
        beqz $t8, espera_tx         # ocupado: tenta de novo

        sw   $a0, UART_DATA($s7)    # dispara o envio
        jr   $ra


# -------------------------------------------------------------------------
# recebe_byte() -> byte em $v0
#
# Espera chegar um byte e o devolve. Ler DATA consome o dado, por isso
# o valor e devolvido num registrador.
# -------------------------------------------------------------------------
recebe_byte:
espera_rx:
        lw   $t8, UART_STATUS($s7)
        andi $t8, $t8, RX_VALID
        beqz $t8, espera_rx         # nada chegou ainda

        lw   $v0, UART_DATA($s7)
        jr   $ra


# -------------------------------------------------------------------------
# envia_banner()
#
# Imprime "MIPS DESCOMP\r\n> ". A string fica montada em registradores
# com lui/ori em vez de vir da .data, porque a RAM da FPGA nasce zerada
# e este processador nao copia .data para a RAM no boot.
# -------------------------------------------------------------------------
envia_banner:
        move $s6, $ra               # jal aninhado: salva o retorno

        li   $a0, 'M'
        jal  envia_byte
        li   $a0, 'I'
        jal  envia_byte
        li   $a0, 'P'
        jal  envia_byte
        li   $a0, 'S'
        jal  envia_byte
        li   $a0, ' '
        jal  envia_byte
        li   $a0, 'O'
        jal  envia_byte
        li   $a0, 'K'
        jal  envia_byte
        li   $a0, 13
        jal  envia_byte
        li   $a0, 10
        jal  envia_byte
        li   $a0, '>'
        jal  envia_byte
        li   $a0, ' '
        jal  envia_byte

        move $ra, $s6
        jr   $ra


# -------------------------------------------------------------------------
# mostra_tabuada(digito ASCII em $s0)
#
# Imprime "<d>x2=<r>" onde r = d * 2, usando mult (conceito B+).
# O resultado tem no maximo 2 digitos (9*2 = 18).
# -------------------------------------------------------------------------
mostra_tabuada:
        move $s6, $ra

        addi $s1, $s0, -0x30        # valor numerico do digito

        # eco do digito
        move $a0, $s0
        jal  envia_byte

        li   $a0, 'x'
        jal  envia_byte
        li   $a0, '2'
        jal  envia_byte
        li   $a0, '='
        jal  envia_byte

        # multiplicacao por 2 usando o multiplicador de verdade
        li   $t0, 2
        mult $s1, $t0
        mflo $s2                    # resultado em $s2

        # dezena, se houver
        slti $t0, $s2, 10
        bnez $t0, so_unidade

        li   $t1, 10
        li   $s3, 0
conta_dezena:
        slt  $t2, $s2, $t1          # $s2 < 10 ?
        bnez $t2, imprime_dezena
        sub  $s2, $s2, $t1
        addi $s3, $s3, 1
        j    conta_dezena

imprime_dezena:
        addi $a0, $s3, 0x30
        jal  envia_byte

so_unidade:
        addi $a0, $s2, 0x30
        jal  envia_byte

        li   $a0, 13
        jal  envia_byte
        li   $a0, 10
        jal  envia_byte
        li   $a0, '>'
        jal  envia_byte
        li   $a0, ' '
        jal  envia_byte

        move $ra, $s6
        jr   $ra
