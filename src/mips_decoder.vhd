-------------------------------------------------
-- Decodificador de instrucoes / unidade de controle do MIPS
--
-- Puramente combinacional. Recebe opcode, funct e a flag zero
-- da ULA e gera todos os sinais de controle do datapath.
--
-- ATENCAO: a tabela de controle abaixo foi definida aqui, a partir
-- da codificacao padrao do MIPS e da codificacao de control da ULA
-- deste repo. Confira contra o enunciado da APS antes de entregar.
--
-- Codificacao de alu_op (igual ao control da ULA deste repo):
--   000 ADD   001 SUB   100 AND   101 OR   110 NOR   111 XOR
--
-- Significado dos seletores:
--   rd_src       0 = rd (inst 15..11)        1 = rt (inst 20..16)
--   alu_src2     00 = B_data   01 = imm com sinal   10 = imm com zero
--   control_type 00 = PC+4   01 = branch   10 = jump   11 = jr
--
-- Instrucoes suportadas:
--
--   mnemonico | opcode | funct  | alu_op | we | rd_src | alu_src2 | ctrl_type
--   ----------|--------|--------|--------|----|--------|----------|----------
--   add       | 000000 | 100000 |  000   | 1  |   0    |    00    |    00
--   sub       | 000000 | 100010 |  001   | 1  |   0    |    00    |    00
--   and       | 000000 | 100100 |  100   | 1  |   0    |    00    |    00
--   or        | 000000 | 100101 |  101   | 1  |   0    |    00    |    00
--   xor       | 000000 | 100110 |  111   | 1  |   0    |    00    |    00
--   nor       | 000000 | 100111 |  110   | 1  |   0    |    00    |    00
--   jr        | 000000 | 001000 |  000   | 0  |   -    |    00    |    11
--   j         | 000010 |   -    |  000   | 0  |   -    |    00    |    10
--   beq       | 000100 |   -    |  001   | 0  |   -    |    00    | 01 se zero
--   addi      | 001000 |   -    |  000   | 1  |   1    |    01    |    00
--   andi      | 001100 |   -    |  100   | 1  |   1    |    10    |    00
--   ori       | 001101 |   -    |  101   | 1  |   1    |    10    |    00
--   xori      | 001110 |   -    |  111   | 1  |   1    |    10    |    00
--   lw        | 100011 |   -    |  000   | 1  |   1    |    01    |    00
--   sw        | 101011 |   -    |  000   | 0  |   -    |    01    |    00
--
--   lw  tambem liga mem_read = '1'
--   sw  tambem liga word_we  = '1'
--
-- Qualquer opcode (ou funct de R-type) fora dessa lista levanta
-- except = '1' e mantem todos os demais sinais inertes.
--
-- byte_we e sempre '0': esta versao do processador so acessa word.
--
-- Nota sobre beq: alu_src2 = 00 porque a comparacao e entre rs e rt
-- (A_data - B_data); o imediato vai para o somador de branch, nao
-- para a ULA. Apenas control_type depende de zero, de modo que nao
-- se forma laco combinacional zero -> alu_op -> ULA -> zero.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity mips_decoder is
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
end entity mips_decoder;

-------------------------------------------------

architecture RTL of mips_decoder is

  -- opcodes
  constant OP_RTYPE : std_logic_vector(5 downto 0) := "000000";
  constant OP_J     : std_logic_vector(5 downto 0) := "000010";
  constant OP_BEQ   : std_logic_vector(5 downto 0) := "000100";
  constant OP_ADDI  : std_logic_vector(5 downto 0) := "001000";
  constant OP_ANDI  : std_logic_vector(5 downto 0) := "001100";
  constant OP_ORI   : std_logic_vector(5 downto 0) := "001101";
  constant OP_XORI  : std_logic_vector(5 downto 0) := "001110";
  constant OP_LW    : std_logic_vector(5 downto 0) := "100011";
  constant OP_SW    : std_logic_vector(5 downto 0) := "101011";

  -- campo funct das instrucoes R-type
  constant FN_ADD : std_logic_vector(5 downto 0) := "100000";
  constant FN_SUB : std_logic_vector(5 downto 0) := "100010";
  constant FN_AND : std_logic_vector(5 downto 0) := "100100";
  constant FN_OR  : std_logic_vector(5 downto 0) := "100101";
  constant FN_XOR : std_logic_vector(5 downto 0) := "100110";
  constant FN_NOR : std_logic_vector(5 downto 0) := "100111";
  constant FN_JR  : std_logic_vector(5 downto 0) := "001000";

  -- control da ULA
  constant ALU_ADD : std_logic_vector(2 downto 0) := "000";
  constant ALU_SUB : std_logic_vector(2 downto 0) := "001";
  constant ALU_AND : std_logic_vector(2 downto 0) := "100";
  constant ALU_OR  : std_logic_vector(2 downto 0) := "101";
  constant ALU_NOR : std_logic_vector(2 downto 0) := "110";
  constant ALU_XOR : std_logic_vector(2 downto 0) := "111";

  -- control_type
  constant CT_NEXT   : std_logic_vector(1 downto 0) := "00";
  constant CT_BRANCH : std_logic_vector(1 downto 0) := "01";
  constant CT_JUMP   : std_logic_vector(1 downto 0) := "10";
  constant CT_JR     : std_logic_vector(1 downto 0) := "11";

  -- alu_src2
  constant SRC_BDATA    : std_logic_vector(1 downto 0) := "00";
  constant SRC_IMM_SIGN : std_logic_vector(1 downto 0) := "01";
  constant SRC_IMM_ZERO : std_logic_vector(1 downto 0) := "10";

begin

  process (opcode, funct, zero)
  begin

    -- valores inertes: qualquer instrucao so sobrescreve o que precisa
    alu_op       <= ALU_ADD;
    write_enable <= '0';
    rd_src       <= '0';
    alu_src2     <= SRC_BDATA;
    control_type <= CT_NEXT;
    word_we      <= '0';
    byte_we      <= '0';
    mem_read     <= '0';
    except       <= '0';

    case opcode is

      when OP_RTYPE =>
        write_enable <= '1';
        rd_src       <= '0';
        alu_src2     <= SRC_BDATA;

        case funct is
          when FN_ADD => alu_op <= ALU_ADD;
          when FN_SUB => alu_op <= ALU_SUB;
          when FN_AND => alu_op <= ALU_AND;
          when FN_OR  => alu_op <= ALU_OR;
          when FN_XOR => alu_op <= ALU_XOR;
          when FN_NOR => alu_op <= ALU_NOR;

          when FN_JR =>
            -- jr nao escreve em registrador, so desvia para A_data
            write_enable <= '0';
            control_type <= CT_JR;

          when others =>
            -- funct nao reconhecido dentro do R-type
            write_enable <= '0';
            except       <= '1';
        end case;

      when OP_ADDI =>
        alu_op       <= ALU_ADD;
        write_enable <= '1';
        rd_src       <= '1';
        alu_src2     <= SRC_IMM_SIGN;

      when OP_ANDI =>
        alu_op       <= ALU_AND;
        write_enable <= '1';
        rd_src       <= '1';
        alu_src2     <= SRC_IMM_ZERO;

      when OP_ORI =>
        alu_op       <= ALU_OR;
        write_enable <= '1';
        rd_src       <= '1';
        alu_src2     <= SRC_IMM_ZERO;

      when OP_XORI =>
        alu_op       <= ALU_XOR;
        write_enable <= '1';
        rd_src       <= '1';
        alu_src2     <= SRC_IMM_ZERO;

      when OP_LW =>
        -- endereco = rs + imediato com sinal, dado vem da memoria
        alu_op       <= ALU_ADD;
        write_enable <= '1';
        rd_src       <= '1';
        alu_src2     <= SRC_IMM_SIGN;
        mem_read     <= '1';

      when OP_SW =>
        -- endereco = rs + imediato com sinal, dado escrito e B_data
        alu_op       <= ALU_ADD;
        write_enable <= '0';
        alu_src2     <= SRC_IMM_SIGN;
        word_we      <= '1';

      when OP_BEQ =>
        -- subtrai rs - rt so para produzir a flag zero
        alu_op   <= ALU_SUB;
        alu_src2 <= SRC_BDATA;
        if (zero = '1') then
          control_type <= CT_BRANCH;
        else
          control_type <= CT_NEXT;
        end if;

      when OP_J =>
        control_type <= CT_JUMP;

      when others =>
        -- opcode nao reconhecido
        except <= '1';

    end case;

  end process;

end architecture RTL;
