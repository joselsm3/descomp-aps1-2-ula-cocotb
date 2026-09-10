TOPLEVEL_LANG = vhdl
TOPLEVEL = ula

# a ordem importa: as entidades usadas como componentes vem antes
VHDL_SOURCES = ../src/ula_fullAdder.vhd \
               ../src/ula_logicUnit.vhd \
               ../src/ula_1bit.vhd \
               ../src/ula_32bits.vhd \
               ../src/ula_flags.vhd \
               ../src/ula.vhd

MODULE = test_ula

SIM = ghdl
SIM_ARGS= --vcd=sim.vcd

include $(shell cocotb-config --makefiles)/Makefile.sim
