TOPLEVEL_LANG = vhdl

SIM = ghdl
SIM_ARGS= --vcd=sim.vcd

# Alvo padrao: a ULA. Use "make rom" ou "make ram" para as memorias.
# a ordem importa: as entidades usadas como componentes vem antes
TOPLEVEL ?= ula
MODULE   ?= test_ula
VHDL_SOURCES ?= ../src/ula_fullAdder.vhd \
                ../src/ula_logicUnit.vhd \
                ../src/ula_1bit.vhd \
                ../src/ula_32bits.vhd \
                ../src/ula_flags.vhd \
                ../src/ula.vhd

# Um diretorio de build por entidade, para os alvos nao se atropelarem
SIM_BUILD ?= sim_build/$(TOPLEVEL)

include $(shell cocotb-config --makefiles)/Makefile.sim

ula:
	$(MAKE) sim

rom:
	$(MAKE) TOPLEVEL=mips_rom \
	        MODULE=test_mips_rom \
	        VHDL_SOURCES=../src/mips_rom.vhd

ram:
	$(MAKE) TOPLEVEL=mips_ram \
	        MODULE=test_mips_ram \
	        VHDL_SOURCES=../src/mips_ram.vhd

.PHONY: ula rom ram
