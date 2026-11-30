-------------------------------------------------
-- Displays de 7 segmentos mapeados em memoria
--
--   Base 0x1600_0000
--     +0x0  VALUE  RW  24 bits mostrados como 6 digitos hexadecimais
--                      nos HEX5..HEX0
--
-- O periferico e so um registrador de 24 bits: a conversao de 4 bits
-- para o padrao de segmentos fica no top_de0cv, que e quem conhece os
-- pinos e a polaridade dos displays da placa (ativos em baixo).
--
-- =====================================================================
-- POR QUE A PONTUACAO E CONVERTIDA PARA DECIMAL NO SOFTWARE
-- =====================================================================
--
-- Os displays mostram os nibbles diretamente, ou seja, hexadecimal. Uma
-- pontuacao de 12 pontos apareceria como "0C", o que e confuso para
-- quem esta jogando.
--
-- A conversao para decimal e feita no PROGRAMA, mantendo a pontuacao em
-- BCD: cada nibble guarda um digito de 0 a 9, e somar um ponto e
-- incrementar o nibble baixo, com propagacao quando passa de 9. Sao
-- poucas instrucoes (snake.asm, rotina bcd_inc) e evitam colocar no
-- hardware um conversor binario-para-decimal, que exigiria o algoritmo
-- de double-dabble -- bem mais logica do que a tarefa merece, e nenhum
-- conceito novo.
--
-- Essa divisao de trabalho e deliberada e vale para o projeto todo: o
-- hardware oferece o mecanismo (um registrador visivel), o software
-- decide a politica (como formatar o numero).
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity periph_hex is
  port (
    clk   : in  std_logic;
    reset : in  std_logic;

    -- lado do processador
    sel      : in  std_logic;
    data_in  : in  std_logic_vector(31 downto 0);
    data_out : out std_logic_vector(31 downto 0);
    we       : in  std_logic;

    -- para os displays, no top_de0cv
    value : out std_logic_vector(23 downto 0)
  );
end entity periph_hex;

-------------------------------------------------

architecture rtl of periph_hex is

  signal reg : std_logic_vector(23 downto 0) := (others => '0');

begin

  process (clk, reset)
  begin
    if reset = '1' then
      reg <= (others => '0');
    elsif rising_edge(clk) then
      if sel = '1' and we = '1' then
        reg <= data_in(23 downto 0);
      end if;
    end if;
  end process;

  value <= reg;

  -- legivel de volta, para o programa poder usar o proprio registrador
  -- como "a pontuacao" e nao precisar manter uma copia na RAM
  process (sel, reg)
  begin
    data_out <= (others => '0');
    if sel = '1' then
      data_out(23 downto 0) <= reg;
    end if;
  end process;

end architecture rtl;
