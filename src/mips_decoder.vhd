-------------------------------------------------
-- Decodificador de instrucoes / unidade de controle do MIPS
--
-- Puramente combinacional. Recebe opcode, funct e a flag zero da ULA e
-- gera todos os sinais de controle do datapath.
--
-- Cobre as 28 instrucoes do conceito C.
--
-- CODIFICACAO DE alu_op (igual ao control da ULA, 4 bits)
--   0000 ADD   0001 SUB   0100 AND   0101 OR    0110 NOR   0111 XOR
--   1000 SLT   1001 SLTU  1010 SLL   1011 SRL   1100 SRA   1101 LUI
--   1110 PASSB
--
-- SELETORES DO DATAPATH
--   alu_src_a    0  = A_data (rs)         1  = shamt estendido com zero
--   alu_src_b    00 = B_data (rt)         01 = imediato com sinal
--                10 = imediato com zero
--   reg_dst      00 = rd (15..11)         01 = rt (20..16)
--                10 = $31 (jal)
--   w_data_src   00 = saida da ULA        01 = dado lido da memoria
--                10 = PC+4 (jal)
--   control_type 00 = PC+4                01 = branch tomado
--                10 = jump                11 = jr
--
-- NOTA SOBRE OS DESLOCAMENTOS
-- A ULA desloca o dado que chega por B pela quantidade que chega em
-- A(4 downto 0). Por isso sll/srl/sra usam alu_src_a = 1 (shamt) e
-- alu_src_b = 00 (rt): o datapath e que monta os operandos.
--
-- NOTA SOBRE A EXTENSAO DO IMEDIATO
--   addi, addiu, slti, sltiu, lw, sw -> extensao de SINAL
--   andi, ori, xori                  -> extensao com ZERO
--   lui                              -> o imediato vai para B e a ULA
--                                       o reposiciona (alu_op = LUI)
--
-- NOTA SOBRE beq/bne
-- alu_op e SUB nos dois casos, e alu_src_b = 00, porque a comparacao e
-- entre rs e rt; o imediato vai para o somador de branch, nao para a
-- ULA. So control_type depende de zero, entao nao se forma laco
-- combinacional zero -> alu_op -> ULA -> zero.
--
-- As variantes "u" (addu, addiu, subu, sltu, sltiu) sao identicas as
-- com sinal neste processador: a diferenca no MIPS real e so a excecao
-- de overflow, que nao e implementada aqui. sltu/sltiu, porem, sao
-- DE VERDADE diferentes de slt/slti, porque mudam a comparacao.
--
-- Qualquer opcode (ou funct de R-type) fora da lista levanta
-- except = '1' e mantem todos os demais sinais inertes.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity mips_decoder is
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
end entity mips_decoder;

-------------------------------------------------

architecture RTL of mips_decoder is

  -- opcodes
  constant OP_RTYPE : std_logic_vector(5 downto 0) := "000000";
  constant OP_J     : std_logic_vector(5 downto 0) := "000010";
  constant OP_JAL   : std_logic_vector(5 downto 0) := "000011";
  constant OP_BEQ   : std_logic_vector(5 downto 0) := "000100";
  constant OP_BNE   : std_logic_vector(5 downto 0) := "000101";
  constant OP_BLEZ  : std_logic_vector(5 downto 0) := "000110";
  constant OP_BGTZ  : std_logic_vector(5 downto 0) := "000111";
  constant OP_REGIMM: std_logic_vector(5 downto 0) := "000001";
  constant OP_ADDI  : std_logic_vector(5 downto 0) := "001000";
  constant OP_ADDIU : std_logic_vector(5 downto 0) := "001001";
  constant OP_SLTI  : std_logic_vector(5 downto 0) := "001010";
  constant OP_SLTIU : std_logic_vector(5 downto 0) := "001011";
  constant OP_ANDI  : std_logic_vector(5 downto 0) := "001100";
  constant OP_ORI   : std_logic_vector(5 downto 0) := "001101";
  constant OP_XORI  : std_logic_vector(5 downto 0) := "001110";
  constant OP_LUI   : std_logic_vector(5 downto 0) := "001111";
  constant OP_LB    : std_logic_vector(5 downto 0) := "100000";
  constant OP_LH    : std_logic_vector(5 downto 0) := "100001";
  constant OP_LW    : std_logic_vector(5 downto 0) := "100011";
  constant OP_LBU   : std_logic_vector(5 downto 0) := "100100";
  constant OP_LHU   : std_logic_vector(5 downto 0) := "100101";
  constant OP_SB    : std_logic_vector(5 downto 0) := "101000";
  constant OP_SH    : std_logic_vector(5 downto 0) := "101001";
  constant OP_SW    : std_logic_vector(5 downto 0) := "101011";

  -- campo funct das instrucoes R-type
  constant FN_SLL  : std_logic_vector(5 downto 0) := "000000";
  constant FN_SRL  : std_logic_vector(5 downto 0) := "000010";
  constant FN_SRA  : std_logic_vector(5 downto 0) := "000011";
  constant FN_JR   : std_logic_vector(5 downto 0) := "001000";
  constant FN_JALR : std_logic_vector(5 downto 0) := "001001";
  constant FN_SLLV : std_logic_vector(5 downto 0) := "000100";
  constant FN_SRLV : std_logic_vector(5 downto 0) := "000110";
  constant FN_SRAV : std_logic_vector(5 downto 0) := "000111";
  constant FN_MFHI : std_logic_vector(5 downto 0) := "010000";
  constant FN_MTHI : std_logic_vector(5 downto 0) := "010001";
  constant FN_MFLO : std_logic_vector(5 downto 0) := "010010";
  constant FN_MTLO : std_logic_vector(5 downto 0) := "010011";
  constant FN_MULT : std_logic_vector(5 downto 0) := "011000";
  constant FN_MULTU: std_logic_vector(5 downto 0) := "011001";
  constant FN_ADD  : std_logic_vector(5 downto 0) := "100000";
  constant FN_ADDU : std_logic_vector(5 downto 0) := "100001";
  constant FN_SUB  : std_logic_vector(5 downto 0) := "100010";
  constant FN_SUBU : std_logic_vector(5 downto 0) := "100011";
  constant FN_AND  : std_logic_vector(5 downto 0) := "100100";
  constant FN_OR   : std_logic_vector(5 downto 0) := "100101";
  constant FN_XOR  : std_logic_vector(5 downto 0) := "100110";
  constant FN_NOR  : std_logic_vector(5 downto 0) := "100111";
  constant FN_SLT  : std_logic_vector(5 downto 0) := "101010";
  constant FN_SLTU : std_logic_vector(5 downto 0) := "101011";

  -- control da ULA
  constant ALU_ADD   : std_logic_vector(3 downto 0) := "0000";
  constant ALU_SUB   : std_logic_vector(3 downto 0) := "0001";
  constant ALU_AND   : std_logic_vector(3 downto 0) := "0100";
  constant ALU_OR    : std_logic_vector(3 downto 0) := "0101";
  constant ALU_NOR   : std_logic_vector(3 downto 0) := "0110";
  constant ALU_XOR   : std_logic_vector(3 downto 0) := "0111";
  constant ALU_SLT   : std_logic_vector(3 downto 0) := "1000";
  constant ALU_SLTU  : std_logic_vector(3 downto 0) := "1001";
  constant ALU_SLL   : std_logic_vector(3 downto 0) := "1010";
  constant ALU_SRL   : std_logic_vector(3 downto 0) := "1011";
  constant ALU_SRA   : std_logic_vector(3 downto 0) := "1100";
  constant ALU_LUI   : std_logic_vector(3 downto 0) := "1101";

  -- control_type
  constant CT_NEXT   : std_logic_vector(1 downto 0) := "00";
  constant CT_BRANCH : std_logic_vector(1 downto 0) := "01";
  constant CT_JUMP   : std_logic_vector(1 downto 0) := "10";
  constant CT_JR     : std_logic_vector(1 downto 0) := "11";

  -- alu_src_a
  constant SRCA_ADATA : std_logic := '0';
  constant SRCA_SHAMT : std_logic := '1';

  -- alu_src_b
  constant SRCB_BDATA     : std_logic_vector(1 downto 0) := "00";
  constant SRCB_IMM_SIGN  : std_logic_vector(1 downto 0) := "01";
  constant SRCB_IMM_ZERO  : std_logic_vector(1 downto 0) := "10";

  -- reg_dst
  constant DST_RD  : std_logic_vector(1 downto 0) := "00";
  constant DST_RT  : std_logic_vector(1 downto 0) := "01";
  constant DST_RA  : std_logic_vector(1 downto 0) := "10";

  -- branch_cond (ver mips_branch_unit.vhd)
  constant C_BEQ  : std_logic_vector(2 downto 0) := "000";
  constant C_BNE  : std_logic_vector(2 downto 0) := "001";
  constant C_BLTZ : std_logic_vector(2 downto 0) := "010";
  constant C_BGEZ : std_logic_vector(2 downto 0) := "011";
  constant C_BLEZ : std_logic_vector(2 downto 0) := "100";
  constant C_BGTZ : std_logic_vector(2 downto 0) := "101";

  -- campo rt que distingue as instrucoes REGIMM
  constant RT_BLTZ : std_logic_vector(4 downto 0) := "00000";
  constant RT_BGEZ : std_logic_vector(4 downto 0) := "00001";

  -- mem_size
  constant SZ_BYTE : std_logic_vector(1 downto 0) := "00";
  constant SZ_HALF : std_logic_vector(1 downto 0) := "01";
  constant SZ_WORD : std_logic_vector(1 downto 0) := "10";

  -- w_data_src
  constant WD_ALU    : std_logic_vector(1 downto 0) := "00";
  constant WD_MEM    : std_logic_vector(1 downto 0) := "01";
  constant WD_PC4    : std_logic_vector(1 downto 0) := "10";
  constant WD_HILO   : std_logic_vector(1 downto 0) := "11";

begin

  process (opcode, funct, rt)

    -- escreve num registrador com o resultado da ULA, destino rd
    procedure r_type_alu(constant op : in std_logic_vector(3 downto 0)) is
    begin
      alu_op       <= op;
      write_enable <= '1';
      reg_dst      <= DST_RD;
      alu_src_a    <= SRCA_ADATA;
      alu_src_b    <= SRCB_BDATA;
    end procedure;

    -- deslocamento por shamt: a quantidade vem do campo shamt, nao de rs
    procedure shift_imm(constant op : in std_logic_vector(3 downto 0)) is
    begin
      alu_op       <= op;
      write_enable <= '1';
      reg_dst      <= DST_RD;
      alu_src_a    <= SRCA_SHAMT;
      alu_src_b    <= SRCB_BDATA;
    end procedure;

    -- instrucao com imediato: destino rt
    procedure i_type_alu(constant op  : in std_logic_vector(3 downto 0);
                         constant src : in std_logic_vector(1 downto 0)) is
    begin
      alu_op       <= op;
      write_enable <= '1';
      reg_dst      <= DST_RT;
      alu_src_a    <= SRCA_ADATA;
      alu_src_b    <= src;
    end procedure;

    -- branch: a ULA subtrai rs - rt (so beq/bne usam o resultado),
    -- e a mips_branch_unit decide se o desvio e tomado
    procedure do_branch(constant c : in std_logic_vector(2 downto 0)) is
    begin
      alu_op      <= ALU_SUB;
      alu_src_a   <= SRCA_ADATA;
      alu_src_b   <= SRCB_BDATA;
      branch_cond <= c;
      is_branch   <= '1';
    end procedure;

    -- deslocamento variavel: a quantidade vem de rs, nao do shamt.
    -- A ULA ja desloca B por A(4 downto 0), entao basta mandar rs em A.
    procedure shift_var(constant op : in std_logic_vector(3 downto 0)) is
    begin
      alu_op       <= op;
      write_enable <= '1';
      reg_dst      <= DST_RD;
      alu_src_a    <= SRCA_ADATA;   -- rs = quantidade
      alu_src_b    <= SRCB_BDATA;   -- rt = dado
    end procedure;

    -- load: endereco = rs + imediato com sinal, destino rt
    procedure do_load(constant sz  : in std_logic_vector(1 downto 0);
                      constant sgn : in std_logic) is
    begin
      alu_op       <= ALU_ADD;
      write_enable <= '1';
      reg_dst      <= DST_RT;
      alu_src_a    <= SRCA_ADATA;
      alu_src_b    <= SRCB_IMM_SIGN;
      w_data_src   <= WD_MEM;
      mem_read     <= '1';
      mem_size     <= sz;
      mem_signed   <= sgn;
    end procedure;

    -- store: endereco = rs + imediato com sinal, dado e B_data
    procedure do_store(constant sz : in std_logic_vector(1 downto 0)) is
    begin
      alu_op       <= ALU_ADD;
      write_enable <= '0';
      alu_src_a    <= SRCA_ADATA;
      alu_src_b    <= SRCB_IMM_SIGN;
      mem_write    <= '1';
      mem_size     <= sz;
    end procedure;

  begin

    -- valores inertes: cada instrucao so sobrescreve o que precisa
    alu_op       <= ALU_ADD;
    alu_src_a    <= SRCA_ADATA;
    alu_src_b    <= SRCB_BDATA;
    reg_dst      <= DST_RD;
    w_data_src   <= WD_ALU;
    write_enable <= '0';
    control_type <= CT_NEXT;
    branch_cond  <= C_BEQ;
    is_branch    <= '0';
    mem_write    <= '0';
    mem_read     <= '0';
    mem_size     <= SZ_WORD;
    mem_signed   <= '0';
    mult_en      <= '0';
    mult_signed  <= '0';
    hi_we        <= '0';
    lo_we        <= '0';
    hilo_sel     <= '0';
    except       <= '0';

    case opcode is

      -------------------------------------------------
      -- R-type
      -------------------------------------------------
      when OP_RTYPE =>
        case funct is
          when FN_ADD  => r_type_alu(ALU_ADD);
          when FN_ADDU => r_type_alu(ALU_ADD);   -- sem excecao de overflow
          when FN_SUB  => r_type_alu(ALU_SUB);
          when FN_SUBU => r_type_alu(ALU_SUB);
          when FN_AND  => r_type_alu(ALU_AND);
          when FN_OR   => r_type_alu(ALU_OR);
          when FN_XOR  => r_type_alu(ALU_XOR);
          when FN_NOR  => r_type_alu(ALU_NOR);
          when FN_SLT  => r_type_alu(ALU_SLT);
          when FN_SLTU => r_type_alu(ALU_SLTU);

          when FN_SLL  => shift_imm(ALU_SLL);
          when FN_SLLV => shift_var(ALU_SLL);
          when FN_SRLV => shift_var(ALU_SRL);
          when FN_SRAV => shift_var(ALU_SRA);

          -- multiplicacao: nao escreve no banco, escreve em HI:LO
          when FN_MULT =>
            mult_en     <= '1';
            mult_signed <= '1';

          when FN_MULTU =>
            mult_en     <= '1';
            mult_signed <= '0';

          -- move from HI/LO: escreve rd com HI ou LO
          when FN_MFHI =>
            write_enable <= '1';
            reg_dst      <= DST_RD;
            w_data_src   <= WD_HILO;
            hilo_sel     <= '1';      -- '1' = HI

          when FN_MFLO =>
            write_enable <= '1';
            reg_dst      <= DST_RD;
            w_data_src   <= WD_HILO;
            hilo_sel     <= '0';      -- '0' = LO

          -- move to HI/LO: le rs e escreve no registrador especial
          when FN_MTHI => hi_we <= '1';
          when FN_MTLO => lo_we <= '1';
          when FN_SRL  => shift_imm(ALU_SRL);
          when FN_SRA  => shift_imm(ALU_SRA);

          when FN_JR =>
            -- nao escreve em registrador, so desvia para A_data
            write_enable <= '0';
            control_type <= CT_JR;

          when FN_JALR =>
            -- desvia para rs e grava PC+4 em rd (o montador poe 31 em
            -- rd quando o programa escreve apenas "jalr rs")
            control_type <= CT_JR;
            write_enable <= '1';
            reg_dst      <= DST_RD;
            w_data_src   <= WD_PC4;

          when others =>
            write_enable <= '0';
            except       <= '1';
        end case;

      -------------------------------------------------
      -- imediatos aritmeticos e logicos
      -------------------------------------------------
      when OP_ADDI  => i_type_alu(ALU_ADD,  SRCB_IMM_SIGN);
      when OP_ADDIU => i_type_alu(ALU_ADD,  SRCB_IMM_SIGN);
      when OP_SLTI  => i_type_alu(ALU_SLT,  SRCB_IMM_SIGN);
      when OP_SLTIU => i_type_alu(ALU_SLTU, SRCB_IMM_SIGN);
      when OP_ANDI  => i_type_alu(ALU_AND,  SRCB_IMM_ZERO);
      when OP_ORI   => i_type_alu(ALU_OR,   SRCB_IMM_ZERO);
      when OP_XORI  => i_type_alu(ALU_XOR,  SRCB_IMM_ZERO);

      -- lui: a ULA pega B(15 downto 0) e joga para os bits altos
      when OP_LUI   => i_type_alu(ALU_LUI,  SRCB_IMM_ZERO);

      -------------------------------------------------
      -- acesso a memoria
      -------------------------------------------------
      -- loads: o tamanho e a extensao distinguem as cinco variantes
      when OP_LW  => do_load(SZ_WORD, '0');
      when OP_LB  => do_load(SZ_BYTE, '1');   -- extensao de SINAL
      when OP_LBU => do_load(SZ_BYTE, '0');   -- extensao com ZERO
      when OP_LH  => do_load(SZ_HALF, '1');   -- extensao de SINAL
      when OP_LHU => do_load(SZ_HALF, '0');   -- extensao com ZERO

      -- stores: o tamanho vira byte enables no mips_store_align
      when OP_SW  => do_store(SZ_WORD);
      when OP_SB  => do_store(SZ_BYTE);
      when OP_SH  => do_store(SZ_HALF);

      -------------------------------------------------
      -- branches
      -------------------------------------------------
      when OP_BEQ  => do_branch(C_BEQ);
      when OP_BNE  => do_branch(C_BNE);
      when OP_BLEZ => do_branch(C_BLEZ);
      when OP_BGTZ => do_branch(C_BGTZ);

      -- REGIMM: um unico opcode, o campo rt escolhe a instrucao
      when OP_REGIMM =>
        case rt is
          when RT_BLTZ => do_branch(C_BLTZ);
          when RT_BGEZ => do_branch(C_BGEZ);
          when others  => except <= '1';
        end case;

      -------------------------------------------------
      -- jumps
      -------------------------------------------------
      when OP_J =>
        control_type <= CT_JUMP;

      when OP_JAL =>
        -- desvia e grava PC+4 em $ra ($31)
        control_type <= CT_JUMP;
        write_enable <= '1';
        reg_dst      <= DST_RA;
        w_data_src   <= WD_PC4;

      when others =>
        except <= '1';

    end case;

  end process;

end architecture RTL;
