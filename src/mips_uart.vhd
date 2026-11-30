-------------------------------------------------
-- Periferico UART memory-mapped (conceito A)
--
-- Envolve uart_tx e uart_rx e expoe tres registradores no barramento
-- de dados do processador. O MIPS conversa com a serial usando apenas
-- lw e sw -- nao ha instrucao especial de I/O.
--
-- MAPA DE REGISTRADORES (offsets dentro da faixa do periferico)
--
--   +0x00  DATA
--          escrita : envia o byte em data_in(7 downto 0)
--                    (so tem efeito se TX_READY estiver em '1')
--          leitura : devolve o ultimo byte recebido e CONSOME o dado,
--                    baixando RX_VALID
--
--   +0x04  STATUS  (somente leitura)
--          bit 0 : TX_READY  '1' = o transmissor esta livre
--          bit 1 : RX_VALID  '1' = ha um byte recebido para ler
--          bit 2 : RX_OVERRUN '1' = um byte chegou antes do anterior
--                              ser lido e foi perdido
--          demais bits : zero
--
--   +0x08  CONTROL (somente escrita)
--          bit 0 : escrever '1' limpa o flag de overrun
--
-- COMO O PROGRAMA MIPS USA
--
--   envia_byte:
--       lw   $t1, 4($t0)        # STATUS
--       andi $t1, $t1, 1        # TX_READY
--       beq  $t1, $zero, envia_byte
--       sw   $a0, 0($t0)        # DATA
--
-- O laco de espera e o que torna este periferico um protocolo de
-- verdade: o processador precisa SINCRONIZAR com um bloco que tem
-- tempo proprio (um byte a 115200 bps leva ~87 us, ou seja, milhares
-- de ciclos de clock).
--
-- LEITURA COM EFEITO COLATERAL
--
-- Ler DATA consome o byte. Isso e proposital e e como UARTs reais
-- funcionam, mas significa que a leitura NAO e idempotente: o
-- programa deve guardar o valor num registrador em vez de reler.
--
-- OVERRUN
--
-- Se um segundo byte chegar antes de o primeiro ser lido, o primeiro
-- e mantido e o novo e descartado, com RX_OVERRUN indicando a perda.
-- Descartar o novo (em vez de sobrescrever) preserva a ordem dos
-- dados ja aceitos.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity mips_uart is
  generic (
    CLKS_PER_BIT : natural := 434     -- 50 MHz / 115200 bps
  );
  port (
    clk      : in  std_logic;
    reset    : in  std_logic;

    -- barramento (ja selecionado pelo decodificador de enderecos)
    sel      : in  std_logic;                      -- '1' = e comigo
    addr     : in  std_logic_vector(3 downto 0);   -- offset do registrador
    data_in  : in  std_logic_vector(31 downto 0);
    data_out : out std_logic_vector(31 downto 0);
    we       : in  std_logic;                      -- escrita neste ciclo
    re       : in  std_logic;                      -- leitura neste ciclo

    -- pinos seriais
    uart_rx_pin : in  std_logic;
    uart_tx_pin : out std_logic
  );
end entity mips_uart;

-------------------------------------------------

architecture RTL of mips_uart is

  component uart_tx is
    generic (CLKS_PER_BIT : natural);
    port (
      clk      : in  std_logic;
      reset    : in  std_logic;
      tx_start : in  std_logic;
      tx_data  : in  std_logic_vector(7 downto 0);
      tx_ready : out std_logic;
      tx       : out std_logic
    );
  end component;

  component uart_rx is
    generic (CLKS_PER_BIT : natural);
    port (
      clk      : in  std_logic;
      reset    : in  std_logic;
      rx       : in  std_logic;
      rx_data  : out std_logic_vector(7 downto 0);
      rx_valid : out std_logic
    );
  end component;

  -- offsets dos registradores (endereco de byte, ja mascarado)
  constant REG_DATA   : std_logic_vector(3 downto 0) := x"0";
  constant REG_STATUS : std_logic_vector(3 downto 0) := x"4";
  constant REG_CTRL   : std_logic_vector(3 downto 0) := x"8";

  -- transmissor
  signal tx_start : std_logic;
  signal tx_ready : std_logic;

  -- receptor
  signal rx_byte  : std_logic_vector(7 downto 0);
  signal rx_pulse : std_logic;

  -- buffer de recepcao visivel ao processador
  signal rx_buffer  : std_logic_vector(7 downto 0) := (others => '0');
  signal rx_full    : std_logic := '0';
  signal rx_overrun : std_logic := '0';

  -- decodificacao de acesso
  signal acesso_data   : std_logic;
  signal acesso_status : std_logic;
  signal acesso_ctrl   : std_logic;

begin

  acesso_data   <= '1' when sel = '1' and addr = REG_DATA   else '0';
  acesso_status <= '1' when sel = '1' and addr = REG_STATUS else '0';
  acesso_ctrl   <= '1' when sel = '1' and addr = REG_CTRL   else '0';

  -----------------------------------------------
  -- transmissor
  -----------------------------------------------

  -- escrever em DATA dispara o envio. O pulso dura exatamente o ciclo
  -- da escrita, que e o que o uart_tx espera.
  tx_start <= acesso_data and we;

  TRANSMISSOR : uart_tx
    generic map (CLKS_PER_BIT => CLKS_PER_BIT)
    port map (
      clk      => clk,
      reset    => reset,
      tx_start => tx_start,
      tx_data  => data_in(7 downto 0),
      tx_ready => tx_ready,
      tx       => uart_tx_pin
    );

  -----------------------------------------------
  -- receptor
  -----------------------------------------------

  RECEPTOR : uart_rx
    generic map (CLKS_PER_BIT => CLKS_PER_BIT)
    port map (
      clk      => clk,
      reset    => reset,
      rx       => uart_rx_pin,
      rx_data  => rx_byte,
      rx_valid => rx_pulse
    );

  -- buffer de um byte, com flag de cheio e deteccao de overrun
  process (clk, reset)
  begin
    if (reset = '1') then
      rx_buffer  <= (others => '0');
      rx_full    <= '0';
      rx_overrun <= '0';

    elsif (rising_edge(clk)) then

      -- chegada de um byte novo
      if (rx_pulse = '1') then
        if (rx_full = '1') then
          -- o anterior ainda nao foi lido: mantem o antigo (preserva a
          -- ordem) e sinaliza a perda do novo
          rx_overrun <= '1';
        else
          rx_buffer <= rx_byte;
          rx_full   <= '1';
        end if;

      -- leitura de DATA consome o byte
      elsif (acesso_data = '1' and re = '1') then
        rx_full <= '0';
      end if;

      -- escrever 1 no bit 0 de CONTROL limpa o overrun
      if (acesso_ctrl = '1' and we = '1' and data_in(0) = '1') then
        rx_overrun <= '0';
      end if;

    end if;
  end process;

  -----------------------------------------------
  -- leitura
  -----------------------------------------------

  data_out <= (31 downto 8 => '0') & rx_buffer   when acesso_data = '1' else
              (31 downto 3 => '0') & rx_overrun & rx_full & tx_ready
                                                 when acesso_status = '1' else
              (others => '0');

end architecture RTL;
