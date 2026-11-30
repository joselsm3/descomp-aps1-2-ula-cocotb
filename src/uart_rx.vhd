-------------------------------------------------
-- Receptor UART (conceito A)
--
-- Desserializa um byte no formato 8N1, o inverso do uart_tx.
--
-- AMOSTRAGEM NO MEIO DO BIT
--
-- O receptor nao tem o clock do transmissor, entao precisa se
-- sincronizar sozinho. A tecnica usada aqui e a classica:
--
--   1. espera a linha cair de '1' para '0' (inicio do start bit);
--   2. espera MEIO periodo de bit, para cair no CENTRO do start bit,
--      e confirma que ainda esta em '0' (se nao estiver, era ruido e
--      o receptor volta para IDLE);
--   3. a partir dai, amostra a cada periodo de bit -- sempre no meio
--      de cada bit, que e o ponto mais longe das bordas e portanto o
--      mais tolerante a diferenca entre os dois clocks.
--
-- SINCRONIZADOR DE ENTRADA
--
-- O pino rx vem de fora e e assincrono em relacao ao clk. Amostra-lo
-- direto causaria metaestabilidade, entao ele passa por dois flip-flops
-- em serie antes de ser usado. Isso e obrigatorio para qualquer sinal
-- externo e e um detalhe que costuma ser esquecido.
--
-- PROTOCOLO COM O PROCESSADOR
--
--   rx_valid = '1'  por um ciclo quando um byte fica pronto
--   rx_data         o byte recebido
--
-- Quem acumula esse pulso e guarda o byte ate o processador ler e o
-- mips_uart (o registrador de status com o bit de "tem dado").
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity uart_rx is
  generic (
    CLKS_PER_BIT : natural := 434
  );
  port (
    clk      : in  std_logic;
    reset    : in  std_logic;

    rx       : in  std_logic;                      -- pino serial

    rx_data  : out std_logic_vector(7 downto 0);
    rx_valid : out std_logic                       -- pulso de 1 ciclo
  );
end entity uart_rx;

-------------------------------------------------

architecture RTL of uart_rx is

  type estado_t is (IDLE, START, DATA, STOP);
  signal estado : estado_t := IDLE;

  -- sincronizador de dois estagios para o pino assincrono
  signal rx_meta : std_logic := '1';
  signal rx_sync : std_logic := '1';

  signal contador : natural range 0 to CLKS_PER_BIT - 1 := 0;
  signal bit_idx  : natural range 0 to 7 := 0;
  signal shreg    : std_logic_vector(7 downto 0) := (others => '0');

  signal data_int  : std_logic_vector(7 downto 0) := (others => '0');
  signal valid_int : std_logic := '0';

begin

  -- sincronizacao do pino externo (evita metaestabilidade)
  process (clk, reset)
  begin
    if (reset = '1') then
      rx_meta <= '1';
      rx_sync <= '1';
    elsif (rising_edge(clk)) then
      rx_meta <= rx;
      rx_sync <= rx_meta;
    end if;
  end process;

  process (clk, reset)
  begin
    if (reset = '1') then
      estado    <= IDLE;
      contador  <= 0;
      bit_idx   <= 0;
      shreg     <= (others => '0');
      data_int  <= (others => '0');
      valid_int <= '0';

    elsif (rising_edge(clk)) then
      valid_int <= '0';     -- pulso de um ciclo

      case estado is

        when IDLE =>
          contador <= 0;
          bit_idx  <= 0;
          if (rx_sync = '0') then      -- borda de descida: start bit
            estado <= START;
          end if;

        when START =>
          -- espera ate o MEIO do start bit e confirma
          if (contador = (CLKS_PER_BIT - 1) / 2) then
            if (rx_sync = '0') then
              contador <= 0;
              estado   <= DATA;
            else
              estado <= IDLE;          -- era ruido, nao um start
            end if;
          else
            contador <= contador + 1;
          end if;

        when DATA =>
          -- um periodo de bit depois do centro anterior = centro do
          -- bit atual
          if (contador = CLKS_PER_BIT - 1) then
            contador       <= 0;
            shreg(bit_idx) <= rx_sync;   -- menos significativo primeiro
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
          if (contador = CLKS_PER_BIT - 1) then
            contador  <= 0;
            data_int  <= shreg;
            valid_int <= '1';            -- byte pronto
            estado    <= IDLE;
          else
            contador <= contador + 1;
          end if;

      end case;
    end if;
  end process;

  rx_data  <= data_int;
  rx_valid <= valid_int;

end architecture RTL;
