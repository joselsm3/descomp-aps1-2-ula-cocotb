-------------------------------------------------
-- Toplevel do MIPS simplificado (single-cycle, somente word)
--
-- Liga todos os componentes do datapath:
--
--   mips_pc_reg         -> PC
--   ULA (control=000)   -> somador PC+4
--   mips_rom            -> memoria de instrucoes (10 bits de endereco)
--   mips_mux2 (5 bits)  -> rd_src: escolhe W_addr do banco
--   mips_reg_file       -> banco de registradores 32x32
--   mips_sign_extender  -> extensao de sinal do imediato
--   ULA (control=000)   -> somador de branch (PC+4 + imm<<2)
--   mips_mux4           -> alu_src2: entrada B da ULA principal
--   ULA                 -> ULA principal
--   mips_ram            -> memoria de dados
--   mips_mux2 (32 bits) -> mem_read: escolhe W_data do banco
--   mips_mux4           -> control_type: escolhe o nextPC
--   mips_decoder        -> unidade de controle
--
-- Os dois somadores reaproveitam a entidade ULA deste repo com
-- control = "000" (ADD), em vez de uma entidade de somador nova.
--
-- O decoder gera byte_we, mas a mips_ram desta versao nao tem essa
-- porta (o processador so acessa word), logo o sinal e declarado e
-- ligado ao decoder, mas fica sem destino.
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

  -----------------------------------------------
  -- declaracao dos componentes
  -----------------------------------------------

  component mips_pc_reg is
    generic (dataWidth : natural := 32);
    port (
      clk    : in  std_logic;
      reset  : in  std_logic;
      enable : in  std_logic;
      D      : in  std_logic_vector(dataWidth-1 downto 0);
      Q      : out std_logic_vector(dataWidth-1 downto 0)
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
      word_we  : in  std_logic;
      reset    : in  std_logic
    );
  end component;

  component mips_reg_file is
    generic (dataWidth : natural := 32; addrWidth : natural := 5);
    port (
      clk    : in  std_logic;
      reset  : in  std_logic;
      A_addr : in  std_logic_vector(addrWidth-1 downto 0);
      B_addr : in  std_logic_vector(addrWidth-1 downto 0);
      W_addr : in  std_logic_vector(addrWidth-1 downto 0);
      W_en   : in  std_logic;
      W_data : in  std_logic_vector(dataWidth-1 downto 0);
      A_data : out std_logic_vector(dataWidth-1 downto 0);
      B_data : out std_logic_vector(dataWidth-1 downto 0)
    );
  end component;

  component mips_sign_extender is
    generic (inWidth : natural := 16; outWidth : natural := 32);
    port (
      data_in  : in  std_logic_vector(inWidth-1 downto 0);
      data_out : out std_logic_vector(outWidth-1 downto 0)
    );
  end component;

  component mips_mux2 is
    generic (dataWidth : natural := 32);
    port (
      sel      : in  std_logic;
      data_in0 : in  std_logic_vector(dataWidth-1 downto 0);
      data_in1 : in  std_logic_vector(dataWidth-1 downto 0);
      data_out : out std_logic_vector(dataWidth-1 downto 0)
    );
  end component;

  component mips_mux4 is
    generic (dataWidth : natural := 32);
    port (
      sel      : in  std_logic_vector(1 downto 0);
      data_in0 : in  std_logic_vector(dataWidth-1 downto 0);
      data_in1 : in  std_logic_vector(dataWidth-1 downto 0);
      data_in2 : in  std_logic_vector(dataWidth-1 downto 0);
      data_in3 : in  std_logic_vector(dataWidth-1 downto 0);
      data_out : out std_logic_vector(dataWidth-1 downto 0)
    );
  end component;

  component ULA is
    port (
      A             : in  std_logic_vector(31 downto 0);
      B             : in  std_logic_vector(31 downto 0);
      control       : in  std_logic_vector(2 downto 0);
      result        : out std_logic_vector(31 downto 0);
      flag_neg      : out std_logic;
      flag_zero     : out std_logic;
      flag_overflow : out std_logic
    );
  end component;

  component mips_decoder is
    port (
      opcode       : in  std_logic_vector(5 downto 0);
      funct        : in  std_logic_vector(5 downto 0);
      zero         : in  std_logic;
      alu_op       : out std_logic_vector(2 downto 0);
      write_enable : out std_logic;
      rd_src       : out std_logic;
      alu_src2     : out std_logic_vector(1 downto 0);
      control_type : out std_logic_vector(1 downto 0);
      word_we      : out std_logic;
      byte_we      : out std_logic;
      mem_read     : out std_logic;
      except       : out std_logic
    );
  end component;

  -----------------------------------------------
  -- sinais internos
  -----------------------------------------------

  constant ALU_ADD : std_logic_vector(2 downto 0) := "000";
  constant FOUR    : std_logic_vector(31 downto 0) := x"00000004";

  -- caminho do PC
  signal pc            : std_logic_vector(31 downto 0);
  signal pc_plus4      : std_logic_vector(31 downto 0);
  signal branch_addr   : std_logic_vector(31 downto 0);
  signal branch_target : std_logic_vector(31 downto 0);
  signal jump_target   : std_logic_vector(31 downto 0);
  signal next_pc       : std_logic_vector(31 downto 0);

  -- instrucao e seus campos
  signal inst   : std_logic_vector(31 downto 0);
  signal opcode : std_logic_vector(5 downto 0);
  signal rs     : std_logic_vector(4 downto 0);
  signal rt     : std_logic_vector(4 downto 0);
  signal rd     : std_logic_vector(4 downto 0);
  signal imm16  : std_logic_vector(15 downto 0);
  signal funct  : std_logic_vector(5 downto 0);
  signal target : std_logic_vector(25 downto 0);

  -- banco de registradores
  signal w_addr : std_logic_vector(4 downto 0);
  signal w_data : std_logic_vector(31 downto 0);
  signal a_data : std_logic_vector(31 downto 0);
  signal b_data : std_logic_vector(31 downto 0);

  -- imediatos
  signal imm_sign : std_logic_vector(31 downto 0);
  signal imm_zero : std_logic_vector(31 downto 0);

  -- ULA principal
  signal alu_b    : std_logic_vector(31 downto 0);
  signal alu_out  : std_logic_vector(31 downto 0);
  signal alu_zero : std_logic;

  -- memoria de dados
  signal mem_data_out : std_logic_vector(31 downto 0);

  -- sinais de controle
  signal alu_op       : std_logic_vector(2 downto 0);
  signal write_enable : std_logic;
  signal rd_src       : std_logic;
  signal alu_src2     : std_logic_vector(1 downto 0);
  signal control_type : std_logic_vector(1 downto 0);
  signal word_we      : std_logic;
  signal byte_we      : std_logic;
  signal mem_read     : std_logic;

  -- auxiliares para os muxes de 5 bits (precisam de vetor)
  signal rd_as_vec : std_logic_vector(4 downto 0);
  signal rt_as_vec : std_logic_vector(4 downto 0);

begin

  -----------------------------------------------
  -- PC e calculo do proximo endereco
  -----------------------------------------------

  PC_REGISTER : mips_pc_reg
    generic map (dataWidth => 32)
    port map (
      clk    => clk,
      reset  => reset,
      enable => '1',          -- single-cycle: o PC avanca sempre
      D      => next_pc,
      Q      => pc
    );

  -- somador PC+4, reaproveitando a ULA em modo ADD
  PC_PLUS4_ADD : ULA
    port map (
      A             => pc,
      B             => FOUR,
      control       => ALU_ADD,
      result        => pc_plus4,
      flag_neg      => open,
      flag_zero     => open,
      flag_overflow => open
    );

  -- BranchAddr = imediato com sinal deslocado 2 bits a esquerda
  branch_addr <= imm_sign(29 downto 0) & "00";

  BRANCH_ADD : ULA
    port map (
      A             => pc_plus4,
      B             => branch_addr,
      control       => ALU_ADD,
      result        => branch_target,
      flag_neg      => open,
      flag_zero     => open,
      flag_overflow => open
    );

  -- endereco de jump: 4 bits altos do PC+4, os 26 bits do campo
  -- target e dois zeros no final
  jump_target <= pc_plus4(31 downto 28) & target & "00";

  -- mux control_type: escolhe de onde vem o nextPC
  NEXT_PC_MUX : mips_mux4
    generic map (dataWidth => 32)
    port map (
      sel      => control_type,
      data_in0 => pc_plus4,       -- 00 sequencial
      data_in1 => branch_target,  -- 01 branch
      data_in2 => jump_target,    -- 10 jump
      data_in3 => a_data,         -- 11 jr
      data_out => next_pc
    );

  -----------------------------------------------
  -- memoria de instrucoes
  -----------------------------------------------

  -- a ROM tem 10 bits de endereco e e enderecada por palavra,
  -- por isso usamos PC(11 downto 2)
  INSTRUCTION_MEMORY : mips_rom
    generic map (dataWidth => 32, addrWidth => 10)
    port map (
      addr => pc(11 downto 2),
      data => inst
    );

  -- campos da instrucao
  opcode <= inst(31 downto 26);
  rs     <= inst(25 downto 21);
  rt     <= inst(20 downto 16);
  rd     <= inst(15 downto 11);
  imm16  <= inst(15 downto 0);
  funct  <= inst(5 downto 0);
  target <= inst(25 downto 0);

  rd_as_vec <= rd;
  rt_as_vec <= rt;

  -----------------------------------------------
  -- banco de registradores
  -----------------------------------------------

  -- mux rd_src: 0 = rd (R-type), 1 = rt (I-type)
  RD_SRC_MUX : mips_mux2
    generic map (dataWidth => 5)
    port map (
      sel      => rd_src,
      data_in0 => rd_as_vec,
      data_in1 => rt_as_vec,
      data_out => w_addr
    );

  REGISTER_FILE : mips_reg_file
    generic map (dataWidth => 32, addrWidth => 5)
    port map (
      clk    => clk,
      reset  => reset,
      A_addr => rs,
      B_addr => rt,
      W_addr => w_addr,
      W_en   => write_enable,
      W_data => w_data,
      A_data => a_data,
      B_data => b_data
    );

  -----------------------------------------------
  -- imediatos
  -----------------------------------------------

  SIGN_EXTENDER : mips_sign_extender
    generic map (inWidth => 16, outWidth => 32)
    port map (
      data_in  => imm16,
      data_out => imm_sign
    );

  -- extensao com zero, usada pelas instrucoes logicas imediatas
  imm_zero <= x"0000" & imm16;

  -----------------------------------------------
  -- ULA principal
  -----------------------------------------------

  -- mux alu_src2: 00 = B_data, 01 = imm com sinal, 10 = imm com zero
  ALU_SRC2_MUX : mips_mux4
    generic map (dataWidth => 32)
    port map (
      sel      => alu_src2,
      data_in0 => b_data,
      data_in1 => imm_sign,
      data_in2 => imm_zero,
      data_in3 => imm_zero,   -- "11" nao e usado pelo decoder
      data_out => alu_b
    );

  MAIN_ALU : ULA
    port map (
      A             => a_data,
      B             => alu_b,
      control       => alu_op,
      result        => alu_out,
      flag_neg      => open,
      flag_zero     => alu_zero,
      flag_overflow => open
    );

  -----------------------------------------------
  -- memoria de dados
  -----------------------------------------------

  -- a RAM recebe o endereco de byte completo e descarta
  -- internamente os 2 bits menos significativos
  DATA_MEMORY : mips_ram
    generic map (dataWidth => 32, addrWidth => 32, memoryAddrWidth => 10)
    port map (
      clk      => clk,
      addr     => alu_out,
      data_in  => b_data,
      data_out => mem_data_out,
      word_we  => word_we,
      reset    => reset
    );

  -- mux mem_read: 0 = saida da ULA, 1 = dado lido da memoria
  MEM_READ_MUX : mips_mux2
    generic map (dataWidth => 32)
    port map (
      sel      => mem_read,
      data_in0 => alu_out,
      data_in1 => mem_data_out,
      data_out => w_data
    );

  -----------------------------------------------
  -- unidade de controle
  -----------------------------------------------

  INSTRUCTION_DECODER : mips_decoder
    port map (
      opcode       => opcode,
      funct        => funct,
      zero         => alu_zero,
      alu_op       => alu_op,
      write_enable => write_enable,
      rd_src       => rd_src,
      alu_src2     => alu_src2,
      control_type => control_type,
      word_we      => word_we,
      byte_we      => byte_we,
      mem_read     => mem_read,
      except       => except
    );

  -----------------------------------------------
  -- debug
  -----------------------------------------------

  pc_debug   <= pc;
  inst_debug <= inst;

end architecture estrutural;
