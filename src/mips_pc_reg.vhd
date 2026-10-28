-------------------------------------------------
-- Registrador de PC (program counter) do MIPS
--
-- Registrador de 32 bits com reset assincrono e enable.
-- D recebe o nextPC, Q entrega o PC atual.
-- No toplevel o enable fica amarrado em '1' (o PC avanca
-- em todo ciclo, porque o processador e single-cycle).
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity mips_pc_reg is
  generic (
    dataWidth : natural := 32
  );
  port (
    clk    : in  std_logic;
    reset  : in  std_logic;
    enable : in  std_logic;
    D      : in  std_logic_vector(dataWidth-1 downto 0);
    Q      : out std_logic_vector(dataWidth-1 downto 0)
  );
end entity mips_pc_reg;

-------------------------------------------------

architecture RTL of mips_pc_reg is

  signal pc_int : std_logic_vector(dataWidth-1 downto 0) := (others => '0');

begin

  process (clk, reset)
  begin
    if (reset = '1') then
      pc_int <= (others => '0');
    elsif (rising_edge(clk)) then
      if (enable = '1') then
        pc_int <= D;
      end if;
    end if;
  end process;

  Q <= pc_int;

end architecture RTL;
