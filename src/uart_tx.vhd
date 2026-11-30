-------------------------------------------------
-- Transmissor UART (conceito A)
--
-- Serializa um byte no formato 8N1:
--
--   repouso : linha em '1'
--   start   : um bit em '0'
--   dados   : 8 bits, do MENOS significativo para o mais
--   stop    : um bit em '1'
--
-- Cada bit dura CLKS_PER_BIT ciclos de clk. Com clk de 50 MHz e
-- 115200 bps, CLKS_PER_BIT = 50_000_000 / 115200 = 434 (erro de
-- 0,16%, bem dentro da tolerancia de ~2% de um UART 8N1).
--
-- PROTOCOLO COM O PROCESSADOR
--
--   tx_ready = '1'  o transmissor esta livre
--   tx_start = '1'  por um ciclo, com tx_data valido, inicia o envio
--
-- Enquanto transmite, tx_ready fica em '0'. O programa MIPS espera
-- esse bit antes de escrever o proximo byte -- e por isso que o
-- periferico e SEQUENCIAL de verdade, e nao apenas um registrador:
-- o processador precisa sincronizar com ele.
--
-- MAQUINA DE ESTADOS
--
--   IDLE  -> espera tx_start
--   START -> envia o bit de start (CLKS_PER_BIT ciclos)
--   DATA  -> envia os 8 bits de dados
--   STOP  -> envia o bit de stop e volta para IDLE
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity uart_tx is
  generic (
    CLKS_PER_BIT : natural := 434
  );
  port (
    clk      : in  std_logic;
    reset    : in  std_logic;

    tx_start : in  std_logic;                      -- pulso de 1 ciclo
    tx_data  : in  std_logic_vector(7 downto 0);
    tx_ready : out std_logic;                      -- '1' = livre

    tx       : out std_logic                       -- pino serial
  );
end entity uart_tx;

-------------------------------------------------

architecture RTL of uart_tx is

  type estado_t is (IDLE, START, DATA, STOP);
  signal estado : estado_t := IDLE;

  signal contador : natural range 0 to CLKS_PER_BIT - 1 := 0;
  signal bit_idx  : natural range 0 to 7 := 0;
  signal shreg    : std_logic_vector(7 downto 0) := (others => '0');
  signal tx_int   : std_logic := '1';   -- repouso em '1'

begin

  process (clk, reset)
  begin
    if (reset = '1') then
      estado   <= IDLE;
      contador <= 0;
      bit_idx  <= 0;
      shreg    <= (others => '0');
      tx_int   <= '1';

    elsif (rising_edge(clk)) then
      case estado is

        when IDLE =>
          tx_int   <= '1';
          contador <= 0;
          bit_idx  <= 0;
          if (tx_start = '1') then
            shreg  <= tx_data;   -- guarda o byte: tx_data pode mudar depois
            estado <= START;
          end if;

        when START =>
          tx_int <= '0';
          if (contador = CLKS_PER_BIT - 1) then
            contador <= 0;
            estado   <= DATA;
          else
            contador <= contador + 1;
          end if;

        when DATA =>
          -- bit menos significativo primeiro
          tx_int <= shreg(bit_idx);
          if (contador = CLKS_PER_BIT - 1) then
            contador <= 0;
            if (bit_idx = 7) then
              bit_idx <= 0;
              estado  <= STOP;
            else
              bit_idx <= bit_idx + 1;
            end if;
          else
            contador <= contador + 1;
          end if;

        when STOP =>
          tx_int <= '1';
          if (contador = CLKS_PER_BIT - 1) then
            contador <= 0;
            estado   <= IDLE;
          else
            contador <= contador + 1;
          end if;

      end case;
    end if;
  end process;

  tx       <= tx_int;
  tx_ready <= '1' when estado = IDLE else '0';

end architecture RTL;
