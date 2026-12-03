# -------------------------------------------------------------------------
# Suite de testes cocotb do MIPS (DESCOMP - APS)
#
# Uso:
#   make tests        roda TODOS os testes (e o que o CI roda)
#   make ula          so a ULA
#   make tabela       gera docs/tabela_de_controle.md e testa o decoder
#   make rom          so a ROM
#   make ram          so a RAM
#   make cpu          so o core do processador (um teste por instrucao)
#   make programa     so o teste do processador completo com programa real
#   make demo         programa que cobre C a B+, com 20 resultados conferidos
#   make uart         so o periferico UART (conceito A)
#   make vga          controlador de video: temporizacao real + conteudo
#   make vga_tela     so o conteudo da tela (geometria reduzida, rapido)
#   make periph       botoes + timer + LFSR
#   make soc          so o SoC completo com todos os perifericos
#   make soc_perif    SoC rodando o programa que testa cada periferico
#   make snake        o JOGO do conceito A+ rodando no processador
#   make captura      grava os quadros do jogo (para virar GIF)
#   make captura-vga  grava UM quadro dos pinos VGA, geometria real
#   make asm          so o montador (Python puro, sem simulador)
#   make rom-gen      regera src/mips_rom_init.vhd a partir do .asm padrao
#   make clean        limpa artefatos de simulacao
#
# Na maquina local nao ha ghdl/cocotb instalados: use os scripts
# ../run_tests.ps1 (PowerShell) ou ../run_tests.sh (bash), que rodam
# esta mesma Makefile dentro da imagem Docker do CI.
# -------------------------------------------------------------------------

TOPLEVEL_LANG = vhdl

SIM = ghdl
SIM_ARGS = --vcd=sim.vcd

PYTHON ?= python3
SRC    := ../src
TOOLS  := ../tools
PROGS  := ../programs

# -------------------------------------------------------------------------
# Listas de fontes, em UM lugar so.
# A ordem importa: as entidades usadas como componentes vem antes.
# -------------------------------------------------------------------------

ULA_SOURCES := $(SRC)/ula_fullAdder.vhd \
               $(SRC)/ula_logicUnit.vhd \
               $(SRC)/ula_1bit.vhd \
               $(SRC)/ula_32bits.vhd \
               $(SRC)/ula_flags.vhd \
               $(SRC)/ula_shifter.vhd \
               $(SRC)/ula.vhd

ROM_SOURCES := $(SRC)/mips_rom_init.vhd \
               $(SRC)/mips_rom.vhd

RAM_SOURCES := $(SRC)/mips_ram.vhd

# Core do processador: ULA + componentes do datapath + decoder.
# Nao inclui as memorias -- nos testes do core elas sao modeladas em
# Python (ver test/mips_harness.py).
#
# ATENCAO: o GHDL NAO falha quando um componente instanciado nao foi
# compilado. Ele apenas avisa
#
#     warning: instance "x" of component "y" is not bound
#
# e simula a instancia como caixa-preta, com as saidas indefinidas.
# Um arquivo esquecido aqui vira um bug silencioso (foi o que
# aconteceu com mips_store_align: nenhum store funcionava, e o unico
# sintoma era "laco infinito" em todos os testes). Ao acrescentar um
# .vhd, acrescente nas DUAS listas: esta e a do quartus/mips.qsf.
CPU_SOURCES := $(ULA_SOURCES) \
               $(SRC)/mips_pc_reg.vhd \
               $(SRC)/mips_reg_file.vhd \
               $(SRC)/mips_sign_extender.vhd \
               $(SRC)/mips_mux2.vhd \
               $(SRC)/mips_mux4.vhd \
               $(SRC)/mips_branch_unit.vhd \
               $(SRC)/mips_hilo.vhd \
               $(SRC)/mips_store_align.vhd \
               $(SRC)/mips_load_extend.vhd \
               $(SRC)/mips_decoder.vhd \
               $(SRC)/mips_cpu.vhd

# Periferico UART e SoC (conceito A)
UART_SOURCES := $(SRC)/uart_tx.vhd                 $(SRC)/uart_rx.vhd                 $(SRC)/mips_uart.vhd

# Controlador de video (conceito A). vga_sync vem antes de mips_vga,
# que o instancia.
VGA_SOURCES := $(SRC)/vga_sync.vhd \
               $(SRC)/mips_vga.vhd

# Perifericos de apoio do jogo (conceito A)
PERIPH_SOURCES := $(SRC)/periph_buttons.vhd \
                  $(SRC)/periph_timer.vhd \
                  $(SRC)/periph_lfsr.vhd \
                  $(SRC)/periph_hex.vhd

SOC_SOURCES := $(CPU_SOURCES) \
               $(UART_SOURCES) \
               $(VGA_SOURCES) \
               $(PERIPH_SOURCES) \
               $(SRC)/mips_ram.vhd \
               $(SRC)/mips_soc.vhd

# Programa que vai para a ROM do projeto Quartus, ou seja, o que roda
# na FPGA. E a aplicacao do conceito A+.
#
# A escolha NAO e cosmetica: a ROM e um array constante, e o Quartus faz
# propagacao de constantes ATRAVES dela. Com um programa trivial na ROM
# ele provava que a UART nunca recebe escrita e que except e sempre '0',
# removia 663 registradores, e o relatorio de area ficava sem sentido
# (210 ALMs, 0 DSP, 0 bits de memoria). Com a aplicacao real na ROM os
# numeros do README passam a descrever o circuito que de fato existe.
#
# Sao DOIS pacotes de ROM, um por projeto Quartus:
#
#   src/mips_rom_init.vhd        <- snake.asm      (mips.qsf, o sistema
#                                                   completo que vai para
#                                                   a placa)
#   src/mips_rom_init_core.vhd   <- demo_bmais.asm (mips_core.qsf, so o
#                                                   processador, conceito B+)
#
# Antes os dois projetos disputavam o mesmo arquivo, e trocar o programa
# para gravar o jogo deixava os numeros do B+ inconsistentes.
ROM_PROGRAM ?= $(PROGS)/snake.asm

# -------------------------------------------------------------------------
# Alvo padrao da inclusao do cocotb (sobrescrito por cada alvo real)
# -------------------------------------------------------------------------

TOPLEVEL     ?= ula
MODULE       ?= test_ula
VHDL_SOURCES ?= $(ULA_SOURCES)

# Um diretorio de build por entidade, para os alvos nao se atropelarem
SIM_BUILD ?= sim_build/$(TOPLEVEL)

include $(shell cocotb-config --makefiles)/Makefile.sim

# -------------------------------------------------------------------------
# Alvos
# -------------------------------------------------------------------------

# 'tests' roda tudo em sequencia e falha se qualquer um falhar.
# Cada sub-make e uma invocacao independente porque cocotb amarra
# TOPLEVEL/MODULE no momento da inclusao da Makefile.sim.
#
# O alvo NAO pode se chamar 'all': a Makefile.sim do cocotb ja define
# 'all: sim', e definir 'all' de novo aqui apenas acrescenta
# pre-requisitos ao alvo existente -- o 'sim' dele continuaria rodando,
# repetindo a ULA (TOPLEVEL padrao) no fim da suite.
tests: asm ula tabela rom ram cpu programa demo uart vga periph soc soc_perif snake
	@echo ""
	@echo "================================"
	@echo " TODOS OS TESTES PASSARAM"
	@echo "================================"

ula:
	$(MAKE) sim TOPLEVEL=ula \
	            MODULE=test_ula \
	            SIM_BUILD=sim_build/ula \
	            VHDL_SOURCES="$(ULA_SOURCES)"

# ROM_PROGRAM_NAME vai no AMBIENTE porque test_mips_rom.py monta o
# MESMO .asm que gerou o pacote da ROM para comparar com o hardware.
# Sem isso o teste usa o proprio default e trocar ROM_PROGRAM aqui o
# quebra -- foi o que aconteceu ao mudar o programa padrao de
# genius.asm para snake.asm. Derivando do ROM_PROGRAM, o nome do
# programa existe em UM lugar so.
rom: rom-gen
	ROM_PROGRAM_NAME=$(notdir $(ROM_PROGRAM)) $(MAKE) sim TOPLEVEL=mips_rom \
	            MODULE=test_mips_rom \
	            SIM_BUILD=sim_build/rom \
	            VHDL_SOURCES="$(ROM_SOURCES)"

ram:
	$(MAKE) sim TOPLEVEL=mips_ram \
	            MODULE=test_mips_ram \
	            SIM_BUILD=sim_build/ram \
	            VHDL_SOURCES="$(RAM_SOURCES)"

# Testes do core, um por instrucao. As memorias sao modeladas em Python.
cpu:
	$(MAKE) sim TOPLEVEL=mips_cpu \
	            MODULE=test_mips_cpu \
	            SIM_BUILD=sim_build/cpu \
	            VHDL_SOURCES="$(CPU_SOURCES)"

# Teste do processador COMPLETO rodando um programa MIPS real.
#
# O pacote da ROM com este programa e gerado em ../build/, e nao em
# src/, de proposito: src/mips_rom_init.vhd pertence ao programa padrao
# (smoke.asm) e e o que o Quartus compila. Como cada alvo tem seu
# proprio SIM_BUILD, os dois pacotes de mesmo nome nunca colidem.
PROG_ASM ?= $(PROGS)/fibonacci.asm
PROG_PKG := ../build/mips_rom_init_prog.vhd

programa:
	mkdir -p ../build
	$(PYTHON) $(TOOLS)/asm.py $(PROG_ASM) --vhdl $(PROG_PKG)
	$(MAKE) sim TOPLEVEL=mips_word_toplevel \
	            MODULE=test_mips_programa \
	            SIM_BUILD=sim_build/programa \
	            VHDL_SOURCES="$(CPU_SOURCES) \
	                          $(PROG_PKG) \
	                          $(SRC)/mips_rom.vhd \
	                          $(SRC)/mips_ram.vhd \
	                          $(SRC)/mips_word_toplevel.vhd"

# Programa de demonstracao dos conceitos C a B+, no processador
# completo (core + ROM + RAM, sem periferico nenhum -- o escopo do B+).
#
# Grava 20 resultados em enderecos conhecidos da RAM e o teste confere
# valor por valor, com a conta de cada um documentada.
DEMO_ASM ?= $(PROGS)/demo_bmais.asm
DEMO_PKG := ../build/mips_rom_init_demo.vhd

demo:
	mkdir -p ../build
	$(PYTHON) $(TOOLS)/asm.py $(DEMO_ASM) --vhdl $(DEMO_PKG)
	$(MAKE) sim TOPLEVEL=mips_word_toplevel 	            MODULE=test_demo_bmais 	            SIM_BUILD=sim_build/demo 	            VHDL_SOURCES="$(CPU_SOURCES) 	                          $(DEMO_PKG) 	                          $(SRC)/mips_rom.vhd 	                          $(SRC)/mips_ram.vhd 	                          $(SRC)/mips_word_toplevel.vhd"

# Periferico UART. CLKS_PER_BIT e reduzido via generic para a
# simulacao nao gastar milhares de ciclos por byte: o protocolo e o
# mesmo, so o periodo de bit e mais curto. Na FPGA vale o 434 do
# top_de0cv (50 MHz / 115200 bps).
uart:
	$(MAKE) sim TOPLEVEL=mips_uart 	            MODULE=test_uart 	            SIM_BUILD=sim_build/uart 	            SIM_ARGS="-gCLKS_PER_BIT=8" 	            VHDL_SOURCES="$(UART_SOURCES)"

# SoC completo (conceito A): core + memorias + UART + decodificador de
# enderecos, rodando um programa MIPS real. CLKS_PER_BIT reduzido pelo
# mesmo motivo do alvo 'uart'.
SOC_ASM ?= $(PROGS)/uart_hello.asm
SOC_PKG := ../build/mips_rom_init_soc.vhd

soc:
	mkdir -p ../build
	$(PYTHON) $(TOOLS)/asm.py $(SOC_ASM) --vhdl $(SOC_PKG)
	$(MAKE) sim TOPLEVEL=mips_soc 	            MODULE=test_mips_soc 	            SIM_BUILD=sim_build/soc 	            SIM_ARGS="-gCLKS_PER_BIT=8" 	            VHDL_SOURCES="$(CPU_SOURCES) 	                          $(UART_SOURCES) 	                          $(SOC_PKG) 	                          $(SRC)/mips_rom.vhd 	                          $(SRC)/mips_ram.vhd 	                          $(VGA_SOURCES) 	                          $(PERIPH_SOURCES) 	                          $(SRC)/mips_soc.vhd"

# Controlador de video (conceito A), em DOIS alvos.
#
# 'vga' roda a geometria REAL (os generics padrao): 800 ciclos por
# linha, 525 linhas por quadro. So a temporizacao, que e o que precisa
# da geometria de verdade.
#
# 'vga_tela' encolhe a tela por generic e testa o CONTEUDO: tiles,
# paleta, cor de fundo, registradores, ENABLE.
#
# A divisao e por tempo de simulacao. Para saber em que pixel a
# varredura esta, o teste ancora na descida de vsync -- e num quadro
# real isso custa 490 linhas = 392.000 ciclos = ~25 s POR TESTE. Com
# tudo junto na geometria real a suite do VGA levava 6m33s; assim leva
# menos de 1 minuto. As constantes de test_vga_tela.py tem que casar
# com os -g daqui, e o primeiro teste do arquivo trava isso.
vga: vga_tela
	$(MAKE) sim TOPLEVEL=mips_vga 	            MODULE=test_vga 	            SIM_BUILD=sim_build/vga 	            VHDL_SOURCES="$(VGA_SOURCES)"

vga_tela:
	$(MAKE) sim TOPLEVEL=mips_vga 	            MODULE=test_vga_tela 	            SIM_BUILD=sim_build/vga_tela 	            SIM_ARGS="-gH_VISIBLE=64 -gH_FRONT=4 -gH_SYNC=8 -gH_BACK=4 	                      -gV_VISIBLE=48 -gV_FRONT=2 -gV_SYNC=2 -gV_BACK=2" 	            VHDL_SOURCES="$(VGA_SOURCES)"

# Perifericos de apoio do jogo, um alvo por bloco. Cada um e o
# toplevel do proprio teste, entao nao existe testbench em VHDL: o
# cocotb aciona os pinos direto do Python.
periph: botoes timer lfsr

# DEBOUNCE_CYCLES e reduzido por generic: com os 250.000 ciclos reais
# (10 ms) cada apertada custaria 10 ms de tempo simulado, e o teste
# aperta os botoes dezenas de vezes. O COMPORTAMENTO do filtro e o
# mesmo, so a janela e mais curta.
botoes:
	$(MAKE) sim TOPLEVEL=periph_buttons 	            MODULE=test_buttons 	            SIM_BUILD=sim_build/botoes 	            SIM_ARGS="-gDEBOUNCE_CYCLES=8" 	            VHDL_SOURCES="$(SRC)/periph_buttons.vhd"

timer:
	$(MAKE) sim TOPLEVEL=periph_timer 	            MODULE=test_timer 	            SIM_BUILD=sim_build/timer 	            VHDL_SOURCES="$(SRC)/periph_timer.vhd"

lfsr:
	$(MAKE) sim TOPLEVEL=periph_lfsr 	            MODULE=test_lfsr 	            SIM_BUILD=sim_build/lfsr 	            VHDL_SOURCES="$(SRC)/periph_lfsr.vhd"

# SoC rodando perif_test.asm: exercita TODOS os perifericos e relata o
# resultado pela serial, que o teste decodifica (ver test_soc_perif.py).
#
# E um alvo separado de 'soc' porque o pacote VHDL da ROM carrega UM
# programa, e cada alvo precisa do seu. Os nomes de arquivo diferem,
# entao os dois nunca colidem em ../build/.
PERIF_ASM ?= $(PROGS)/perif_test.asm
PERIF_PKG := ../build/mips_rom_init_perif.vhd

soc_perif:
	mkdir -p ../build
	$(PYTHON) $(TOOLS)/asm.py $(PERIF_ASM) --vhdl $(PERIF_PKG)
	$(MAKE) sim TOPLEVEL=mips_soc 	            MODULE=test_soc_perif 	            SIM_BUILD=sim_build/soc_perif 	            SIM_ARGS="-gCLKS_PER_BIT=8 -gDEBOUNCE_CYCLES=4" 	            VHDL_SOURCES="$(CPU_SOURCES) 	                          $(UART_SOURCES) 	                          $(VGA_SOURCES) 	                          $(PERIPH_SOURCES) 	                          $(PERIF_PKG) 	                          $(SRC)/mips_rom.vhd 	                          $(SRC)/mips_ram.vhd 	                          $(SRC)/mips_soc.vhd"

# O JOGO do conceito A+ rodando no processador (ver test_snake.py).
#
# Dois encurtamentos, e so dois:
#
#   - a geometria do VGA, por generic do mips_soc: 80 x 54 em vez de
#     800 x 525, porque o laco do jogo espera a flag de quadro a cada
#     passo e um quadro real sao 420.000 ciclos de simulacao;
#   - as constantes de velocidade do jogo, pelo --equ do montador, que
#     sobrescreve o .equ do fonte: o periodo real do timer e de
#     3.125.000 ciclos (8 passos por segundo).
#
# O PROGRAMA e o mesmo bit a bit tirando esses numeros -- nao existe
# uma versao "de teste" do snake.asm. A logica verificada (movimento,
# crescimento, colisao, pontuacao) nao depende de nenhum deles.
SNAKE_ASM ?= $(PROGS)/snake.asm
SNAKE_PKG := ../build/mips_rom_init_snake.vhd

TELA_SIM := -gH_VISIBLE=64 -gH_FRONT=4 -gH_SYNC=8 -gH_BACK=4             -gV_VISIBLE=48 -gV_FRONT=2 -gV_SYNC=2 -gV_BACK=2

snake:
	mkdir -p ../build
	$(PYTHON) $(TOOLS)/asm.py $(SNAKE_ASM) 	    --equ VEL_INICIAL=200 --equ VEL_PASSO=20 --equ VEL_MINIMA=100 	    --vhdl $(SNAKE_PKG)
	$(MAKE) sim TOPLEVEL=mips_soc 	            MODULE=test_snake 	            SIM_BUILD=sim_build/snake 	            SIM_ARGS="-gCLKS_PER_BIT=8 -gDEBOUNCE_CYCLES=4 $(TELA_SIM)" 	            VHDL_SOURCES="$(CPU_SOURCES) 	                          $(UART_SOURCES) 	                          $(VGA_SOURCES) 	                          $(PERIPH_SOURCES) 	                          $(SNAKE_PKG) 	                          $(SRC)/mips_rom.vhd 	                          $(SRC)/mips_ram.vhd 	                          $(SRC)/mips_soc.vhd"

# Tabela de sinais de controle por instrucao.
#
# GERA docs/tabela_de_controle.md lendo os sinais do decoder para cada
# uma das 48 instrucoes, e ao mesmo tempo testa os casos que separam
# instrucoes vizinhas. A tabela do README nunca pode discordar do
# hardware porque ela E a leitura do hardware.
tabela:
	$(MAKE) sim TOPLEVEL=mips_decoder 	            MODULE=test_decoder_tabela 	            SIM_BUILD=sim_build/tabela 	            VHDL_SOURCES="$(SRC)/mips_decoder.vhd"

# CAPTURA o que o jogo desenha, para virar imagem. Nao e teste de
# corretude (isso e o alvo snake): grava a grade de tiles quadro a
# quadro em ../build/snake_frames.txt, jogando sozinho.
#
# tools/render_snake.py converte em GIF e PNG, e roda FORA do
# container -- o Pillow nao esta instalado na imagem do CI.
#
# Nao entra no make tests: nada aqui verifica o processador, e a
# captura do quadro VGA real leva minutos.
captura:
	mkdir -p ../build
	$(PYTHON) $(TOOLS)/asm.py $(SNAKE_ASM) 	    --equ VEL_INICIAL=200 --equ VEL_PASSO=20 --equ VEL_MINIMA=100 	    --vhdl $(SNAKE_PKG)
	$(MAKE) sim TOPLEVEL=mips_soc 	            MODULE=test_captura 	            SIM_BUILD=sim_build/captura 	            SIM_ARGS="-gCLKS_PER_BIT=8 -gDEBOUNCE_CYCLES=4 $(TELA_SIM)" 	            VHDL_SOURCES="$(CPU_SOURCES) 	                          $(UART_SOURCES) 	                          $(VGA_SOURCES) 	                          $(PERIPH_SOURCES) 	                          $(SNAKE_PKG) 	                          $(SRC)/mips_rom.vhd 	                          $(SRC)/mips_ram.vhd 	                          $(SRC)/mips_soc.vhd"

# Captura UM quadro dos pinos VGA, na geometria REAL de 800x525.
# 420.000 amostras: leva minutos. Prova que o caminho
# tile -> paleta -> pixel -> pino esta certo de ponta a ponta.
captura-vga:
	mkdir -p ../build
	$(PYTHON) $(TOOLS)/asm.py $(SNAKE_ASM) 	    --equ VEL_INICIAL=200 --equ VEL_PASSO=20 --equ VEL_MINIMA=100 	    --vhdl $(SNAKE_PKG)
	CAPTURA_VGA=1 CAPTURA_PASSOS=4 $(MAKE) sim TOPLEVEL=mips_soc 	            MODULE=test_captura 	            SIM_BUILD=sim_build/captura_vga 	            SIM_ARGS="-gCLKS_PER_BIT=8 -gDEBOUNCE_CYCLES=4" 	            VHDL_SOURCES="$(CPU_SOURCES) 	                          $(UART_SOURCES) 	                          $(VGA_SOURCES) 	                          $(PERIPH_SOURCES) 	                          $(SNAKE_PKG) 	                          $(SRC)/mips_rom.vhd 	                          $(SRC)/mips_ram.vhd 	                          $(SRC)/mips_soc.vhd"

# Testes do montador: Python puro, nao precisam de simulador
asm:
	cd .. && $(PYTHON) -m pytest test/test_asm.py test/test_projeto.py -q

# Regera o pacote VHDL com o conteudo da ROM a partir do assembly.
# Fica como dependencia de 'rom' para o .vhd nunca ficar dessincronizado
# do .asm versionado.
CORE_PROGRAM ?= $(PROGS)/demo_bmais.asm

rom-gen:
	$(PYTHON) $(TOOLS)/asm.py $(ROM_PROGRAM)  --vhdl $(SRC)/mips_rom_init.vhd
	$(PYTHON) $(TOOLS)/asm.py $(CORE_PROGRAM) --vhdl $(SRC)/mips_rom_init_core.vhd

clean::
	rm -rf sim_build __pycache__ results.xml *.vcd

.PHONY: tests ula tabela rom ram cpu programa demo uart vga vga_tela periph botoes timer lfsr soc soc_perif snake captura captura-vga asm rom-gen

