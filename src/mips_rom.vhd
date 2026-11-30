-------------------------------------------------
-- Memoria de instrucoes (ROM) do MIPS simplificado
--
-- 10 bits de endereco -> 1024 palavras de 32 bits.
-- O endereco recebido ja e o endereco de palavra, ou seja,
-- o toplevel deve ligar PC(11 downto 2) nesta porta.
--
-- Leitura puramente combinacional (sem clock).
--
-- O conteudo NAO fica mais escrito a mao aqui: vem do pacote
-- mips_rom_init, que e gerado por tools/asm.py a partir de um
-- arquivo .asm versionado em programs/. Para trocar o programa:
--
--     python tools/asm.py programs/<prog>.asm --vhdl src/mips_rom_init.vhd
--
-- (ou 'make -C test rom-gen', que faz isso com o programa padrao).
-------------------------------------------------

library IEEE;
use IEEE.std_logic_1164.all;
use ieee.numeric_std.all;

use work.mips_rom_init.all;

-------------------------------------------------

entity mips_rom is
   generic (
          dataWidth: natural := 32;
          addrWidth: natural := 10
   );
   port (
          addr : in  std_logic_vector (addrWidth-1 DOWNTO 0);
          data : out std_logic_vector (dataWidth-1 DOWNTO 0)
   );
end entity;

-------------------------------------------------

architecture bhv of mips_rom is

  -- o pacote gerado define ROM_DEPTH, rom_array e ROM_CONTENT
  signal memROM : rom_array := ROM_CONTENT;

begin

    data <= memROM (to_integer(unsigned(addr)));

end architecture;
