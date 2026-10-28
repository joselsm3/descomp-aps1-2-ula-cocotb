-------------------------------------------------
-- Mux generico de 4 entradas
--
-- Usado pelos seletores de 2 bits do datapath:
--   alu_src2     -> escolhe a entrada B da ULA
--   control_type -> escolhe o nextPC
--
--   sel = "00" -> data_in0
--   sel = "01" -> data_in1
--   sel = "10" -> data_in2
--   sel = "11" -> data_in3
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity mips_mux4 is
  generic (
    dataWidth : natural := 32
  );
  port (
    sel       : in  std_logic_vector(1 downto 0);
    data_in0  : in  std_logic_vector(dataWidth-1 downto 0);
    data_in1  : in  std_logic_vector(dataWidth-1 downto 0);
    data_in2  : in  std_logic_vector(dataWidth-1 downto 0);
    data_in3  : in  std_logic_vector(dataWidth-1 downto 0);
    data_out  : out std_logic_vector(dataWidth-1 downto 0)
  );
end entity mips_mux4;

-------------------------------------------------

architecture RTL of mips_mux4 is
begin

  data_out <= data_in0 when sel = "00" else
              data_in1 when sel = "01" else
              data_in2 when sel = "10" else
              data_in3;

end architecture RTL;
