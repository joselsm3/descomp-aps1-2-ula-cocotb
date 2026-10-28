-------------------------------------------------
-- Extensor de sinal do MIPS
--
-- Replica o bit mais significativo da entrada de 16 bits
-- nos 16 bits altos da saida de 32 bits.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity mips_sign_extender is
  generic (
    inWidth  : natural := 16;
    outWidth : natural := 32
  );
  port (
    data_in  : in  std_logic_vector(inWidth-1 downto 0);
    data_out : out std_logic_vector(outWidth-1 downto 0)
  );
end entity mips_sign_extender;

-------------------------------------------------

architecture RTL of mips_sign_extender is
begin

  data_out <= (outWidth-1 downto inWidth => data_in(inWidth-1)) & data_in;

end architecture RTL;
