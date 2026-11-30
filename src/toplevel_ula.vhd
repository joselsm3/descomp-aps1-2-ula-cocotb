-------------------------------------------------
-- Toplevel de teste da ULA na FPGA
--
-- Entradas (10 chaves):
--   SW(2 downto 0) -> operando A
--   SW(5 downto 3) -> operando B
--   SW(9 downto 6) -> control da ULA (4 bits)
--
-- Saidas (10 LEDs):
--   LEDR(2 downto 0) -> resultado
--   LEDR(7)          -> flag_overflow
--   LEDR(8)          -> flag_zero
--   LEDR(9)          -> flag_neg
--
-- Os operandos sao colocados nos bits mais significativos (31 downto 29)
-- para que as flags de negativo e overflow possam ser observadas com
-- apenas 3 chaves por operando.
--
-- NOTA: o control passou de 3 para 4 bits quando a ULA ganhou
-- comparacoes, deslocamentos e lui, entao SW(9) deixou de ser a chave
-- nao utilizada e virou o bit mais significativo do control.
--
-- Com os operandos nos bits altos, as operacoes de deslocamento e lui
-- aparecem nos LEDs de forma pouco informativa (o deslocamento usa
-- A(4 downto 0), que aqui e sempre zero). Este toplevel continua util
-- para as operacoes aritmeticas e logicas; a cobertura completa da ULA
-- esta nos testes cocotb.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity toplevel_ula is
  port (
    SW   : in  std_logic_vector(9 downto 0);
    LEDR : out std_logic_vector(9 downto 0)
  );
end entity toplevel_ula;

-------------------------------------------------

architecture RTL of toplevel_ula is

  component ULA is
    port (
      A             : in  std_logic_vector(31 downto 0);
      B             : in  std_logic_vector(31 downto 0);
      control       : in  std_logic_vector(3 downto 0);
      result        : out std_logic_vector(31 downto 0);
      flag_neg      : out std_logic;
      flag_zero     : out std_logic;
      flag_overflow : out std_logic
    );
  end component;

  signal a_in, b_in  : std_logic_vector(31 downto 0);
  signal result_int  : std_logic_vector(31 downto 0);
  signal neg_int     : std_logic;
  signal zero_int    : std_logic;
  signal overflow_int: std_logic;

begin

  -- operandos nos bits altos, restante em zero
  a_in <= SW(2 downto 0) & (28 downto 0 => '0');
  b_in <= SW(5 downto 3) & (28 downto 0 => '0');

  ULA_TESTE : ULA
    port map (
      A             => a_in,
      B             => b_in,
      control       => SW(9 downto 6),
      result        => result_int,
      flag_neg      => neg_int,
      flag_zero     => zero_int,
      flag_overflow => overflow_int
    );

  LEDR(2 downto 0) <= result_int(31 downto 29);
  LEDR(6 downto 3) <= (others => '0');
  LEDR(7)          <= overflow_int;
  LEDR(8)          <= zero_int;
  LEDR(9)          <= neg_int;

end architecture RTL;
