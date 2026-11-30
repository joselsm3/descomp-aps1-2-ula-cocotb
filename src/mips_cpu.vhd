-------------------------------------------------
-- Core do MIPS single-cycle
--
-- Este e o processador propriamente dito. Ele NAO contem memorias:
-- expoe um barramento de instrucao e um barramento de dados, e quem
-- instancia (mips_word_toplevel, ou o toplevel da FPGA) decide o que
-- pendurar neles.
--
-- POR QUE AS MEMORIAS FICAM DE FORA
--
--   1. Testabilidade. Com o barramento exposto, o teste cocotb
--      alimenta cada instrucao direto do Python e modela a memoria em
--      Python. Isso permite um teste por instrucao sem remontar e
--      recompilar um programa a cada caso.
--
--   2. Conceito A. O periferico memory-mapped (UART) precisa de um
--      decodificador de enderecos escolhendo entre RAM e periferico.
--      Esse decodificador mora fora do core, exatamente neste
--      barramento de dados.
--
-- BARRAMENTO DE INSTRUCAO
--   i_addr  endereco de BYTE da instrucao (o PC)
--   i_data  instrucao lida, combinacional no mesmo ciclo
--
-- BARRAMENTO DE DADOS
--   d_addr   endereco de BYTE (saida da ULA)
--   d_wdata  dado a escrever
--   d_rdata  dado lido
--   d_we     byte enables, um bit por byte (sb/sh escrevem parcial)
--   d_re     indica leitura (usado pelo decodificador de enderecos)
--
-- A RAM deste projeto le na borda de descida, entao d_rdata fica
-- valido na segunda metade do ciclo -- a tempo da borda de subida que
-- escreve no banco de registradores. lw continua custando um ciclo.
--
-- ESTRUTURA (conceito C)
--
--   mips_pc_reg         -> PC
--   ULA (control=0000)  -> somador PC+4
--   ULA (control=0000)  -> somador de branch (PC+4 + imm<<2)
--   mips_mux4           -> control_type: escolhe o nextPC
--   mips_mux4 (5 bits)  -> reg_dst: escolhe o registrador destino
--   mips_reg_file       -> banco de registradores 32x32
--   mips_sign_extender  -> extensao de sinal do imediato
--   mips_mux2           -> alu_src_a: A_data ou shamt
--   mips_mux4           -> alu_src_b: entrada B da ULA
--   ULA                 -> ULA principal
--   mips_mux4           -> w_data_src: o que escrever no banco
--   mips_decoder        -> unidade de controle
--
-- Os dois somadores reaproveitam a entidade ULA com control = "0000"
-- (ADD), em vez de uma entidade de somador nova.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity mips_cpu is
  port (
    clk    : in  std_logic;
    reset  : in  std_logic;

    -- barramento de instrucao
    i_addr : out std_logic_vector(31 downto 0);
    i_data : in  std_logic_vector(31 downto 0);

    -- barramento de dados
    d_addr  : out std_logic_vector(31 downto 0);
    d_wdata : out std_logic_vector(31 downto 0);
    d_rdata : in  std_logic_vector(31 downto 0);
    d_we    : out std_logic_vector(3 downto 0);
    d_re    : out std_logic;

    -- instrucao nao reconhecida
    except : out std_logic
  );
end entity mips_cpu;

-------------------------------------------------

architecture estrutural of mips_cpu is

  -----------------------------------------------
  -- componentes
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
      control       : in  std_logic_vector(3 downto 0);
      result        : out std_logic_vector(31 downto 0);
      flag_neg      : out std_logic;
      flag_zero     : out std_logic;
      flag_overflow : out std_logic
    );
  end component;

  component mips_store_align is
    port (
      data_in  : in  std_logic_vector(31 downto 0);
      offset   : in  std_logic_vector(1 downto 0);
      size     : in  std_logic_vector(1 downto 0);
      store_en : in  std_logic;
      data_out : out std_logic_vector(31 downto 0);
      we       : out std_logic_vector(3 downto 0)
    );
  end component;

  component mips_load_extend is
    port (
      data_in   : in  std_logic_vector(31 downto 0);
      offset    : in  std_logic_vector(1 downto 0);
      size      : in  std_logic_vector(1 downto 0);
      is_signed : in  std_logic;
      data_out  : out std_logic_vector(31 downto 0)
    );
  end component;

  component mips_branch_unit is
    port (
      cond      : in  std_logic_vector(2 downto 0);
      is_branch : in  std_logic;
      zero      : in  std_logic;
      rs_data   : in  std_logic_vector(31 downto 0);
      taken     : out std_logic
    );
  end component;

  component mips_hilo is
    port (
      clk         : in  std_logic;
      reset       : in  std_logic;
      a           : in  std_logic_vector(31 downto 0);
      b           : in  std_logic_vector(31 downto 0);
      mult_en     : in  std_logic;
      mult_signed : in  std_logic;
      hi_we       : in  std_logic;
      lo_we       : in  std_logic;
      wdata       : in  std_logic_vector(31 downto 0);
      hi_out      : out std_logic_vector(31 downto 0);
      lo_out      : out std_logic_vector(31 downto 0)
    );
  end component;

  component mips_decoder is
    port (
      opcode       : in  std_logic_vector(5 downto 0);
      funct        : in  std_logic_vector(5 downto 0);
      rt           : in  std_logic_vector(4 downto 0);
      alu_op       : out std_logic_vector(3 downto 0);
      alu_src_a    : out std_logic;
      alu_src_b    : out std_logic_vector(1 downto 0);
      reg_dst      : out std_logic_vector(1 downto 0);
      w_data_src   : out std_logic_vector(1 downto 0);
      write_enable : out std_logic;
      control_type : out std_logic_vector(1 downto 0);
      branch_cond  : out std_logic_vector(2 downto 0);
      is_branch    : out std_logic;
      mem_write    : out std_logic;
      mem_read     : out std_logic;
      mem_size     : out std_logic_vector(1 downto 0);
      mem_signed   : out std_logic;
      hilo_sel     : out std_logic;
      mult_en      : out std_logic;
      mult_signed  : out std_logic;
      hi_we        : out std_logic;
      lo_we        : out std_logic;
      except       : out std_logic
    );
  end component;

  -----------------------------------------------
  -- sinais internos
  -----------------------------------------------

  constant ALU_ADD : std_logic_vector(3 downto 0) := "0000";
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
  signal shamt  : std_logic_vector(4 downto 0);
  signal imm16  : std_logic_vector(15 downto 0);
  signal funct  : std_logic_vector(5 downto 0);
  signal target : std_logic_vector(25 downto 0);

  -- banco de registradores
  signal w_addr : std_logic_vector(4 downto 0);
  signal w_data : std_logic_vector(31 downto 0);
  signal a_data : std_logic_vector(31 downto 0);
  signal b_data : std_logic_vector(31 downto 0);

  -- constantes de endereco de registrador, para o mux de 5 bits
  constant REG_RA   : std_logic_vector(4 downto 0) := "11111";  -- $31
  constant REG_ZERO : std_logic_vector(4 downto 0) := "00000";

  -- imediatos
  signal imm_sign  : std_logic_vector(31 downto 0);
  signal imm_zero  : std_logic_vector(31 downto 0);
  signal shamt_ext : std_logic_vector(31 downto 0);

  -- ULA principal
  signal alu_a    : std_logic_vector(31 downto 0);
  signal alu_b    : std_logic_vector(31 downto 0);
  signal alu_out  : std_logic_vector(31 downto 0);
  signal alu_zero : std_logic;

  -- sinais de controle
  signal alu_op       : std_logic_vector(3 downto 0);
  signal alu_src_a    : std_logic;
  signal alu_src_b    : std_logic_vector(1 downto 0);
  signal reg_dst      : std_logic_vector(1 downto 0);
  signal w_data_src   : std_logic_vector(1 downto 0);
  signal write_enable : std_logic;
  signal control_type : std_logic_vector(1 downto 0);
  signal branch_cond  : std_logic_vector(2 downto 0);
  signal is_branch    : std_logic;
  signal branch_taken : std_logic;
  signal next_pc_sel  : std_logic_vector(1 downto 0);
  signal mem_write    : std_logic;
  signal mem_read     : std_logic;
  signal mem_size     : std_logic_vector(1 downto 0);
  signal mem_signed   : std_logic;
  signal hilo_sel     : std_logic;
  signal mult_en      : std_logic;
  signal mult_signed  : std_logic;
  signal hi_we        : std_logic;
  signal lo_we        : std_logic;
  signal hi_data      : std_logic_vector(31 downto 0);
  signal lo_data      : std_logic_vector(31 downto 0);
  signal hilo_data    : std_logic_vector(31 downto 0);

  -- dados ja alinhados / estendidos do acesso a memoria
  signal store_data : std_logic_vector(31 downto 0);
  signal load_data  : std_logic_vector(31 downto 0);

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

  -- endereco de jump: 4 bits altos do PC+4, os 26 bits do campo target
  -- e dois zeros no final
  jump_target <= pc_plus4(31 downto 28) & target & "00";

  -- A condicao do branch sai de um bloco proprio (conceito B: alem de
  -- beq/bne existem bltz, bgez, blez e bgtz). O decoder diz QUAL
  -- comparacao fazer; a unidade diz se ela e verdadeira.
  BRANCH_UNIT : mips_branch_unit
    port map (
      cond      => branch_cond,
      is_branch => is_branch,
      zero      => alu_zero,
      rs_data   => a_data,
      taken     => branch_taken
    );

  -- Para um branch, o decoder deixa control_type em CT_NEXT e quem
  -- promove para CT_BRANCH e a condicao avaliada aqui.
  next_pc_sel <= "01" when branch_taken = '1' else control_type;

  NEXT_PC_MUX : mips_mux4
    generic map (dataWidth => 32)
    port map (
      sel      => next_pc_sel,
      data_in0 => pc_plus4,       -- 00 sequencial
      data_in1 => branch_target,  -- 01 branch tomado
      data_in2 => jump_target,    -- 10 jump / jal
      data_in3 => a_data,         -- 11 jr
      data_out => next_pc
    );

  -----------------------------------------------
  -- barramento de instrucao
  -----------------------------------------------

  i_addr <= pc;
  inst   <= i_data;

  -- campos da instrucao
  opcode <= inst(31 downto 26);
  rs     <= inst(25 downto 21);
  rt     <= inst(20 downto 16);
  rd     <= inst(15 downto 11);
  shamt  <= inst(10 downto 6);
  imm16  <= inst(15 downto 0);
  funct  <= inst(5 downto 0);
  target <= inst(25 downto 0);

  -----------------------------------------------
  -- banco de registradores
  -----------------------------------------------

  -- mux reg_dst: 00 = rd (R-type), 01 = rt (I-type), 10 = $31 (jal)
  REG_DST_MUX : mips_mux4
    generic map (dataWidth => 5)
    port map (
      sel      => reg_dst,
      data_in0 => rd,
      data_in1 => rt,
      data_in2 => REG_RA,
      data_in3 => REG_ZERO,   -- "11" nao e usado pelo decoder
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

  -- extensao com zero, usada pelas instrucoes logicas imediatas e lui
  imm_zero <= x"0000" & imm16;

  -- shamt estendido com zero, usado por sll/srl/sra
  shamt_ext <= (31 downto 5 => '0') & shamt;

  -----------------------------------------------
  -- ULA principal
  -----------------------------------------------

  -- mux alu_src_a: 0 = A_data (rs), 1 = shamt
  -- Os deslocamentos sao a unica familia que nao usa rs como entrada A.
  ALU_SRC_A_MUX : mips_mux2
    generic map (dataWidth => 32)
    port map (
      sel      => alu_src_a,
      data_in0 => a_data,
      data_in1 => shamt_ext,
      data_out => alu_a
    );

  -- mux alu_src_b: 00 = B_data, 01 = imm com sinal, 10 = imm com zero
  ALU_SRC_B_MUX : mips_mux4
    generic map (dataWidth => 32)
    port map (
      sel      => alu_src_b,
      data_in0 => b_data,
      data_in1 => imm_sign,
      data_in2 => imm_zero,
      data_in3 => imm_zero,   -- "11" nao e usado pelo decoder
      data_out => alu_b
    );

  MAIN_ALU : ULA
    port map (
      A             => alu_a,
      B             => alu_b,
      control       => alu_op,
      result        => alu_out,
      flag_neg      => open,
      flag_zero     => alu_zero,
      flag_overflow => open
    );

  -----------------------------------------------
  -- barramento de dados
  -----------------------------------------------

  d_addr <= alu_out;
  d_re   <= mem_read;

  -- sb/sh escrevem so parte da palavra: o alinhador replica o dado nas
  -- faixas possiveis e produz os byte enables que selecionam a certa
  STORE_ALIGN : mips_store_align
    port map (
      data_in  => b_data,
      offset   => alu_out(1 downto 0),
      size     => mem_size,
      store_en => mem_write,
      data_out => store_data,
      we       => d_we
    );

  d_wdata <= store_data;

  -- lb/lh/lbu/lhu recortam da palavra lida o byte ou a halfword
  -- enderecados e estendem para 32 bits, com sinal ou com zero
  LOAD_EXTEND : mips_load_extend
    port map (
      data_in   => d_rdata,
      offset    => alu_out(1 downto 0),
      size      => mem_size,
      is_signed => mem_signed,
      data_out  => load_data
    );

  -----------------------------------------------
  -- escrita no banco de registradores
  -----------------------------------------------

  -- mux w_data_src: 00 = ULA, 01 = memoria, 10 = PC+4 (jal)
  W_DATA_MUX : mips_mux4
    generic map (dataWidth => 32)
    port map (
      sel      => w_data_src,
      data_in0 => alu_out,
      data_in1 => load_data,
      data_in2 => pc_plus4,
      data_in3 => hilo_data,  -- 11 HI ou LO (mfhi / mflo)
      data_out => w_data
    );

  -----------------------------------------------
  -- HI / LO e multiplicador (conceito B+)
  -----------------------------------------------

  HI_LO : mips_hilo
    port map (
      clk         => clk,
      reset       => reset,
      a           => a_data,      -- rs
      b           => b_data,      -- rt
      mult_en     => mult_en,
      mult_signed => mult_signed,
      hi_we       => hi_we,
      lo_we       => lo_we,
      wdata       => a_data,      -- mthi/mtlo gravam rs
      hi_out      => hi_data,
      lo_out      => lo_data
    );

  -- mfhi escolhe HI, mflo escolhe LO
  hilo_data <= hi_data when hilo_sel = '1' else lo_data;

  -----------------------------------------------
  -- unidade de controle
  -----------------------------------------------

  INSTRUCTION_DECODER : mips_decoder
    port map (
      opcode       => opcode,
      funct        => funct,
      rt           => rt,
      alu_op       => alu_op,
      alu_src_a    => alu_src_a,
      alu_src_b    => alu_src_b,
      reg_dst      => reg_dst,
      w_data_src   => w_data_src,
      write_enable => write_enable,
      control_type => control_type,
      branch_cond  => branch_cond,
      is_branch    => is_branch,
      mem_write    => mem_write,
      mem_read     => mem_read,
      mem_size     => mem_size,
      mem_signed   => mem_signed,
      hilo_sel     => hilo_sel,
      mult_en      => mult_en,
      mult_signed  => mult_signed,
      hi_we        => hi_we,
      lo_we        => lo_we,
      except       => except
    );

end architecture estrutural;
