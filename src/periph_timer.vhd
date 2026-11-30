-------------------------------------------------
-- Timer programavel, mapeado em memoria
--
-- Conta ciclos de clock e levanta uma flag quando completa o periodo
-- programado. E o que permite ao jogo ter uma velocidade definida em
-- TEMPO, e nao em "quantas instrucoes o processador conseguiu
-- executar".
--
--   Base 0x1400_0000
--     +0x0  PERIOD   RW  periodo em ciclos de clock.
--                        ZERO desliga o timer.
--     +0x4  STATUS   R   bit0 = EXPIRED (flag pegajosa)
--     +0x8  CONTROL  W   bit0 = 1 limpa a flag
--     +0xC  COUNT    R   valor atual do contador
--
-- =====================================================================
-- COMO O PROGRAMA USA
-- =====================================================================
--
--     li   $t0, 5000000       # 0,2 s a 25 MHz
--     sw   $t0, PERIOD($gp)
--
--   espera:
--     lw   $t0, STATUS($gp)
--     andi $t0, $t0, 1
--     beq  $t0, $zero, espera
--     li   $t0, 1
--     sw   $t0, CONTROL($gp)  # limpa e espera o proximo
--
-- A flag e PEGAJOSA pelo mesmo motivo da flag de quadro do VGA: se
-- fosse um pulso de um ciclo, o programa teria 40 ns para ve-la e
-- perderia praticamente todos os estouros. Sendo pegajosa, o estouro
-- fica guardado ate ser reconhecido.
--
-- E, como no VGA, quando o estouro e o clear caem no MESMO ciclo o SET
-- VENCE: perder uma marcacao de tempo silenciosamente e pior que
-- repetir um reconhecimento.
--
-- =====================================================================
-- POR QUE DOIS TEMPORIZADORES NO PROJETO
-- =====================================================================
--
-- O VGA ja da uma base de tempo (a flag de quadro, 59,5 Hz). Mas ela e
-- FIXA: para a cobra andar a 8 passos por segundo o programa teria que
-- contar quadros em software, e a velocidade so poderia mudar em
-- degraus de um quadro.
--
-- Com o timer o periodo e um numero que o programa escreve, entao a
-- velocidade do jogo e um parametro -- e e assim que o Snake acelera
-- conforme a cobra cresce. Os dois se complementam: o timer define
-- QUANDO o jogo avanca um passo, a flag de quadro define QUANDO e
-- seguro desenhar.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity periph_timer is
  port (
    clk   : in  std_logic;
    reset : in  std_logic;

    -- lado do processador
    sel      : in  std_logic;
    addr     : in  std_logic_vector(3 downto 0);
    data_in  : in  std_logic_vector(31 downto 0);
    data_out : out std_logic_vector(31 downto 0);
    we       : in  std_logic
  );
end entity periph_timer;

-------------------------------------------------

architecture rtl of periph_timer is

  constant REG_PERIOD  : std_logic_vector(3 downto 0) := x"0";
  constant REG_STATUS  : std_logic_vector(3 downto 0) := x"4";
  constant REG_CONTROL : std_logic_vector(3 downto 0) := x"8";
  constant REG_COUNT   : std_logic_vector(3 downto 0) := x"C";

  signal periodo : unsigned(31 downto 0) := (others => '0');
  signal cont    : unsigned(31 downto 0) := (others => '0');
  signal expired : std_logic := '0';

begin

  -----------------------------------------------
  -- contagem e registradores
  -----------------------------------------------

  process (clk, reset)
    variable estourou : boolean;
  begin
    if reset = '1' then
      periodo <= (others => '0');
      cont    <= (others => '0');
      expired <= '0';

    elsif rising_edge(clk) then

      estourou := false;

      -----------------------------------------
      -- contador
      -----------------------------------------

      if periodo = 0 then
        -- timer desligado: o contador fica parado em zero, para o
        -- programa nao ler um valor que nao significa nada
        cont <= (others => '0');
      elsif cont >= periodo - 1 then
        cont     <= (others => '0');
        estourou := true;
      else
        cont <= cont + 1;
      end if;

      -----------------------------------------
      -- escrita do processador
      -----------------------------------------

      if sel = '1' and we = '1' and addr = REG_PERIOD then
        periodo <= unsigned(data_in);
        -- Reprogramar o periodo reinicia a contagem. Sem isso, baixar o
        -- periodo com o contador ja alem do novo valor faria o timer
        -- estourar imediatamente e so voltar ao normal depois de uma
        -- volta completa de 32 bits (171 segundos a 25 MHz).
        cont    <= (others => '0');
      end if;

      -----------------------------------------
      -- flag: o SET vence o CLEAR (ver o cabecalho)
      -----------------------------------------

      if estourou then
        expired <= '1';
      elsif sel = '1' and we = '1' and addr = REG_CONTROL
            and data_in(0) = '1' then
        expired <= '0';
      end if;

    end if;
  end process;

  -----------------------------------------------
  -- leitura
  -----------------------------------------------

  process (addr, periodo, cont, expired)
  begin
    data_out <= (others => '0');
    case addr is
      when REG_PERIOD => data_out <= std_logic_vector(periodo);
      when REG_COUNT  => data_out <= std_logic_vector(cont);
      when REG_STATUS => data_out(0) <= expired;
      when others     => data_out <= (others => '0');
    end case;
  end process;

end architecture rtl;
