# -------------------------------------------------------------------------
# Restricoes de tempo do MIPS (DESCOMP - APS)
#
# Sem este arquivo o Timing Analyzer nao reporta Fmax: ele avisa
# "No paths found" / usa um clock inferido de 1 GHz e os numeros do
# relatorio nao significam nada.
#
# O clock real da DE0-CV e de 50 MHz (periodo de 20 ns).
#
# IMPORTANTE: o nome usado em create_clock tem que ser um pino que
# EXISTA no netlist elaborado, ou seja, uma porta da entidade de topo
# (top_de0cv). Um create_clock apontando para um pino de uma entidade
# que nao e o topo e silenciosamente ignorado (Warning 332174/332049) --
# foi o que aconteceu no projeto da ULA deste repo.
# -------------------------------------------------------------------------

# Clock de 50 MHz vindo do oscilador da placa
create_clock -name CLOCK_50 -period 20.000 [get_ports CLOCK_50]

# -------------------------------------------------------------------------
# Clock do processador: CLOCK_50 dividido por 2 = 25 MHz
#
# O divisor e um flip-flop em top_de0cv (clk_cpu). Sem declarar o clock
# derivado aqui, o Timing Analyzer trataria clk_cpu como um sinal de
# dado qualquer e analisaria o processador no periodo de 20 ns -- que e
# justamente o que ele NAO consegue cumprir (Fmax medido de 36,84 MHz).
#
# Com create_generated_clock o dominio do processador e analisado em
# 40 ns, que e o periodo real.
# -------------------------------------------------------------------------

create_generated_clock -name CLK_CPU                        -source [get_ports CLOCK_50]                        -divide_by 2                        [get_registers {clk_cpu}]

# Incertezas de clock (jitter etc.) calculadas pelo proprio Quartus
derive_clock_uncertainty

# -------------------------------------------------------------------------
# Entradas e saidas assincronas
#
# Chaves, botoes, LEDs, displays e os pinos da serial nao tem relacao
# de fase com o clock: sao lidos por humanos ou atravessam dominios de
# clock (a UART se ressincroniza sozinha, ver uart_rx.vhd).
#
# Declara-los como false path evita que o Timing Analyzer reporte
# violacoes de I/O que nao significam nada e polua o relatorio -- o
# que nos interessa e o caminho critico INTERNO, entre registradores.
# -------------------------------------------------------------------------

set_false_path -from [get_ports {KEY[*]}]
set_false_path -from [get_ports {SW[*]}]
set_false_path -to   [get_ports {LEDR[*]}]
set_false_path -to   [get_ports {HEX0[*]}]
set_false_path -to   [get_ports {HEX1[*]}]
set_false_path -to   [get_ports {HEX2[*]}]
set_false_path -to   [get_ports {HEX3[*]}]
set_false_path -to   [get_ports {HEX4[*]}]
set_false_path -to   [get_ports {HEX5[*]}]
set_false_path -from [get_ports {GPIO_0[*]}]
set_false_path -to   [get_ports {GPIO_0[*]}]

# -------------------------------------------------------------------------
# Saidas do VGA
#
# Tambem false path, pelo mesmo motivo dos LEDs: o destino nao e um
# registrador com janela de setup, e o DAC resistivo da placa seguido do
# monitor. O que importa e que RGB, hsync e vsync saiam todos do MESMO
# dominio de 25 MHz -- e saem, porque nao existe segundo clock no
# projeto (ver vga_sync.vhd). Uma diferenca de alguns nanossegundos
# entre eles e irrelevante para um pixel de 40 ns.
#
# Sem declarar o false path, o Timing Analyzer reportaria violacoes de
# I/O contra um requisito que ninguem especificou, poluindo o relatorio
# e escondendo o caminho critico INTERNO, que e o que o README analisa.
# -------------------------------------------------------------------------

set_false_path -to [get_ports {VGA_HS}]
set_false_path -to [get_ports {VGA_VS}]
set_false_path -to [get_ports {VGA_R[*]}]
set_false_path -to [get_ports {VGA_G[*]}]
set_false_path -to [get_ports {VGA_B[*]}]
