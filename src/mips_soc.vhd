-------------------------------------------------
-- SoC do MIPS: core + memorias + perifericos (conceito A)
--
-- Junta tudo o que roda na FPGA:
--
--   mips_cpu        -> o processador
--   mips_rom        -> memoria de instrucoes
--   mips_ram        -> memoria de dados
--   mips_uart       -> serial (TX + RX)
--   mips_vga        -> controlador de video 640x480, modo tile
--   periph_buttons  -> KEY3..KEY0 com debounce
--   periph_timer    -> timer programavel
--   periph_lfsr     -> gerador pseudoaleatorio
--   periph_hex      -> displays de 7 segmentos
--
-- e o DECODIFICADOR DE ENDERECOS, que decide, a cada acesso do
-- barramento de dados, para qual desses dispositivos ele vai.
--
-- =====================================================================
-- MAPA DE MEMORIA
-- =====================================================================
--
--   Faixa                      Dispositivo   Tamanho
--   -------------------------  ------------  ----------------------
--   0x0000_0000 - 0x0000_0FFF  RAM           4 KB (1024 palavras)
--   0x1000_0000 - 0x1000_000F  UART          3 registradores
--   0x1100_0000 - 0x1100_000F  VGA (regs)    2 registradores
--   0x1200_0000 - 0x1200_12BF  VGA (tiles)   1200 tiles, 1 palavra cada
--   0x1300_0000 - 0x1300_000F  BOTOES        1 registrador
--   0x1400_0000 - 0x1400_000F  TIMER         4 registradores
--   0x1500_0000 - 0x1500_000F  LFSR          1 registrador
--   0x1600_0000 - 0x1600_000F  DISPLAYS      1 registrador
--
--   Registradores da UART:
--     0x1000_0000  DATA     R/W  byte recebido / byte a enviar
--     0x1000_0004  STATUS   R    bit0 TX_READY, bit1 RX_VALID,
--                                bit2 RX_OVERRUN
--     0x1000_0008  CONTROL  W    bit0 = 1 limpa o overrun
--
--   Registradores do VGA:
--     0x1100_0000  STATUS   R    bit0 VBLANK, bit1 FRAME (pegajosa)
--     0x1100_0004  CONTROL  RW   bit0 ENABLE, bit1 limpa FRAME,
--                                bits 7..4 cor de fundo
--
--   RAM de tiles (somente escrita):
--     0x1200_0000 + 4 * (y * 40 + x)   <- codigo de cor nos bits 3..0
--
--   Botoes:
--     0x1300_0000  BUTTONS  R    bits 3..0 = KEY3..KEY0 ('1' = apertado)
--
--   Timer:
--     0x1400_0000  PERIOD   RW   periodo em ciclos (0 desliga)
--     0x1400_0004  STATUS   R    bit0 EXPIRED (pegajosa)
--     0x1400_0008  CONTROL  W    bit0 = 1 limpa EXPIRED
--     0x1400_000C  COUNT    R    contador atual
--
--   LFSR:
--     0x1500_0000  VALUE    R    valor atual; LER AVANCA o gerador
--                           W    carrega semente (zero proibido)
--
--   Displays:
--     0x1600_0000  VALUE    RW   24 bits em 6 digitos hexadecimais
--
--   A memoria de INSTRUCOES e um espaco separado (arquitetura
--   Harvard): a ROM responde a i_addr, nunca a d_addr. Programas nao
--   conseguem ler a propria ROM com lw.
--
-- =====================================================================
-- COMO O DECODIFICADOR FUNCIONA
-- =====================================================================
--
-- Sao DOIS niveis, e os dois olham apenas bits do endereco -- nenhuma
-- comparacao de faixa completa:
--
--   1. d_addr(28) separa memoria de periferico:
--
--        d_addr(28) = '0'  -> RAM
--        d_addr(28) = '1'  -> perifericos
--
--   2. entre os perifericos, d_addr(26 downto 24) escolhe qual:
--
--        0 -> UART        4 -> TIMER
--        1 -> VGA regs    5 -> LFSR
--        2 -> VGA tiles   6 -> DISPLAYS
--        3 -> BOTOES      7 -> (livre)
--
-- Decodificar por bits, e nao por faixa, deixa o decodificador com
-- custo praticamente zero em logica e fora do caminho critico -- o que
-- importa num processador que ja esta limitado pelo caminho
-- ULA -> RAM (ver README). A contrapartida e que as faixas ficam
-- ESPELHADAS: 0x1800_0004 bate no mesmo registrador que 0x1000_0004,
-- porque os bits 27 e 29..31 sao ignorados. Para um sistema deste
-- tamanho isso e aceitavel e comum; o mapa acima define os enderecos
-- canonicos, que sao os que os programas usam.
--
-- O endereco que chega em cada periferico e so d_addr(3 downto 0), o
-- offset do registrador dentro dele. A excecao e a RAM de tiles, que
-- precisa de 11 bits para enderecar 1200 posicoes e recebe
-- d_addr(12 downto 2) -- descartando os 2 bits baixos, porque cada
-- tile ocupa uma palavra.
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
    CLKS_PER_BIT    : natural := 434;     -- 50 MHz / 115200 bps
    DEBOUNCE_CYCLES : natural := 250000;  -- 10 ms a 25 MHz

    -- Geometria do VGA, repassada ao mips_vga. Os padroes sao o padrao
    -- VESA de 640x480 @ 60 Hz e sao os que valem na FPGA.
    --
    -- Estao aqui para a SIMULACAO poder encolher a tela. O teste do
    -- jogo (test_snake.py) espera a flag de quadro a cada passo, e um
    -- quadro real sao 420.000 ciclos: vinte passos levariam 8,4
    -- milhoes de ciclos. Com 80 x 54 o mesmo teste roda em segundos.
    H_VISIBLE : natural := 640;
    H_FRONT   : natural := 16;
    H_SYNC    : natural := 96;
    H_BACK    : natural := 48;
    V_VISIBLE : natural := 480;
    V_FRONT   : natural := 10;
    V_SYNC    : natural := 2;
    V_BACK    : natural := 33
  );
  port (
    clk   : in  std_logic;
    reset : in  std_logic;

    -- pinos seriais
    uart_rx_pin : in  std_logic;
    uart_tx_pin : out std_logic;

    -- botoes da placa (ativos em baixo)
    keys_n : in  std_logic_vector(3 downto 0) := (others => '1');

    -- pinos VGA (4 bits por cor na DE0-CV)
    vga_hs : out std_logic;
    vga_vs : out std_logic;
    vga_r  : out std_logic_vector(3 downto 0);
    vga_g  : out std_logic_vector(3 downto 0);
    vga_b  : out std_logic_vector(3 downto 0);

    -- valor dos displays de 7 segmentos (o top converte para segmentos)
    hex_value : out std_logic_vector(23 downto 0);

    -- observabilidade (LEDs, HEX, depuracao e testes)
    except     : out std_logic;
    pc_debug   : out std_logic_vector(31 downto 0);
    inst_debug : out std_logic_vector(31 downto 0);
    buttons    : out std_logic_vector(3 downto 0)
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

  component mips_vga is
    generic (
      H_VISIBLE : natural;
      H_FRONT   : natural;
      H_SYNC    : natural;
      H_BACK    : natural;
      V_VISIBLE : natural;
      V_FRONT   : natural;
      V_SYNC    : natural;
      V_BACK    : natural
    );
    port (
      clk       : in  std_logic;
      reset     : in  std_logic;
      reg_sel   : in  std_logic;
      reg_addr  : in  std_logic_vector(3 downto 0);
      reg_din   : in  std_logic_vector(31 downto 0);
      reg_dout  : out std_logic_vector(31 downto 0);
      reg_we    : in  std_logic;
      tile_sel  : in  std_logic;
      tile_addr : in  std_logic_vector(10 downto 0);
      tile_din  : in  std_logic_vector(31 downto 0);
      tile_we   : in  std_logic;
      vga_hs    : out std_logic;
      vga_vs    : out std_logic;
      vga_r     : out std_logic_vector(3 downto 0);
      vga_g     : out std_logic_vector(3 downto 0);
      vga_b     : out std_logic_vector(3 downto 0)
    );
  end component;

  component periph_buttons is
    generic (DEBOUNCE_CYCLES : natural);
    port (
      clk      : in  std_logic;
      reset    : in  std_logic;
      keys_n   : in  std_logic_vector(3 downto 0);
      sel      : in  std_logic;
      data_out : out std_logic_vector(31 downto 0);
      buttons  : out std_logic_vector(3 downto 0)
    );
  end component;

  component periph_timer is
    port (
      clk      : in  std_logic;
      reset    : in  std_logic;
      sel      : in  std_logic;
      addr     : in  std_logic_vector(3 downto 0);
      data_in  : in  std_logic_vector(31 downto 0);
      data_out : out std_logic_vector(31 downto 0);
      we       : in  std_logic
    );
  end component;

  component periph_lfsr is
    port (
      clk      : in  std_logic;
      reset    : in  std_logic;
      sel      : in  std_logic;
      data_in  : in  std_logic_vector(31 downto 0);
      data_out : out std_logic_vector(31 downto 0);
      we       : in  std_logic;
      re       : in  std_logic
    );
  end component;

  component periph_hex is
    port (
      clk      : in  std_logic;
      reset    : in  std_logic;
      sel      : in  std_logic;
      data_in  : in  std_logic_vector(31 downto 0);
      data_out : out std_logic_vector(31 downto 0);
      we       : in  std_logic;
      value    : out std_logic_vector(23 downto 0)
    );
  end component;

  -- bit do endereco que separa RAM de periferico
  constant BIT_PERIF : natural := 28;

  -- codigo de cada periferico em d_addr(26 downto 24)
  constant DEV_UART  : std_logic_vector(2 downto 0) := "000";
  constant DEV_VGA   : std_logic_vector(2 downto 0) := "001";
  constant DEV_TILE  : std_logic_vector(2 downto 0) := "010";
  constant DEV_BTN   : std_logic_vector(2 downto 0) := "011";
  constant DEV_TIMER : std_logic_vector(2 downto 0) := "100";
  constant DEV_LFSR  : std_logic_vector(2 downto 0) := "101";
  constant DEV_HEX   : std_logic_vector(2 downto 0) := "110";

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
  signal sel_perif : std_logic;
  signal dev       : std_logic_vector(2 downto 0);

  signal sel_ram   : std_logic;
  signal sel_uart  : std_logic;
  signal sel_vga   : std_logic;
  signal sel_tile  : std_logic;
  signal sel_btn   : std_logic;
  signal sel_timer : std_logic;
  signal sel_lfsr  : std_logic;
  signal sel_hex   : std_logic;

  -- '1' quando o acesso corrente e uma escrita (qualquer byte enable)
  signal escrevendo : std_logic;

  -- enables por dispositivo
  signal ram_we   : std_logic_vector(3 downto 0);
  signal uart_we  : std_logic;
  signal vga_we   : std_logic;
  signal tile_we  : std_logic;
  signal timer_we : std_logic;
  signal lfsr_we  : std_logic;
  signal hex_we   : std_logic;

  -- dados lidos
  signal ram_rdata   : std_logic_vector(31 downto 0);
  signal uart_rdata  : std_logic_vector(31 downto 0);
  signal vga_rdata   : std_logic_vector(31 downto 0);
  signal btn_rdata   : std_logic_vector(31 downto 0);
  signal timer_rdata : std_logic_vector(31 downto 0);
  signal lfsr_rdata  : std_logic_vector(31 downto 0);
  signal hex_rdata   : std_logic_vector(31 downto 0);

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

  -- primeiro nivel: memoria ou periferico
  sel_perif <= d_addr(BIT_PERIF);
  sel_ram   <= not d_addr(BIT_PERIF);

  -- segundo nivel: qual periferico
  dev <= d_addr(26 downto 24);

  sel_uart  <= '1' when sel_perif = '1' and dev = DEV_UART  else '0';
  sel_vga   <= '1' when sel_perif = '1' and dev = DEV_VGA   else '0';
  sel_tile  <= '1' when sel_perif = '1' and dev = DEV_TILE  else '0';
  sel_btn   <= '1' when sel_perif = '1' and dev = DEV_BTN   else '0';
  sel_timer <= '1' when sel_perif = '1' and dev = DEV_TIMER else '0';
  sel_lfsr  <= '1' when sel_perif = '1' and dev = DEV_LFSR  else '0';
  sel_hex   <= '1' when sel_perif = '1' and dev = DEV_HEX   else '0';

  -- Os perifericos tem registradores de 32 bits: nao ha escrita
  -- parcial, entao basta saber SE e uma escrita. Os byte enables
  -- importam apenas para a RAM, que e a unica enderecada por byte.
  escrevendo <= '1' when d_we /= "0000" else '0';

  -- um acesso so chega ao dispositivo selecionado
  ram_we   <= d_we when sel_ram = '1' else "0000";
  uart_we  <= escrevendo and sel_uart;
  vga_we   <= escrevendo and sel_vga;
  tile_we  <= escrevendo and sel_tile;
  timer_we <= escrevendo and sel_timer;
  lfsr_we  <= escrevendo and sel_lfsr;
  hex_we   <= escrevendo and sel_hex;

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
  -- controlador de video (conceito A)
  -----------------------------------------------

  VIDEO : mips_vga
    generic map (
      H_VISIBLE => H_VISIBLE,
      H_FRONT   => H_FRONT,
      H_SYNC    => H_SYNC,
      H_BACK    => H_BACK,
      V_VISIBLE => V_VISIBLE,
      V_FRONT   => V_FRONT,
      V_SYNC    => V_SYNC,
      V_BACK    => V_BACK
    )
    port map (
      clk       => clk,
      reset     => reset,
      reg_sel   => sel_vga,
      reg_addr  => d_addr(3 downto 0),
      reg_din   => d_wdata,
      reg_dout  => vga_rdata,
      reg_we    => vga_we,
      tile_sel  => sel_tile,
      -- cada tile ocupa uma palavra, logo o indice do tile e o endereco
      -- sem os 2 bits baixos
      tile_addr => d_addr(12 downto 2),
      tile_din  => d_wdata,
      tile_we   => tile_we,
      vga_hs    => vga_hs,
      vga_vs    => vga_vs,
      vga_r     => vga_r,
      vga_g     => vga_g,
      vga_b     => vga_b
    );

  -----------------------------------------------
  -- perifericos de apoio do jogo
  -----------------------------------------------

  BOTOES : periph_buttons
    generic map (DEBOUNCE_CYCLES => DEBOUNCE_CYCLES)
    port map (
      clk      => clk,
      reset    => reset,
      keys_n   => keys_n,
      sel      => sel_btn,
      data_out => btn_rdata,
      buttons  => buttons
    );

  TIMER : periph_timer
    port map (
      clk      => clk,
      reset    => reset,
      sel      => sel_timer,
      addr     => d_addr(3 downto 0),
      data_in  => d_wdata,
      data_out => timer_rdata,
      we       => timer_we
    );

  RANDOM : periph_lfsr
    port map (
      clk      => clk,
      reset    => reset,
      sel      => sel_lfsr,
      data_in  => d_wdata,
      data_out => lfsr_rdata,
      we       => lfsr_we,
      re       => d_re
    );

  DISPLAYS : periph_hex
    port map (
      clk      => clk,
      reset    => reset,
      sel      => sel_hex,
      data_in  => d_wdata,
      data_out => hex_rdata,
      we       => hex_we,
      value    => hex_value
    );

  -----------------------------------------------
  -- mux de leitura
  -----------------------------------------------

  -- Combinacional: o endereco e estavel durante todo o ciclo (ver o
  -- cabecalho). A RAM entrega ram_rdata na borda de descida e os
  -- perifericos entregam combinacionalmente; todos estao validos na
  -- segunda metade do ciclo, a tempo da borda de subida que escreve no
  -- banco de registradores.
  --
  -- A RAM DE TILES NAO APARECE AQUI: ela e write-only (ver
  -- mips_vga.vhd). Ler 0x1200_xxxx devolve zero.
  d_rdata <= uart_rdata  when sel_uart  = '1' else
             vga_rdata   when sel_vga   = '1' else
             btn_rdata   when sel_btn   = '1' else
             timer_rdata when sel_timer = '1' else
             lfsr_rdata  when sel_lfsr  = '1' else
             hex_rdata   when sel_hex   = '1' else
             ram_rdata   when sel_ram   = '1' else
             (others => '0');

  -----------------------------------------------
  -- depuracao
  -----------------------------------------------

  pc_debug   <= i_addr;
  inst_debug <= i_data;

end architecture estrutural;
