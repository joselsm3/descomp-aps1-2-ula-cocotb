-------------------------------------------------
-- Deslocador (barrel shifter) de 32 bits da ULA
--
-- Implementa sll, srl e sra em cinco estagios: o estagio i desloca
-- 2**i posicoes se o bit i da quantidade estiver ligado. Cinco estagios
-- cobrem qualquer deslocamento de 0 a 31.
--
-- Essa estrutura e a mesma ideia da ula_32bits: uma cadeia de blocos
-- simples e regulares, descrita com for..generate, em vez de um
-- operador unico.
--
--   mode = "00" -> sll (logico a esquerda)
--   mode = "01" -> srl (logico a direita, entra zero)
--   mode = "10" -> sra (aritmetico a direita, replica o bit de sinal)
--   mode = "11" -> nao usado (tratado como sra)
--
-- amount sao os 5 bits menos significativos da quantidade; e
-- responsabilidade de quem instancia escolher a origem (campo shamt
-- para sll/srl/sra, ou rs(4 downto 0) para sllv/srlv/srav).
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity ula_shifter is
  port (
    data_in  : in  std_logic_vector(31 downto 0);
    amount   : in  std_logic_vector(4 downto 0);
    mode     : in  std_logic_vector(1 downto 0);
    data_out : out std_logic_vector(31 downto 0)
  );
end entity ula_shifter;

-------------------------------------------------

architecture RTL of ula_shifter is

  -- stage(i) e o valor ja deslocado pelos i primeiros estagios
  type stage_array is array (0 to 5) of std_logic_vector(31 downto 0);
  signal stage : stage_array;

  -- bit que entra pela direita nos deslocamentos a direita:
  -- zero no srl, copia do sinal no sra
  signal fill : std_logic;

begin

  fill <= data_in(31) when mode = "10" or mode = "11" else '0';

  stage(0) <= data_in;

  -- cinco estagios: 1, 2, 4, 8 e 16 posicoes
  GEN_STAGES : for i in 0 to 4 generate
    constant N : natural := 2 ** i;
  begin

    stage(i + 1) <=
      -- sem deslocamento neste estagio
      stage(i) when amount(i) = '0' else

      -- esquerda: entram zeros pela direita
      stage(i)(31 - N downto 0) & (N - 1 downto 0 => '0')
        when mode = "00" else

      -- direita: entra fill pela esquerda (zero no srl, sinal no sra)
      (N - 1 downto 0 => fill) & stage(i)(31 downto N);

  end generate GEN_STAGES;

  data_out <= stage(5);

end architecture RTL;
