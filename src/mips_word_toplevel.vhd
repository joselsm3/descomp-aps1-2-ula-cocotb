-------------------------------------------------
-- Toplevel do MIPS simplificado (single-cycle, somente word)
--
-- Liga o core (mips_cpu) as duas memorias:
--
--   mips_rom -> barramento de instrucao
--   mips_ram -> barramento de dados
--
-- O core nao contem memorias (ver o cabecalho de mips_cpu.vhd): e
-- aqui que elas sao penduradas. Quando o conceito A acrescentar a
-- UART, o decodificador de enderecos entra neste arquivo, escolhendo
-- entre a RAM e o periferico conforme d_addr.
--
-- Este toplevel e usado pelo teste de programa completo em cocotb.
-- O toplevel da FPGA (com CLOCK_50, KEY, SW, LEDR e HEX) e outro
-- arquivo, porque precisa de divisor de clock e de saidas observaveis.
--
-- ENDERECAMENTO
--   A ROM tem 10 bits de endereco e e enderecada por PALAVRA, por isso
--   recebe i_addr(11 downto 2).
--   A RAM recebe o endereco de BYTE completo e descarta internamente
--   os 2 bits menos significativos.
--
--   Como os dois sao de 1024 palavras, enderecos acima de 4 KB dao a
--   volta. Isso e aceitavel no conceito C e sera resolvido pelo
--   decodificador de enderecos do conceito A.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity mips_word_toplevel is
  port (
    clk        : in  std_logic;
    reset      : in  std_logic;
    except     : out std_logic;
    -- saidas de debug, uteis no RTL Viewer e em simulacao
    pc_debug   : out std_logic_vector(31 downto 0);
    inst_debug : out std_logic_vector(31 downto 0)
  );
end entity mips_word_toplevel;

-------------------------------------------------

architecture estrutural of mips_word_toplevel is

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

  -- barramento de instrucao
  signal i_addr : std_logic_vector(31 downto 0);
  signal i_data : std_logic_vector(31 downto 0);

  -- barramento de dados
  signal d_addr  : std_logic_vector(31 downto 0);
  signal d_wdata : std_logic_vector(31 downto 0);
  signal d_rdata : std_logic_vector(31 downto 0);
  signal d_we    : std_logic_vector(3 downto 0);
  signal d_re    : std_logic;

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
  -- memoria de instrucoes
  -----------------------------------------------

  INSTRUCTION_MEMORY : mips_rom
    generic map (dataWidth => 32, addrWidth => 10)
    port map (
      addr => i_addr(11 downto 2),
      data => i_data
    );

  -----------------------------------------------
  -- memoria de dados
  -----------------------------------------------

  DATA_MEMORY : mips_ram
    generic map (dataWidth => 32, addrWidth => 32, memoryAddrWidth => 10)
    port map (
      clk      => clk,
      addr     => d_addr,
      data_in  => d_wdata,
      data_out => d_rdata,
      we       => d_we,
      reset    => reset
    );

  -----------------------------------------------
  -- debug
  -----------------------------------------------

  pc_debug   <= i_addr;
  inst_debug <= i_data;

end architecture estrutural;
