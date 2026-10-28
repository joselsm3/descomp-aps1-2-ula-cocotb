-------------------------------------------------
-- Banco de registradores do MIPS (32 x 32 bits)
--
-- Duas portas de leitura assincronas (A e B) e uma porta
-- de escrita sincrona na borda de subida, habilitada por W_en.
--
-- O registrador $zero (endereco 0) e sempre lido como zero e
-- nunca pode ser escrito, como manda a arquitetura MIPS.
--
-- Reset assincrono zera todos os registradores.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity mips_reg_file is
  generic (
    dataWidth : natural := 32;
    addrWidth : natural := 5
  );
  port (
    clk    : in  std_logic;
    reset  : in  std_logic;
    A_addr : in  std_logic_vector(addrWidth-1 downto 0);
    B_addr : in  std_logic_vector(addrWidth-1 downto 0);
    W_addr : in  std_logic_vector(addrWidth-1 downto 0);
    W_en   : in  std_logic;
    W_data : in  std_logic_vector(dataWidth-1 downto 0);
    A_data : out std_logic_vector(dataWidth-1 downto 0);
    B_data : out std_logic_vector(dataWidth-1 downto 0)
  );
end entity mips_reg_file;

-------------------------------------------------

architecture RTL of mips_reg_file is

  type bancoRegistradores is array(0 to 2**addrWidth - 1) of std_logic_vector(dataWidth-1 downto 0);

  signal regs : bancoRegistradores := (others => (others => '0'));

begin

  process (clk, reset)
  begin
    if (reset = '1') then
      regs <= (others => (others => '0'));

    elsif (rising_edge(clk)) then
      -- escrita no registrador 0 e ignorada: $zero e constante
      if (W_en = '1' and unsigned(W_addr) /= 0) then
        regs(to_integer(unsigned(W_addr))) <= W_data;
      end if;
    end if;
  end process;

  -- leitura assincrona, com $zero forcado em zero
  A_data <= (others => '0') when unsigned(A_addr) = 0 else
            regs(to_integer(unsigned(A_addr)));

  B_data <= (others => '0') when unsigned(B_addr) = 0 else
            regs(to_integer(unsigned(B_addr)));

end architecture RTL;
