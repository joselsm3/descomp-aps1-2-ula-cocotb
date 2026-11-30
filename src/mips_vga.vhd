-------------------------------------------------
-- Controlador VGA em modo TILE, mapeado em memoria (conceito A)
--
-- Da ao processador uma tela de 640x480 organizada como uma grade de
-- 40 x 30 blocos de 16 x 16 pixels. Cada posicao da grade guarda um
-- codigo de 4 bits, e esse codigo escolhe uma cor numa paleta fixa.
-- Pintar um bloco custa UM store.
--
-- =====================================================================
-- POR QUE MODO TILE E NAO FRAMEBUFFER
-- =====================================================================
--
-- Um framebuffer de 640x480 com 4 bits por pixel pediria 1.228.800
-- bits. O Cyclone V 5CEBA4F23C7 tem 3.153.920 bits de M10K, entao
-- caberia -- mas consumiria 120 dos 308 blocos e, pior, o programa
-- precisaria de 256 stores para pintar um quadrado de 16x16.
--
-- Em modo tile a tela inteira sao 1200 posicoes de 4 bits = 4800 bits,
-- menos de um bloco M10K, e o jogo escreve UMA palavra por bloco. Para
-- um Snake, onde tudo acontece numa grade, essa e a representacao
-- natural: a RAM de tiles E o tabuleiro.
--
-- =====================================================================
-- MAPA DE ENDERECOS (offsets dentro do periferico)
-- =====================================================================
--
--   Registradores -- base 0x1100_0000
--     +0x0  STATUS    R   bit0 VBLANK      (nivel, '1' durante o
--                                           apagamento vertical)
--                         bit1 FRAME       (flag pegajosa, sobe no
--                                           inicio de cada quadro)
--     +0x4  CONTROL   RW  bit0 ENABLE      ('1' mostra a imagem)
--                         bit1 CLR_FRAME   (escrever '1' limpa a flag)
--                         bits 7..4        indice de paleta do FUNDO
--
--   RAM de tiles -- base 0x1200_0000
--     uma PALAVRA por tile, entao o endereco do tile (x,y) e
--
--         0x1200_0000 + 4 * (y * 40 + x)
--
--     e o dado escrito e o codigo de cor nos bits 3..0.
--
-- =====================================================================
-- COMO O PROGRAMA SINCRONIZA COM A TELA
-- =====================================================================
--
-- A flag FRAME existe porque o processador e MUITO mais rapido que a
-- tela: a 25 MHz cabem ~420.000 instrucoes em cada quadro de 16,8 ms.
-- Sem sincronizacao o jogo rodaria a milhares de passos por segundo.
--
-- O laco do jogo e:
--
--     espera:  lw  $t0, STATUS      # bit1 = FRAME
--              andi $t0, $t0, 2
--              beq  $t0, $zero, espera
--              li   $t0, 2
--              sw   $t0, CONTROL    # limpa a flag
--              ... desenha e avanca o jogo ...
--
-- A flag e PEGAJOSA de proposito. Se fosse so o nivel de VBLANK, um
-- laco que demorasse mais que o apagamento vertical perderia a borda e
-- travaria esperando a proxima. Sendo pegajosa, o quadro fica
-- "guardado" ate o programa reconhece-lo.
--
-- Quando a flag sobe e o programa escreve o clear no MESMO ciclo, o SET
-- VENCE -- perder um quadro silenciosamente e pior que repetir um
-- reconhecimento.
--
-- =====================================================================
-- A RAM DE TILES E DUAL-PORT, COM UM UNICO CLOCK
-- =====================================================================
--
-- Porta A: escrita, pelo processador.
-- Porta B: leitura, pela varredura de video.
--
-- As duas no MESMO clock de 25 MHz, porque o processador e o VGA
-- compartilham o dominio (ver vga_sync.vhd). Isso elimina o
-- cruzamento de dominio de clock que um projeto com PLL separada
-- exigiria: nao ha sincronizador, nao ha metaestabilidade, e a RAM e
-- um simple dual-port que o Quartus mapeia direto em M10K.
--
-- A leitura e REGISTRADA (um M10K nao tem porta de leitura
-- combinacional, o mesmo motivo que esta documentado em mips_ram.vhd),
-- logo o dado do tile chega um ciclo depois do endereco. Por isso
-- hsync, vsync e visible sao atrasados um ciclo antes de sair: sem
-- isso a imagem sairia deslocada um pixel em relacao ao sincronismo.
--
-- A RAM NAO e legivel pelo processador. O Snake mantem o estado do
-- jogo na RAM de dados e usa a RAM de tiles apenas como saida de
-- video. Isso nao e uma limitacao de preguica: a porta de leitura do
-- lado da CPU teria que entregar o dado no mesmo ciclo do endereco,
-- caindo no mesmo caminho de meio periodo que hoje limita o Fmax do
-- projeto (ver README). Sendo write-only, a escrita acontece na borda
-- de subida e tem o periodo inteiro.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity mips_vga is
  generic (
    -- Repassados para o vga_sync. Os padroes sao o padrao VESA de
    -- 640x480 @ 60 Hz e sao os que valem na FPGA; existem como generic
    -- so para a simulacao poder encolher a tela (ver vga_sync.vhd).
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

    -- lado do processador: registradores
    reg_sel  : in  std_logic;
    reg_addr : in  std_logic_vector(3 downto 0);
    reg_din  : in  std_logic_vector(31 downto 0);
    reg_dout : out std_logic_vector(31 downto 0);
    reg_we   : in  std_logic;

    -- lado do processador: RAM de tiles (somente escrita)
    tile_sel  : in  std_logic;
    tile_addr : in  std_logic_vector(10 downto 0);   -- indice do tile
    tile_din  : in  std_logic_vector(31 downto 0);
    tile_we   : in  std_logic;

    -- saidas para os pinos VGA da DE0-CV (4 bits por cor)
    vga_hs : out std_logic;
    vga_vs : out std_logic;
    vga_r  : out std_logic_vector(3 downto 0);
    vga_g  : out std_logic_vector(3 downto 0);
    vga_b  : out std_logic_vector(3 downto 0)
  );
end entity mips_vga;

-------------------------------------------------

architecture rtl of mips_vga is

  component vga_sync is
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
      clk        : in  std_logic;
      reset      : in  std_logic;
      hsync      : out std_logic;
      vsync      : out std_logic;
      px         : out unsigned(9 downto 0);
      py         : out unsigned(9 downto 0);
      visible    : out std_logic;
      vblank     : out std_logic;
      frame_tick : out std_logic
    );
  end component;

  -- grade de tiles
  constant TILES_X : natural := 40;
  constant N_TILES : natural := 2048;   -- 2**11, cobre os 1200 usados

  -- offsets dos registradores
  constant REG_STATUS  : std_logic_vector(3 downto 0) := x"0";
  constant REG_CONTROL : std_logic_vector(3 downto 0) := x"4";

  -- varredura
  signal px         : unsigned(9 downto 0);
  signal py         : unsigned(9 downto 0);
  signal hs_raw     : std_logic;
  signal vs_raw     : std_logic;
  signal vis_raw    : std_logic;
  signal vblank     : std_logic;
  signal frame_tick : std_logic;

  -- atraso de um ciclo, para casar com a leitura registrada da RAM
  signal hs_d  : std_logic := '1';
  signal vs_d  : std_logic := '1';
  signal vis_d : std_logic := '0';

  -- registradores
  signal enable     : std_logic := '1';                      -- liga na partida
  signal frame_flag : std_logic := '0';
  signal cor_fundo  : std_logic_vector(3 downto 0) := x"0";   -- preto

  -- RAM de tiles
  type memoria_tiles is array (0 to N_TILES - 1)
       of std_logic_vector(3 downto 0);
  signal tiles : memoria_tiles := (others => (others => '0'));

  signal tile_rd_addr : unsigned(10 downto 0);
  signal tile_code    : std_logic_vector(3 downto 0) := (others => '0');

  -- cor final
  signal cor_sel : std_logic_vector(3 downto 0);
  signal rgb     : std_logic_vector(11 downto 0);

  -- Paleta fixa de 16 cores, 4 bits por canal (R & G & B).
  -- Os cinco primeiros codigos sao os que o Snake usa; os demais ficam
  -- disponiveis para o programa de teste de padrao.
  function paleta(codigo : std_logic_vector(3 downto 0))
      return std_logic_vector is
  begin
    case codigo is
      when x"0"   => return x"000";   -- 0  vazio / fundo     preto
      when x"1"   => return x"0F0";   -- 1  corpo da cobra    verde
      when x"2"   => return x"8F8";   -- 2  cabeca da cobra   verde claro
      when x"3"   => return x"F00";   -- 3  comida            vermelho
      when x"4"   => return x"00F";   -- 4  parede            azul
      when x"5"   => return x"FFF";   -- 5  branco
      when x"6"   => return x"FF0";   -- 6  amarelo
      when x"7"   => return x"0FF";   -- 7  ciano
      when x"8"   => return x"F0F";   -- 8  magenta
      when x"9"   => return x"888";   -- 9  cinza
      when x"A"   => return x"080";   -- 10 verde escuro
      when x"B"   => return x"800";   -- 11 vermelho escuro
      when x"C"   => return x"008";   -- 12 azul escuro
      when x"D"   => return x"F80";   -- 13 laranja
      when x"E"   => return x"840";   -- 14 marrom
      when others => return x"CCC";   -- 15 cinza claro
    end case;
  end function;

begin

  -----------------------------------------------
  -- varredura
  -----------------------------------------------

  SYNC : vga_sync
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
      clk        => clk,
      reset      => reset,
      hsync      => hs_raw,
      vsync      => vs_raw,
      px         => px,
      py         => py,
      visible    => vis_raw,
      vblank     => vblank,
      frame_tick => frame_tick
    );

  -----------------------------------------------
  -- registradores (lado do processador)
  -----------------------------------------------

  process (clk, reset)
  begin
    if reset = '1' then
      enable     <= '1';
      cor_fundo  <= x"0";
      frame_flag <= '0';
    elsif rising_edge(clk) then

      if reg_sel = '1' and reg_we = '1' and reg_addr = REG_CONTROL then
        enable    <= reg_din(0);
        cor_fundo <= reg_din(7 downto 4);
      end if;

      -- O SET vence o CLEAR no mesmo ciclo: ver o cabecalho.
      if frame_tick = '1' then
        frame_flag <= '1';
      elsif reg_sel = '1' and reg_we = '1' and reg_addr = REG_CONTROL
            and reg_din(1) = '1' then
        frame_flag <= '0';
      end if;

    end if;
  end process;

  -- Leitura combinacional: o endereco e estavel durante todo o ciclo.
  -- Montado bit a bit (zera tudo, depois escreve os bits que existem)
  -- em vez de por concatenacao: concatenar literais de string com
  -- std_logic_vector deixa o tipo ambiguo e o GHDL rejeita.
  process (reg_addr, vblank, frame_flag, enable, cor_fundo)
  begin
    reg_dout <= (others => '0');
    if reg_addr = REG_STATUS then
      reg_dout(0) <= vblank;
      reg_dout(1) <= frame_flag;
    else
      reg_dout(0)          <= enable;
      reg_dout(1)          <= frame_flag;
      reg_dout(7 downto 4) <= cor_fundo;
    end if;
  end process;

  -----------------------------------------------
  -- RAM de tiles
  -----------------------------------------------

  -- Endereco de leitura: de qual tile e o pixel que esta sendo varrido.
  -- Dividir por 16 e descartar os 4 bits baixos, entao
  --   tile_x = px(9 downto 4)      tile_y = py(9 downto 4)
  -- e o indice e tile_y * 40 + tile_x. O 40 nao e potencia de 2, mas
  -- 40 = 32 + 8, logo dois deslocamentos e uma soma -- sem
  -- multiplicador.
  tile_rd_addr <= shift_left(resize(py(9 downto 4), 11), 5)   -- tile_y * 32
                + shift_left(resize(py(9 downto 4), 11), 3)   -- tile_y * 8
                + resize(px(9 downto 4), 11);                 -- tile_x

  -- Porta A (escrita, processador) e porta B (leitura, video) no mesmo
  -- clock. Dois processos distintos deixam explicito que sao duas
  -- portas, e e a forma que o Quartus infere como simple dual-port.
  process (clk)
  begin
    if rising_edge(clk) then
      if tile_sel = '1' and tile_we = '1' then
        tiles(to_integer(unsigned(tile_addr))) <= tile_din(3 downto 0);
      end if;
    end if;
  end process;

  process (clk)
  begin
    if rising_edge(clk) then
      tile_code <= tiles(to_integer(tile_rd_addr));
    end if;
  end process;

  -----------------------------------------------
  -- atraso de um ciclo no sincronismo
  -----------------------------------------------

  -- Casa com a latencia da leitura da RAM de tiles. Sem isto o RGB
  -- chegaria um pixel atrasado em relacao ao hsync.
  process (clk, reset)
  begin
    if reset = '1' then
      hs_d  <= '1';
      vs_d  <= '1';
      vis_d <= '0';
    elsif rising_edge(clk) then
      hs_d  <= hs_raw;
      vs_d  <= vs_raw;
      vis_d <= vis_raw;
    end if;
  end process;

  -----------------------------------------------
  -- cor do pixel
  -----------------------------------------------

  -- O codigo 0 e "vazio" e assume a cor de fundo programada em
  -- CONTROL; os outros codigos vem da paleta.
  cor_sel <= cor_fundo when tile_code = x"0" else tile_code;

  rgb <= paleta(cor_sel);

  -- Fora da regiao visivel o RGB TEM que ser preto: o monitor usa esse
  -- nivel como referencia (ver vga_sync.vhd). O mesmo vale quando o
  -- programa desliga a imagem por ENABLE -- note que o SINCRONISMO
  -- continua saindo, para o monitor nao perder o modo de video.
  vga_r <= rgb(11 downto 8) when (vis_d = '1' and enable = '1') else x"0";
  vga_g <= rgb( 7 downto 4) when (vis_d = '1' and enable = '1') else x"0";
  vga_b <= rgb( 3 downto 0) when (vis_d = '1' and enable = '1') else x"0";

  vga_hs <= hs_d;
  vga_vs <= vs_d;

end architecture rtl;
