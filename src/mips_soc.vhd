-------------------------------------------------
-- SoC do MIPS: core + memorias + periferico (conceito A)
--
-- Junta tudo o que roda na FPGA:
--
--   mips_cpu   -> o processador
--   mips_rom   -> memoria de instrucoes
--   mips_ram   -> memoria de dados
--   mips_uart  -> periferico memory-mapped
--
-- e o DECODIFICADOR DE ENDERECOS, que decide, a cada acesso do
-- barramento de dados, se ele vai para a RAM ou para o periferico.
--
-- =====================================================================
-- MAPA DE MEMORIA
-- =====================================================================
--
--   Faixa                      Dispositivo   Tamanho
--   -------------------------  ------------  -------
--   0x0000_0000 - 0x0000_0FFF  RAM           4 KB (1024 palavras)
--   0x1000_0000 - 0x1000_000F  UART          3 registradores
--
--   Registradores da UART:
--     0x1000_0000  DATA     R/W  byte recebido / byte a enviar
--     0x1000_0004  STATUS   R    bit0 TX_READY, bit1 RX_VALID,
--                                bit2 RX_OVERRUN
--     0x1000_0008  CONTROL  W    bit0 = 1 limpa o overrun
--
--   A memoria de INSTRUCOES e um espaco separado (arquitetura
--   Harvard): a ROM responde a i_addr, nunca a d_addr. Programas nao
--   conseguem ler a propria ROM com lw.
--
-- =====================================================================
-- COMO O DECODIFICADOR FUNCIONA
-- =====================================================================
--
-- A selecao usa um unico bit do endereco, d_addr(28):
--
--   d_addr(28) = '0'  -> RAM
--   d_addr(28) = '1'  -> UART
--
-- Escolher um bit alto (e nao uma comparacao de faixa completa) deixa
-- o decodificador com custo praticamente zero em logica e fora do
-- caminho critico. A contrapartida e que as faixas sao "espelhadas":
-- 0x1000_0004 e 0x1800_0004 batem no mesmo registrador. Isso e
-- aceitavel e comum em sistemas pequenos; o mapa acima define os
-- enderecos canonicos, que sao os que os programas usam.
--
-- O endereco que chega na UART e d_addr(3 downto 0), ou seja, apenas o
-- offset do registrador dentro do periferico.
--
-- =====================================================================
-- LEITURA
-- =====================================================================
--
-- O mux de leitura escolhe a fonte de d_rdata pelo MESMO bit, de forma
-- puramente COMBINACIONAL.
--
-- Uma versao anterior registrava essa selecao na borda de descida, com
-- a ideia de "congelar" a fonte enquanto a RAM entregava o dado. Era
-- desnecessario e custava caro: num processador single-cycle o
-- endereco fica estavel desde que a ULA assenta ate o fim do ciclo,
-- entao nao ha o que congelar. E, por ser capturado na borda de
-- DESCIDA, aquele registrador tinha apenas MEIO ciclo de orcamento --
-- virou o pior caminho do projeto:
--
--   de     PC_REGISTER|pc_int[5]
--   para   sel_uart_reg
--   atraso 16,989 ns em 14 niveis de logica, slack -3,571 ns
--
-- Sem ele, esse mesmo caminho passa a ter o ciclo inteiro.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity mips_soc is
  generic (
    CLKS_PER_BIT : natural := 434     -- 50 MHz / 115200 bps
  );
  port (
    clk   : in  std_logic;
    reset : in  std_logic;

    -- pinos seriais
    uart_rx_pin : in  std_logic;
    uart_tx_pin : out std_logic;

    -- observabilidade (LEDs, HEX, depuracao e testes)
    except     : out std_logic;
    pc_debug   : out std_logic_vector(31 downto 0);
    inst_debug : out std_logic_vector(31 downto 0)
  );
end entity mips_soc;

-------------------------------------------------

architecture estrutural of mips_soc is

  component mips_cpu is
    port (
      clk     : in  std_logic;
      reset   : in  std_logic;
      i_addr  : out std_logic_vector(31 downto 0);
      i_data  : in  std_logic_vector(31 downto 0);
      d_addr  : out std_logic_vector(31 downto 0);
      d_wdata : out std_logic_vector(31 downto 0);
      d_rdata : in  std_logic_vector(31 downto 0);
      d_we    : out std_logic_vector(3 downto 0);
      d_re    : out std_logic;
      except  : out std_logic
    );
  end component;

  component mips_rom is
    generic (dataWidth : natural := 32; addrWidth : natural := 10);
    port (
      addr : in  std_logic_vector(addrWidth-1 downto 0);
      data : out std_logic_vector(dataWidth-1 downto 0)
    );
  end component;

  component mips_ram is
    generic (
      dataWidth       : natural := 32;
      addrWidth       : natural := 32;
      memoryAddrWidth : natural := 10
    );
    port (
      clk      : in  std_logic;
      addr     : in  std_logic_vector(addrWidth-1 downto 0);
      data_in  : in  std_logic_vector(dataWidth-1 downto 0);
      data_out : out std_logic_vector(dataWidth-1 downto 0);
      we       : in  std_logic_vector(3 downto 0);
      reset    : in  std_logic
    );
  end component;

  component mips_uart is
    generic (CLKS_PER_BIT : natural);
    port (
      clk         : in  std_logic;
      reset       : in  std_logic;
      sel         : in  std_logic;
      addr        : in  std_logic_vector(3 downto 0);
      data_in     : in  std_logic_vector(31 downto 0);
      data_out    : out std_logic_vector(31 downto 0);
      we          : in  std_logic;
      re          : in  std_logic;
      uart_rx_pin : in  std_logic;
      uart_tx_pin : out std_logic
    );
  end component;

  -- bit do endereco que separa RAM de periferico
  constant BIT_PERIF : natural := 28;

  -- barramento de instrucao
  signal i_addr : std_logic_vector(31 downto 0);
  signal i_data : std_logic_vector(31 downto 0);

  -- barramento de dados
  signal d_addr  : std_logic_vector(31 downto 0);
  signal d_wdata : std_logic_vector(31 downto 0);
  signal d_rdata : std_logic_vector(31 downto 0);
  signal d_we    : std_logic_vector(3 downto 0);
  signal d_re    : std_logic;

  -- selecao
  signal sel_uart : std_logic;
  signal sel_ram  : std_logic;

  -- enables por dispositivo
  signal ram_we  : std_logic_vector(3 downto 0);
  signal uart_we : std_logic;

  -- dados lidos
  signal ram_rdata  : std_logic_vector(31 downto 0);
  signal uart_rdata : std_logic_vector(31 downto 0);

begin

  -----------------------------------------------
  -- core
  -----------------------------------------------

  CPU : mips_cpu
    port map (
      clk     => clk,
      reset   => reset,
      i_addr  => i_addr,
      i_data  => i_data,
      d_addr  => d_addr,
      d_wdata => d_wdata,
      d_rdata => d_rdata,
      d_we    => d_we,
      d_re    => d_re,
      except  => except
    );

  -----------------------------------------------
  -- memoria de instrucoes (espaco separado)
  -----------------------------------------------

  INSTRUCTION_MEMORY : mips_rom
    generic map (dataWidth => 32, addrWidth => 10)
    port map (
      addr => i_addr(11 downto 2),
      data => i_data
    );

  -----------------------------------------------
  -- decodificador de enderecos
  -----------------------------------------------

  sel_uart <= d_addr(BIT_PERIF);
  sel_ram  <= not d_addr(BIT_PERIF);

  -- um acesso so chega ao dispositivo selecionado
  ram_we  <= d_we when sel_ram = '1' else "0000";
  uart_we <= '1'  when sel_uart = '1' and d_we /= "0000" else '0';

  -----------------------------------------------
  -- memoria de dados
  -----------------------------------------------

  DATA_MEMORY : mips_ram
    generic map (dataWidth => 32, addrWidth => 32, memoryAddrWidth => 10)
    port map (
      clk      => clk,
      addr     => d_addr,
      data_in  => d_wdata,
      data_out => ram_rdata,
      we       => ram_we,
      reset    => reset
    );

  -----------------------------------------------
  -- periferico UART
  -----------------------------------------------

  SERIAL : mips_uart
    generic map (CLKS_PER_BIT => CLKS_PER_BIT)
    port map (
      clk         => clk,
      reset       => reset,
      sel         => sel_uart,
      addr        => d_addr(3 downto 0),
      data_in     => d_wdata,
      data_out    => uart_rdata,
      we          => uart_we,
      re          => d_re,
      uart_rx_pin => uart_rx_pin,
      uart_tx_pin => uart_tx_pin
    );

  -----------------------------------------------
  -- mux de leitura
  -----------------------------------------------

  -- Combinacional: o endereco e estavel durante todo o ciclo (ver o
  -- cabecalho). A RAM entrega ram_rdata na borda de descida e a UART
  -- entrega uart_rdata combinacionalmente; os dois estao validos na
  -- segunda metade do ciclo, a tempo da borda de subida que escreve no
  -- banco de registradores.
  d_rdata <= uart_rdata when sel_uart = '1' else ram_rdata;

  -----------------------------------------------
  -- depuracao
  -----------------------------------------------

  pc_debug   <= i_addr;
  inst_debug <= i_data;

end architecture estrutural;
