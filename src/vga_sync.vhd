-------------------------------------------------
-- Gerador de sincronismo VGA 640x480 @ 60 Hz
--
-- Produz hsync/vsync e as coordenadas do pixel que esta sendo
-- varrido. Nao sabe nada sobre o conteudo da tela: quem decide a cor
-- de cada pixel e o mips_vga.
--
-- =====================================================================
-- O PIXEL CLOCK
-- =====================================================================
--
-- O modo 640x480 @ 60 Hz pede 25,175 MHz. Este modulo e clocado com os
-- 25,000 MHz que o top_de0cv ja gera (CLOCK_50 / 2), um desvio de
-- 0,7%, que da uma taxa de quadro de 59,5 Hz em vez de 60,0 Hz.
--
-- Todo monitor VGA sincroniza nessa faixa -- a especificacao de VESA
-- admite bem mais que isso, e o circuito de deflexao se tranca na
-- frequencia que recebe. A alternativa seria uma PLL para sintetizar
-- 25,175 MHz, mas ela traria um SEGUNDO dominio de clock, e com ele o
-- cruzamento de dominio entre o processador e a RAM de tiles.
--
-- Como o processador ja roda a 25 MHz por causa do Fmax (ver
-- top_de0cv.vhd), usar o MESMO clock para o VGA deixa o sistema com um
-- unico dominio: a RAM de tiles e escrita pelo CPU e lida pela
-- varredura no mesmo clock, sem sincronizadores e sem risco de
-- metaestabilidade. Essa e a principal simplificacao do projeto.
--
-- =====================================================================
-- TEMPORIZACAO (padrao VESA para 640x480 @ 60 Hz)
-- =====================================================================
--
-- Cada linha e cada quadro tem quatro trechos. O "back porch" e o
-- "front porch" sao intervalos escuros que existem porque os monitores
-- de tubo precisavam de tempo para o feixe voltar.
--
--   Horizontal (em pixels, 1 pixel = 1 ciclo de clock)
--     visivel        640      0   .. 639
--     front porch     16    640   .. 655
--     pulso de sync   96    656   .. 751
--     back porch      48    752   .. 799
--     TOTAL          800
--
--   Vertical (em linhas)
--     visivel        480      0   .. 479
--     front porch     10    480   .. 489
--     pulso de sync    2    490   .. 491
--     back porch      33    492   .. 524
--     TOTAL          525
--
-- Conferindo:  25.000.000 / (800 x 525) = 59,52 quadros por segundo.
--
-- Os dois pulsos de sync sao ATIVOS EM BAIXO neste modo. Trocar a
-- polaridade e o erro classico que deixa a tela preta ou "fora de
-- sincronia", porque o monitor usa justamente a polaridade para
-- identificar o modo de video.
--
-- =====================================================================
-- POR QUE 'visible' E NAO SO "px < 640"
-- =====================================================================
--
-- Fora da regiao visivel o RGB TEM que ser zero. Um monitor usa o nivel
-- durante o back porch como referencia de preto; mandar cor ali
-- desregula o ganho e a imagem sai lavada. Quem usa este modulo deve
-- zerar o RGB quando visible = '0'.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity vga_sync is
  generic (
    -- Os valores PADRAO sao os do padrao VESA para 640x480 @ 60 Hz, e
    -- sao os que valem na FPGA: nem mips_vga nem mips_soc passam
    -- generic map, justamente para nao haver duas versoes da verdade.
    --
    -- Sao generics apenas para a SIMULACAO poder encolher a tela. Um
    -- quadro real tem 800 x 525 = 420.000 ciclos, e um teste que
    -- precisa esperar o vsync para saber onde a varredura esta paga
    -- ~25 s de simulacao por teste. Com uma tela de 80 x 54 os testes
    -- de conteudo (tiles, paleta, registradores) ficam instantaneos.
    --
    -- A temporizacao REAL continua verificada: o alvo 'vga' da
    -- Makefile roda test_vga.py com estes padroes e confere os 800
    -- ciclos de linha e as 525 linhas de quadro. O alvo 'vga_tela'
    -- encolhe a tela e verifica o resto.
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
    clk   : in  std_logic;                      -- pixel clock (25 MHz)
    reset : in  std_logic;

    hsync : out std_logic;                      -- ativo em baixo
    vsync : out std_logic;                      -- ativo em baixo

    px      : out unsigned(9 downto 0);         -- 0..799
    py      : out unsigned(9 downto 0);         -- 0..524
    visible : out std_logic;                    -- px<640 e py<480

    -- '1' durante todo o apagamento vertical (py >= 480)
    vblank : out std_logic;

    -- um unico ciclo em alto no inicio do apagamento vertical.
    -- E o "fim de quadro" que o programa usa para cadenciar o jogo.
    frame_tick : out std_logic
  );
end entity vga_sync;

-------------------------------------------------

architecture rtl of vga_sync is

  -- totais, derivados dos generics
  constant H_TOTAL : natural := H_VISIBLE + H_FRONT + H_SYNC + H_BACK;  -- 800
  constant V_TOTAL : natural := V_VISIBLE + V_FRONT + V_SYNC + V_BACK;  -- 525

  -- inicio e fim de cada pulso de sync
  constant H_SYNC_INI : natural := H_VISIBLE + H_FRONT;                   -- 656
  constant H_SYNC_FIM : natural := H_VISIBLE + H_FRONT + H_SYNC - 1;      -- 751
  constant V_SYNC_INI : natural := V_VISIBLE + V_FRONT;                   -- 490
  constant V_SYNC_FIM : natural := V_VISIBLE + V_FRONT + V_SYNC - 1;      -- 491

  signal cx : unsigned(9 downto 0) := (others => '0');
  signal cy : unsigned(9 downto 0) := (others => '0');

begin

  -----------------------------------------------
  -- contadores de varredura
  -----------------------------------------------

  -- cx conta pixels dentro da linha; cy conta linhas dentro do quadro.
  -- cy so avanca quando cx da a volta, ou seja, no fim da linha.
  process (clk, reset)
  begin
    if reset = '1' then
      cx <= (others => '0');
      cy <= (others => '0');
    elsif rising_edge(clk) then
      if cx = H_TOTAL - 1 then
        cx <= (others => '0');
        if cy = V_TOTAL - 1 then
          cy <= (others => '0');
        else
          cy <= cy + 1;
        end if;
      else
        cx <= cx + 1;
      end if;
    end if;
  end process;

  px <= cx;
  py <= cy;

  -----------------------------------------------
  -- sincronismo e janela visivel
  -----------------------------------------------

  -- Combinacionais a partir dos contadores. Registra-los adiantaria o
  -- RGB em relacao ao sync em um pixel, o que deslocaria a imagem; quem
  -- precisa de alinhamento com uma leitura de memoria (mips_vga) atrasa
  -- estes sinais na propria instancia.
  hsync <= '0' when (cx >= H_SYNC_INI and cx <= H_SYNC_FIM) else '1';
  vsync <= '0' when (cy >= V_SYNC_INI and cy <= V_SYNC_FIM) else '1';

  visible <= '1' when (cx < H_VISIBLE and cy < V_VISIBLE) else '0';
  vblank  <= '1' when (cy >= V_VISIBLE) else '0';

  -- Primeiro pixel da primeira linha do apagamento vertical: acontece
  -- exatamente uma vez por quadro.
  frame_tick <= '1' when (cy = V_VISIBLE and cx = 0) else '0';

end architecture rtl;
