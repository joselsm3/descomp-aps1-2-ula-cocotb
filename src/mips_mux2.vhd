-------------------------------------------------
-- Mux generico de 2 entradas
--
-- A largura dos dados e parametrizada por dataWidth, para o
-- mesmo componente servir tanto aos muxes de 32 bits (mem_read)
-- quanto ao mux de 5 bits de endereco de registrador (rd_src).
--
--   sel = '0' -> data_in0
--   sel = '1' -> data_in1
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity mips_mux2 is
  generic (
    dataWidth : natural := 32
  );
  port (
    sel       : in  std_logic;
    data_in0  : in  std_logic_vector(dataWidth-1 downto 0);
    data_in1  : in  std_logic_vector(dataWidth-1 downto 0);
    data_out  : out std_logic_vector(dataWidth-1 downto 0)
  );
end entity mips_mux2;

-------------------------------------------------

architecture RTL of mips_mux2 is
begin

  data_out <= data_in0 when sel = '0' else
              data_in1;

end architecture RTL;
