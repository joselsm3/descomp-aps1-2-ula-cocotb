# -------------------------------------------------------------------------
# Restricoes de tempo do projeto SO DO PROCESSADOR (conceito B+)
#
# Mesmas restricoes do mips.sdc, menos as dos pinos que este projeto nao
# tem (VGA e serial).
#
# Sem este arquivo o Timing Analyzer nao reporta Fmax: ele avisa
# "No paths found" ou usa um clock inferido de 1 GHz, e os numeros do
# relatorio nao significam nada.
#
# IMPORTANTE: o nome usado em create_clock tem que ser um pino que
# EXISTA no netlist elaborado, ou seja, uma porta da entidade de topo
# (aqui, top_de0cv_core). Um create_clock apontando para um pino de uma
# entidade que nao e o topo e silenciosamente ignorado
# (Warning 332174/332049).
# -------------------------------------------------------------------------

# Clock de 50 MHz vindo do oscilador da placa
create_clock -name CLOCK_50 -period 20.000 [get_ports CLOCK_50]

# -------------------------------------------------------------------------
# Clock do processador: CLOCK_50 dividido por 2 = 25 MHz
#
# O divisor e um flip-flop em top_de0cv_core (clk_cpu). Sem declarar o
# clock derivado aqui, o Timing Analyzer trataria clk_cpu como um sinal
# de dado qualquer e analisaria o processador no periodo de 20 ns -- que
# e justamente o que ele NAO consegue cumprir.
# -------------------------------------------------------------------------

create_generated_clock -name CLK_CPU \
                       -source [get_ports CLOCK_50] \
                       -divide_by 2 \
                       [get_registers {clk_cpu}]

# Incertezas de clock (jitter etc.) calculadas pelo proprio Quartus
derive_clock_uncertainty

# -------------------------------------------------------------------------
# Entradas e saidas assincronas
#
# Chaves, LEDs e displays nao tem relacao de fase com o clock: sao
# acionados ou lidos por humanos. Declara-los como false path evita que
# o Timing Analyzer reporte violacoes de I/O que nao significam nada e
# polua o relatorio -- o que interessa e o caminho critico INTERNO,
# entre registradores.
# -------------------------------------------------------------------------

set_false_path -from [get_ports {SW[*]}]
set_false_path -to   [get_ports {LEDR[*]}]
set_false_path -to   [get_ports {HEX0[*]}]
set_false_path -to   [get_ports {HEX1[*]}]
set_false_path -to   [get_ports {HEX2[*]}]
set_false_path -to   [get_ports {HEX3[*]}]
set_false_path -to   [get_ports {HEX4[*]}]
set_false_path -to   [get_ports {HEX5[*]}]
