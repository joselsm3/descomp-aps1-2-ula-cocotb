-------------------------------------------------
-- Periferico de botoes: KEY3..KEY0 mapeados em memoria
--
-- Entrega ao processador o estado dos quatro botoes da DE0-CV, ja
-- sincronizado e com debounce feito em HARDWARE.
--
--   Base 0x1300_0000
--     +0x0  BUTTONS  R  bit0 = KEY0, bit1 = KEY1,
--                       bit2 = KEY2, bit3 = KEY3
--                       '1' = pressionado
--
-- Os botoes da DE0-CV sao ATIVOS EM BAIXO (o pino vai a '0' quando o
-- botao e apertado). A inversao e feita aqui, uma vez, para o programa
-- em assembly ler a logica natural: bit em '1' significa pressionado.
--
-- =====================================================================
-- POR QUE SINCRONIZAR
-- =====================================================================
--
-- O pino do botao nao tem nenhuma relacao de fase com o clock. Usa-lo
-- direto num registrador pode viola-lo no momento da borda e deixar a
-- saida METAESTAVEL: um nivel intermediario que se resolve depois de um
-- tempo imprevisivel e que, propagando para dois registradores
-- diferentes, pode ser lido como '0' por um e '1' pelo outro.
--
-- A correcao padrao sao DOIS flip-flops em serie: o primeiro pode ficar
-- metaestavel, mas tem um ciclo inteiro para assentar antes de o
-- segundo amostra-lo. E o mesmo cuidado que uart_rx.vhd toma com o pino
-- da serial.
--
-- =====================================================================
-- POR QUE DEBOUNCE
-- =====================================================================
--
-- Um botao mecanico nao fecha o contato de uma vez: as laminas
-- "quicam" por alguns milissegundos, e o sinal oscila entre '0' e '1'
-- dezenas de vezes. A 25 MHz cada milissegundo sao 25.000 ciclos, logo
-- o processador veria o botao ser apertado e soltado muitas vezes --
-- numa unica apertada, a cobra viraria varias vezes.
--
-- O filtro usado e por ESTABILIDADE: o nivel so e aceito depois de
-- ficar inalterado por DEBOUNCE_CYCLES ciclos seguidos. Qualquer
-- oscilacao zera a contagem, entao um trem de quiques nao passa. Com
-- 250.000 ciclos (10 ms) o filtro e mais longo que o quique tipico e
-- bem mais curto que a apertada mais rapida que um dedo consegue.
--
-- O valor e um generic para a simulacao poder encurta-lo: o teste
-- cocotb verifica o COMPORTAMENTO do filtro, e com 250.000 ciclos por
-- aperto cada teste levaria um tempo absurdo.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity periph_buttons is
  generic (
    -- 10 ms a 25 MHz
    DEBOUNCE_CYCLES : natural := 250000
  );
  port (
    clk   : in  std_logic;
    reset : in  std_logic;

    -- pinos fisicos, ativos em baixo
    keys_n : in  std_logic_vector(3 downto 0);

    -- lado do processador
    sel      : in  std_logic;
    data_out : out std_logic_vector(31 downto 0);

    -- nivel estavel, para o resto do hardware (LEDs, depuracao)
    buttons : out std_logic_vector(3 downto 0)
  );
end entity periph_buttons;

-------------------------------------------------

architecture rtl of periph_buttons is

  -- os dois flip-flops de sincronizacao, ja invertidos
  signal sync0 : std_logic_vector(3 downto 0) := (others => '0');
  signal sync1 : std_logic_vector(3 downto 0) := (others => '0');

  -- nivel aceito depois do filtro
  signal estavel : std_logic_vector(3 downto 0) := (others => '0');

  -- um contador por botao
  type contadores is array (0 to 3) of natural range 0 to DEBOUNCE_CYCLES;
  signal cont : contadores := (others => 0);

begin

  -----------------------------------------------
  -- sincronizacao de dois estagios
  -----------------------------------------------

  process (clk, reset)
  begin
    if reset = '1' then
      sync0 <= (others => '0');
      sync1 <= (others => '0');
    elsif rising_edge(clk) then
      sync0 <= not keys_n;    -- inverte: ativo em baixo -> ativo em alto
      sync1 <= sync0;
    end if;
  end process;

  -----------------------------------------------
  -- debounce por estabilidade
  -----------------------------------------------

  process (clk, reset)
  begin
    if reset = '1' then
      estavel <= (others => '0');
      cont    <= (others => 0);
    elsif rising_edge(clk) then
      for i in 0 to 3 loop
        if sync1(i) = estavel(i) then
          -- entrada concorda com o nivel aceito: nada a fazer
          cont(i) <= 0;
        elsif cont(i) = DEBOUNCE_CYCLES - 1 then
          -- discordou por tempo suficiente: aceita a mudanca
          estavel(i) <= sync1(i);
          cont(i)    <= 0;
        else
          cont(i) <= cont(i) + 1;
        end if;
      end loop;
    end if;
  end process;

  -----------------------------------------------
  -- leitura pelo processador
  -----------------------------------------------

  process (sel, estavel)
  begin
    data_out <= (others => '0');
    if sel = '1' then
      data_out(3 downto 0) <= estavel;
    end if;
  end process;

  buttons <= estavel;

end architecture rtl;
