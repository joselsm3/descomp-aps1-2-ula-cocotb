-------------------------------------------------
-- Toplevel da FPGA com SO o processador (escopo do conceito B+)
--
-- Variante do top_de0cv sem periferico nenhum: core + ROM + RAM e
-- nada mais. Existe para medir area e Fmax do PROCESSADOR, separado do
-- VGA e dos cinco perifericos do conceito A.
--
-- Os dois toplevels convivem no mesmo src/. Qual deles e compilado e
-- decidido pelo TOP_LEVEL_ENTITY do projeto Quartus:
--
--   quartus/mips.qsf       -> top_de0cv        (sistema completo)
--   quartus/mips_core.qsf  -> top_de0cv_core   (so o processador)
--
-- =====================================================================
-- PINOS
-- =====================================================================
--
--   CLOCK_50    clock de 50 MHz da placa (dividido para 25 MHz)
--   SW(9)       reset, ativo em alto
--   SW(0)       displays: '0' mostra o PC, '1' a instrucao atual
--   HEX0..HEX5  PC ou instrucao, em hexadecimal
--   LEDR        estado
--
-- =====================================================================
-- POR QUE AS SAIDAS DE DEPURACAO SAO OBRIGATORIAS
-- =====================================================================
--
-- Sem nada ligado a pino, o Quartus poda o design inteiro: o banco de
-- registradores e a RAM so alimentam a si mesmos, entao a sintese
-- conclui que o circuito nao tem efeito observavel e remove quase
-- tudo. O relatorio dizia "pc_debug is stuck at GND" e contava 94
-- registradores no total.
--
-- Qualquer numero de area ou de Fmax tirado dali seria ficcao. Com o
-- PC, a instrucao e o except ligados a pinos, o processador precisa
-- existir de verdade para produzi-los.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity top_de0cv_core is
  port (
    CLOCK_50 : in  std_logic;
    SW       : in  std_logic_vector(9 downto 0);
    LEDR     : out std_logic_vector(9 downto 0);
    HEX0     : out std_logic_vector(6 downto 0);
    HEX1     : out std_logic_vector(6 downto 0);
    HEX2     : out std_logic_vector(6 downto 0);
    HEX3     : out std_logic_vector(6 downto 0);
    HEX4     : out std_logic_vector(6 downto 0);
    HEX5     : out std_logic_vector(6 downto 0)
  );
end entity top_de0cv_core;

-------------------------------------------------

architecture RTL of top_de0cv_core is

  component mips_word_toplevel is
    port (
      clk        : in  std_logic;
      reset      : in  std_logic;
      except     : out std_logic;
      pc_debug   : out std_logic_vector(31 downto 0);
      inst_debug : out std_logic_vector(31 downto 0)
    );
  end component;

  -- CLOCK_50 / 2, pelo mesmo motivo do top_de0cv: o Fmax medido do
  -- processador nao cumpre 50 MHz. O mips_core.sdc declara este clock
  -- derivado para o Timing Analyzer analisar o periodo certo.
  signal clk_cpu : std_logic := '0';

  signal reset      : std_logic;
  signal pc_debug   : std_logic_vector(31 downto 0);
  signal inst_debug : std_logic_vector(31 downto 0);
  signal except_sig : std_logic;

  signal mostrado : std_logic_vector(23 downto 0);

  signal heartbeat : unsigned(24 downto 0) := (others => '0');

  function hex7seg(v : std_logic_vector(3 downto 0))
      return std_logic_vector is
  begin
    case v is
      when x"0" => return "1000000";
      when x"1" => return "1111001";
      when x"2" => return "0100100";
      when x"3" => return "0110000";
      when x"4" => return "0011001";
      when x"5" => return "0010010";
      when x"6" => return "0000010";
      when x"7" => return "1111000";
      when x"8" => return "0000000";
      when x"9" => return "0010000";
      when x"A" => return "0001000";
      when x"B" => return "0000011";
      when x"C" => return "1000110";
      when x"D" => return "0100001";
      when x"E" => return "0000110";
      when others => return "0001110";   -- F
    end case;
  end function;

begin

  -----------------------------------------------
  -- divisor de clock: 50 MHz -> 25 MHz
  -----------------------------------------------

  process (CLOCK_50)
  begin
    if rising_edge(CLOCK_50) then
      clk_cpu <= not clk_cpu;
    end if;
  end process;

  reset <= SW(9);

  -----------------------------------------------
  -- o processador
  -----------------------------------------------

  CORE : mips_word_toplevel
    port map (
      clk        => clk_cpu,
      reset      => reset,
      except     => except_sig,
      pc_debug   => pc_debug,
      inst_debug => inst_debug
    );

  -----------------------------------------------
  -- displays
  -----------------------------------------------

  mostrado <= pc_debug(23 downto 0) when SW(0) = '0' else
              inst_debug(23 downto 0);

  HEX0 <= hex7seg(mostrado( 3 downto  0));
  HEX1 <= hex7seg(mostrado( 7 downto  4));
  HEX2 <= hex7seg(mostrado(11 downto  8));
  HEX3 <= hex7seg(mostrado(15 downto 12));
  HEX4 <= hex7seg(mostrado(19 downto 16));
  HEX5 <= hex7seg(mostrado(23 downto 20));

  -----------------------------------------------
  -- LEDs
  -----------------------------------------------

  process (CLOCK_50)
  begin
    if rising_edge(CLOCK_50) then
      heartbeat <= heartbeat + 1;
    end if;
  end process;

  LEDR(0)          <= heartbeat(24);          -- pisca: a placa esta viva
  LEDR(1)          <= except_sig;             -- instrucao desconhecida
  LEDR(2)          <= SW(0);                  -- o que esta nos displays
  LEDR(3)          <= reset;
  LEDR(7 downto 4) <= pc_debug(5 downto 2);
  LEDR(9 downto 8) <= inst_debug(1 downto 0);

end architecture RTL;
