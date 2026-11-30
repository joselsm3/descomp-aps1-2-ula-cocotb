-------------------------------------------------
-- Gerador pseudoaleatorio de 32 bits (LFSR), mapeado em memoria
--
-- O jogo usa este periferico para sortear a posicao da comida.
--
--   Base 0x1500_0000
--     +0x0  VALUE  R  valor atual; LER AVANCA o gerador
--                  W  carrega uma semente
--
-- =====================================================================
-- O QUE E UM LFSR
-- =====================================================================
--
-- Linear Feedback Shift Register: um registrador de deslocamento em que
-- o bit que entra e o XOR de algumas posicoes escolhidas (os "taps").
-- Com os taps certos, os 32 bits passam por TODOS os 2^32 - 1 valores
-- diferentes de zero antes de repetir -- um periodo de 4,29 bilhoes de
-- leituras.
--
-- Os taps usados aqui sao 32, 22, 2, 1, que e o polinomio
--
--     x^32 + x^22 + x^2 + x + 1
--
-- um dos polinomios primitivos tabelados para 32 bits. "Primitivo" e
-- exatamente a propriedade que garante o periodo maximo; um conjunto de
-- taps escolhido a esmo normalmente da varios ciclos curtos, e o
-- gerador fica preso num deles.
--
-- Custa quatro XORs e 32 flip-flops. Um gerador congruencial linear
-- (semente * 1103515245 + 12345, que e o que o genius.asm faz em
-- software) precisaria de um multiplicador de 32 bits.
--
-- =====================================================================
-- O ESTADO ZERO E ABSORVENTE
-- =====================================================================
--
-- Se os 32 bits forem zero, o XOR da realimentacao tambem da zero: o
-- registrador fica preso em zero para sempre. Por isso:
--
--   - o valor inicial e 0x0000_0001, nao zero;
--   - escrever zero como semente carrega 0x0000_0001.
--
-- Um LFSR que travou em zero e o bug classico desse circuito, e o
-- sintoma e a comida nascendo sempre no mesmo lugar.
--
-- =====================================================================
-- POR QUE LER AVANCA
-- =====================================================================
--
-- Duas leituras seguidas tem que dar valores diferentes, senao o
-- programa precisaria de um registrador de "avance agora" e de dois
-- acessos por sorteio. Avancando na leitura, sortear um numero e UM
-- lw.
--
-- O dado entregue e o valor ANTES do avanco: o processador le o estado
-- atual e o registrador ja se prepara para a proxima leitura.
--
-- =====================================================================
-- E O VIES DO RESTO DA DIVISAO
-- =====================================================================
--
-- O Snake precisa de coordenadas em 0..39 e 0..29, e nao tem divisor em
-- hardware. O programa usa os bits baixos com mascara (and) e descarta
-- o que ficar fora da faixa, sorteando de novo -- o metodo da
-- rejeicao. Mascarar e "dobrar" (x mod 40 via subtracoes) daria vies
-- para as posicoes baixas; rejeitar mantem a distribuicao uniforme, ao
-- custo de algumas tentativas extras.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity periph_lfsr is
  port (
    clk   : in  std_logic;
    reset : in  std_logic;

    -- lado do processador
    sel      : in  std_logic;
    data_in  : in  std_logic_vector(31 downto 0);
    data_out : out std_logic_vector(31 downto 0);
    we       : in  std_logic;
    re       : in  std_logic
  );
end entity periph_lfsr;

-------------------------------------------------

architecture rtl of periph_lfsr is

  constant SEMENTE_INICIAL : std_logic_vector(31 downto 0) := x"00000001";

  signal estado : std_logic_vector(31 downto 0) := SEMENTE_INICIAL;

  signal realimenta : std_logic;

begin

  -- taps 32, 22, 2, 1  ->  indices 31, 21, 1, 0
  realimenta <= estado(31) xor estado(21) xor estado(1) xor estado(0);

  process (clk, reset)
  begin
    if reset = '1' then
      estado <= SEMENTE_INICIAL;

    elsif rising_edge(clk) then

      if sel = '1' and we = '1' then
        -- semente nova; zero e proibido (estado absorvente)
        if data_in = x"00000000" then
          estado <= SEMENTE_INICIAL;
        else
          estado <= data_in;
        end if;

      elsif sel = '1' and re = '1' then
        -- a leitura avanca o gerador
        estado <= estado(30 downto 0) & realimenta;
      end if;

    end if;
  end process;

  -- entrega o estado ATUAL; o avanco acima vale para a proxima leitura
  data_out <= estado;

end architecture rtl;
