-------------------------------------------------
-- Toplevel da FPGA (placa Terasic DE0-CV, Cyclone V 5CEBA4F23C7)
--
-- Este e o TOP_LEVEL_ENTITY do projeto Quartus. Ele existe por duas
-- razoes:
--
--   1. Dar pinos de verdade ao SoC (clock, reset, serial).
--
--   2. Dar OBSERVABILIDADE. Sem saidas ligadas a pinos, o Quartus poda
--      o design inteiro: como o banco de registradores e a RAM so
--      alimentam a si mesmos, a sintese reportava "pc_debug is stuck
--      at GND" e 94 registradores no total. Qualquer numero de
--      ALMs ou de Fmax tirado dali seria ficcao. Com PC e LEDs
--      ligados a pinos, o design precisa existir de verdade.
--
-- =====================================================================
-- PINOS
-- =====================================================================
--
--   CLOCK_50    clock de 50 MHz da placa (dividido para 25 MHz)
--   SW(9)       RESET (ativo em alto)
--   SW(8)       escolhe o que aparece nos displays
--               '0' = pontuacao do jogo, '1' = PC / instrucao
--   SW(0)       com SW(8)='1': '0' mostra o PC, '1' a instrucao
--   KEY3..KEY0  DIRECOES do jogo (ativos em baixo)
--   LEDR        atividade e estado
--   HEX0..HEX5  pontuacao, PC ou instrucao, em hexadecimal
--   VGA_HS/VS   sincronismo do monitor
--   VGA_R/G/B   4 bits por cor
--   GPIO_0(0)   UART TX  (sai da placa)
--   GPIO_0(1)   UART RX  (entra na placa)
--
-- =====================================================================
-- POR QUE O RESET SAIU DO KEY(0)
-- =====================================================================
--
-- O jogo precisa dos QUATRO botoes para as quatro direcoes, e KEY(0)
-- era o reset. O reset foi para SW(9), que e uma chave e portanto
-- tambem serve como "segurar em reset" durante a gravacao.
--
-- Como os botoes agora sao entradas do jogo, quem reinicia a partida
-- depois de um game over e o PROGRAMA, lendo os botoes pelo periferico
-- -- nao o reset do hardware. Essa diferenca importa para a rubrica: o
-- reinicio e logica rodando no MIPS, nao um pulso de reset.
--
-- A serial usa dois pinos do GPIO_0 porque a DE0-CV nao tem conversor
-- USB-serial embutido. Ligue um modulo FTDI/CP2102 de 3,3 V:
--
--   GPIO_0(0) -> RXD do modulo
--   GPIO_0(1) <- TXD do modulo
--   GND       -- GND do modulo   (obrigatorio: terra comum)
--
--   ATENCAO: o modulo TEM que ser de 3,3 V. Um de 5 V danifica o pino.
--
-- =====================================================================
-- CLOCK: POR QUE 25 MHz E NAO 50 MHz
-- =====================================================================
--
-- O oscilador da placa da 50 MHz, mas o processador roda em 25 MHz,
-- obtidos dividindo esse clock por 2.
--
-- A razao e timing, medida e nao estimada. Compilado diretamente a
-- 50 MHz, o Timing Analyzer reportava:
--
--     Fmax         = 36,84 MHz   (modelo Slow 1100mV 85C)
--     Setup slack  = -3,571 ns   (VIOLADO)
--     TNS          = -829 ns
--
-- Ou seja, o circuito NAO fecha timing a 50 MHz: gravado assim ele
-- funcionaria de forma intermitente, dependendo de temperatura e do
-- lote do chip. Isso nao e aceitavel.
--
-- O limite vem do caminho combinatorio de um processador single-cycle
-- com ULA ripple-carry:
--
--     PC -> ROM -> decoder/banco -> mux -> ULA (32 carries em cadeia)
--        -> mux -> banco de registradores
--
-- Manter a ULA estrutural (celulas de 1 bit em cadeia, como no APS1)
-- foi uma decisao de projeto deliberada. A consequencia e um Fmax
-- baixo, e a resposta certa e respeitar esse Fmax em vez de ignorar a
-- violacao.
--
-- A 25 MHz (periodo de 40 ns) ha folga confortavel sobre os 36,84 MHz
-- medidos. A divisao e por um flip-flop simples, e o mips.sdc declara
-- o clock derivado com create_generated_clock para o Timing Analyzer
-- analisar o dominio correto.
--
-- A UART acompanha: CLKS_PER_BIT passa a ser calculado sobre 25 MHz.
--
-- Nessa velocidade o PC ainda avanca rapido demais para a vista, entao
-- os displays mostram um borrao enquanto o programa roda. Eles ficam
-- uteis quando o programa para num laco (fim de execucao ou espera
-- pela serial), onde o valor congela e pode ser lido.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity top_de0cv is
  port (
    CLOCK_50 : in  std_logic;
    KEY      : in  std_logic_vector(3 downto 0);
    SW       : in  std_logic_vector(9 downto 0);
    LEDR     : out std_logic_vector(9 downto 0);
    HEX0     : out std_logic_vector(6 downto 0);
    HEX1     : out std_logic_vector(6 downto 0);
    HEX2     : out std_logic_vector(6 downto 0);
    HEX3     : out std_logic_vector(6 downto 0);
    HEX4     : out std_logic_vector(6 downto 0);
    HEX5     : out std_logic_vector(6 downto 0);

    -- VGA da DE0-CV: 4 bits por cor
    VGA_HS : out std_logic;
    VGA_VS : out std_logic;
    VGA_R  : out std_logic_vector(3 downto 0);
    VGA_G  : out std_logic_vector(3 downto 0);
    VGA_B  : out std_logic_vector(3 downto 0);

    GPIO_0   : inout std_logic_vector(35 downto 0)
  );
end entity top_de0cv;

-------------------------------------------------

architecture RTL of top_de0cv is

  component mips_soc is
    generic (
      CLKS_PER_BIT    : natural;
      DEBOUNCE_CYCLES : natural
    );
    port (
      clk         : in  std_logic;
      reset       : in  std_logic;
      uart_rx_pin : in  std_logic;
      uart_tx_pin : out std_logic;
      keys_n      : in  std_logic_vector(3 downto 0);
      vga_hs      : out std_logic;
      vga_vs      : out std_logic;
      vga_r       : out std_logic_vector(3 downto 0);
      vga_g       : out std_logic_vector(3 downto 0);
      vga_b       : out std_logic_vector(3 downto 0);
      hex_value   : out std_logic_vector(23 downto 0);
      except      : out std_logic;
      pc_debug    : out std_logic_vector(31 downto 0);
      inst_debug  : out std_logic_vector(31 downto 0);
      buttons     : out std_logic_vector(3 downto 0)
    );
  end component;

  -- O processador roda a 25 MHz (CLOCK_50 dividido por 2).
  -- 25_000_000 / 115200 = 217,0 -> erro de 0,16%, dentro da
  -- tolerancia de ~2% de um UART 8N1.
  constant CLKS_PER_BIT : natural := 217;

  -- 10 ms a 25 MHz: mais longo que o quique de um botao mecanico e bem
  -- mais curto que a apertada mais rapida de um dedo
  constant DEBOUNCE_CYCLES : natural := 250000;

  -- clock do processador: CLOCK_50 / 2
  signal clk_cpu : std_logic := '0';

  signal reset      : std_logic;
  signal pc_debug   : std_logic_vector(31 downto 0);
  signal inst_debug : std_logic_vector(31 downto 0);
  signal except_sig : std_logic;

  signal uart_tx : std_logic;
  signal uart_rx : std_logic;

  signal mostrado  : std_logic_vector(23 downto 0);
  signal hex_value : std_logic_vector(23 downto 0);
  signal botoes    : std_logic_vector(3 downto 0);

  -- divisor so para o LED de "vivo"
  signal heartbeat : unsigned(24 downto 0) := (others => '0');

  -- converte 4 bits no padrao de 7 segmentos (ativo em baixo)
  function hex7seg(v : std_logic_vector(3 downto 0))
      return std_logic_vector is
  begin
    case v is
      when x"0" => return "1000000";
      when x"1" => return "1111001";
      when x"2" => return "0100100";
      when x"3" => return "0110000";
      when x"4" => return "0011001";
      when x"5" => return "0010010";
      when x"6" => return "0000010";
      when x"7" => return "1111000";
      when x"8" => return "0000000";
      when x"9" => return "0010000";
      when x"A" => return "0001000";
      when x"B" => return "0000011";
      when x"C" => return "1000110";
      when x"D" => return "0100001";
      when x"E" => return "0000110";
      when others => return "0001110";   -- F
    end case;
  end function;

begin

  -----------------------------------------------
  -- divisor de clock: 50 MHz -> 25 MHz
  -----------------------------------------------

  -- Um unico flip-flop que alterna a cada borda de subida. O
  -- mips.sdc declara clk_cpu como clock derivado
  -- (create_generated_clock -divide_by 2), para o Timing Analyzer
  -- analisar o dominio do processador com o periodo correto.
  process (CLOCK_50)
  begin
    if rising_edge(CLOCK_50) then
      clk_cpu <= not clk_cpu;
    end if;
  end process;

  -- Reset em SW(9), ativo em alto. Os KEY ficam todos para o jogo
  -- (ver o cabecalho).
  reset <= SW(9);

  -----------------------------------------------
  -- serial
  -----------------------------------------------

  -- GPIO_0(0) e saida; os demais ficam em alta impedancia para nao
  -- conflitar com nada ligado ao conector
  GPIO_0(0)            <= uart_tx;
  GPIO_0(35 downto 2)  <= (others => 'Z');
  GPIO_0(1)            <= 'Z';          -- entrada
  uart_rx              <= GPIO_0(1);

  -----------------------------------------------
  -- o processador
  -----------------------------------------------

  SOC : mips_soc
    generic map (
      CLKS_PER_BIT    => CLKS_PER_BIT,
      DEBOUNCE_CYCLES => DEBOUNCE_CYCLES
    )
    port map (
      clk         => clk_cpu,
      reset       => reset,
      uart_rx_pin => uart_rx,
      uart_tx_pin => uart_tx,
      keys_n      => KEY,
      vga_hs      => VGA_HS,
      vga_vs      => VGA_VS,
      vga_r       => VGA_R,
      vga_g       => VGA_G,
      vga_b       => VGA_B,
      hex_value   => hex_value,
      except      => except_sig,
      pc_debug    => pc_debug,
      inst_debug  => inst_debug,
      buttons     => botoes
    );

  -----------------------------------------------
  -- displays
  -----------------------------------------------

  -- SW(8) = '0': a PONTUACAO do jogo (o que interessa jogando)
  -- SW(8) = '1': depuracao -- SW(0) escolhe PC ou instrucao
  mostrado <= hex_value              when SW(8) = '0' else
              pc_debug(23 downto 0)  when SW(0) = '0' else
              inst_debug(23 downto 0);

  HEX0 <= hex7seg(mostrado( 3 downto  0));
  HEX1 <= hex7seg(mostrado( 7 downto  4));
  HEX2 <= hex7seg(mostrado(11 downto  8));
  HEX3 <= hex7seg(mostrado(15 downto 12));
  HEX4 <= hex7seg(mostrado(19 downto 16));
  HEX5 <= hex7seg(mostrado(23 downto 20));

  -----------------------------------------------
  -- LEDs
  -----------------------------------------------

  process (CLOCK_50)
  begin
    if rising_edge(CLOCK_50) then
      heartbeat <= heartbeat + 1;
    end if;
  end process;

  LEDR(0)          <= heartbeat(24);     -- pisca: a placa esta viva
  LEDR(1)          <= uart_tx;           -- atividade na serial
  LEDR(2)          <= uart_rx;
  LEDR(3)          <= except_sig;        -- instrucao desconhecida
  -- os botoes JA FILTRADOS pelo debounce: se o LED nao acende, o
  -- processador tambem nao viu a apertada
  LEDR(7 downto 4) <= botoes;
  LEDR(8)          <= SW(8);             -- o que esta nos displays
  LEDR(9)          <= reset;             -- reset acionado

end architecture RTL;
