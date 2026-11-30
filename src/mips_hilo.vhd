-------------------------------------------------
-- Registradores HI e LO e multiplicador (conceito B+)
--
-- O MIPS guarda o resultado de 64 bits de uma multiplicacao em dois
-- registradores especiais, fora do banco:
--
--   HI = os 32 bits ALTOS
--   LO = os 32 bits BAIXOS
--
-- Instrucoes atendidas:
--
--   mult  rs, rt   HI:LO = rs * rt   COM sinal
--   multu rs, rt   HI:LO = rs * rt   SEM sinal
--   mfhi  rd       rd = HI    (move from HI)
--   mflo  rd       rd = LO    (move from LO)
--   mthi  rs       HI = rs    (move to HI)
--   mtlo  rs       LO = rs    (move to LO)
--
-- PRIORIDADE DAS ESCRITAS
--
-- mult/multu escrevem os dois registradores de uma vez; mthi/mtlo
-- escrevem um so. Como nenhuma instrucao faz as duas coisas, os
-- enables sao mutuamente exclusivos por construcao do decoder. Ainda
-- assim a multiplicacao tem prioridade no codigo, para o
-- comportamento ser definido caso alguem crie essa combinacao.
--
-- COM SINAL x SEM SINAL
--
-- A diferenca entre mult e multu nao e so interpretar o resultado: os
-- 32 bits ALTOS mudam de verdade. Por exemplo, com
-- rs = rt = 0xFFFFFFFF:
--
--   multu : 0xFFFFFFFF * 0xFFFFFFFF = 0xFFFFFFFE00000001
--           HI = 0xFFFFFFFE   LO = 0x00000001
--   mult  : (-1) * (-1) = 1
--           HI = 0x00000000   LO = 0x00000001
--
-- LO coincide (os 32 bits baixos sao os mesmos nas duas convencoes),
-- mas HI nao. Por isso ha dois caminhos de multiplicacao distintos.
--
-- CUSTO NA FPGA
--
-- A multiplicacao usa o operador '*' do numeric_std, que o Quartus
-- mapeia para os blocos DSP do Cyclone V. Descrever um multiplicador
-- de 32x32 estruturalmente custaria muita logica e nao acrescentaria
-- nada conceitual -- a parte estrutural do trabalho e o somador da
-- ULA. O numero de DSPs usados esta no README.
--
-- A multiplicacao acontece em UM ciclo, mantendo o processador
-- single-cycle. Isso pesa no caminho critico, e esta anotado na
-- analise de timing do README.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity mips_hilo is
  port (
    clk      : in  std_logic;
    reset    : in  std_logic;

    -- operandos da multiplicacao
    a        : in  std_logic_vector(31 downto 0);   -- rs
    b        : in  std_logic_vector(31 downto 0);   -- rt

    mult_en  : in  std_logic;                       -- executa mult/multu
    mult_signed : in std_logic;                     -- '1' = mult, '0' = multu

    -- escrita direta (mthi / mtlo)
    hi_we    : in  std_logic;
    lo_we    : in  std_logic;
    wdata    : in  std_logic_vector(31 downto 0);   -- rs, para mthi/mtlo

    -- leitura (mfhi / mflo)
    hi_out   : out std_logic_vector(31 downto 0);
    lo_out   : out std_logic_vector(31 downto 0)
  );
end entity mips_hilo;

-------------------------------------------------

architecture RTL of mips_hilo is

  signal hi_reg : std_logic_vector(31 downto 0) := (others => '0');
  signal lo_reg : std_logic_vector(31 downto 0) := (others => '0');

  signal prod_signed   : signed(63 downto 0);
  signal prod_unsigned : unsigned(63 downto 0);
  signal prod          : std_logic_vector(63 downto 0);

begin

  -- os dois produtos sao calculados e o mult_signed escolhe qual vale.
  -- Vale lembrar que so a metade ALTA difere entre eles.
  prod_signed   <= signed(a) * signed(b);
  prod_unsigned <= unsigned(a) * unsigned(b);

  prod <= std_logic_vector(prod_signed) when mult_signed = '1' else
          std_logic_vector(prod_unsigned);

  process (clk, reset)
  begin
    if (reset = '1') then
      hi_reg <= (others => '0');
      lo_reg <= (others => '0');

    elsif (rising_edge(clk)) then
      if (mult_en = '1') then
        -- mult/multu escrevem os dois de uma vez
        hi_reg <= prod(63 downto 32);
        lo_reg <= prod(31 downto 0);
      else
        -- mthi e mtlo escrevem um so
        if (hi_we = '1') then
          hi_reg <= wdata;
        end if;
        if (lo_we = '1') then
          lo_reg <= wdata;
        end if;
      end if;
    end if;
  end process;

  hi_out <= hi_reg;
  lo_out <= lo_reg;

end architecture RTL;
