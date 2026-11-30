-------------------------------------------------
-- ULA do MIPS
--
-- Envolve o somador/unidade logica estrutural de 32 bits
-- (ula_32bits, ripple-carry feito de 32 celulas ula_1bit) e acrescenta
-- o que o MIPS precisa alem dele: comparacoes, deslocamentos e lui.
--
-- CODIFICACAO DE control (4 bits)
--
-- O control foi de 3 para 4 bits, mas de forma RETROCOMPATIVEL: todo
-- valor com control(3) = '0' tem exatamente o mesmo significado da
-- versao anterior de 3 bits. Por isso os testes antigos da ULA
-- continuam valendo sem alteracao.
--
--   0000 / 0010  ADD    A + B
--   0001 / 0011  SUB    A - B
--   0100         AND    A and B
--   0101         OR     A or B
--   0110         NOR    A nor B
--   0111         XOR    A xor B
--   1000         SLT    1 se A < B com sinal, senao 0
--   1001         SLTU   1 se A < B sem sinal, senao 0
--   1010         SLL    B deslocado a esquerda por A(4 downto 0)
--   1011         SRL    B deslocado a direita (logico)  por A(4 downto 0)
--   1100         SRA    B deslocado a direita (aritmetico) por A(4 downto 0)
--   1101         LUI    B(15 downto 0) nos 16 bits altos, zeros embaixo
--   1110         PASSB  entrega B sem modificar
--   1111         (reservado, entrega B)
--
-- CONVENCAO DOS DESLOCAMENTOS
--
-- O dado deslocado entra por B e a quantidade por A(4 downto 0). Isso
-- unifica os dois grupos de shift do MIPS:
--   sll  rd, rt, shamt -> B = rt,  A = shamt estendido
--   sllv rd, rt, rs    -> B = rt,  A = rs
-- Quem monta esses operandos e o datapath, nao a ULA.
--
-- COMO SLT E SLTU SAO CALCULADOS
--
-- Ambos reaproveitam a subtracao do somador estrutural:
--   SLT  (com sinal) : A < B  <=>  (neg xor overflow) de A - B
--   SLTU (sem sinal) : A < B  <=>  houve emprestimo, ou seja, cout = '0'
-- Nao e preciso um comparador separado.
--
-- FLAGS
--
-- As flags continuam sendo calculadas sobre o resultado final e sobre
-- os carries do somador, como antes. Para as operacoes aritmeticas o
-- resultado final e o do somador, entao o comportamento observavel e
-- identico ao da versao de 3 bits.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity ULA is
  port (
    A             : in  std_logic_vector(31 downto 0);
    B             : in  std_logic_vector(31 downto 0);
    control       : in  std_logic_vector(3 downto 0);
    result        : out std_logic_vector(31 downto 0);
    flag_neg      : out std_logic;
    flag_zero     : out std_logic;
    flag_overflow : out std_logic
  );
end entity ULA;

-------------------------------------------------

architecture estrutural of ULA is

  component ula_32bits is
    port (
      a, b    : in  std_logic_vector(31 downto 0);
      control : in  std_logic_vector(2 downto 0);
      outi    : out std_logic_vector(31 downto 0);
      cout    : out std_logic;
      c_out30 : out std_logic
    );
  end component;

  component ula_shifter is
    port (
      data_in  : in  std_logic_vector(31 downto 0);
      amount   : in  std_logic_vector(4 downto 0);
      mode     : in  std_logic_vector(1 downto 0);
      data_out : out std_logic_vector(31 downto 0)
    );
  end component;

  component flags is
    port (
      c_out31       : in  std_logic;
      c_out30       : in  std_logic;
      ula_out       : in  std_logic_vector(31 downto 0);
      flag_neg      : out std_logic;
      flag_zero     : out std_logic;
      flag_overflow : out std_logic
    );
  end component;

  -- codigos de control
  constant ALU_SLT   : std_logic_vector(3 downto 0) := "1000";
  constant ALU_SLTU  : std_logic_vector(3 downto 0) := "1001";
  constant ALU_SLL   : std_logic_vector(3 downto 0) := "1010";
  constant ALU_SRL   : std_logic_vector(3 downto 0) := "1011";
  constant ALU_SRA   : std_logic_vector(3 downto 0) := "1100";
  constant ALU_LUI   : std_logic_vector(3 downto 0) := "1101";

  constant SUB_CTRL  : std_logic_vector(2 downto 0) := "001";

  signal adder_ctrl  : std_logic_vector(2 downto 0);
  signal adder_out   : std_logic_vector(31 downto 0);
  signal cout31_int  : std_logic;
  signal cout30_int  : std_logic;

  signal shift_mode  : std_logic_vector(1 downto 0);
  signal shift_out   : std_logic_vector(31 downto 0);

  signal lui_out     : std_logic_vector(31 downto 0);

  -- neg e overflow da subtracao, usados por SLT
  signal sub_neg     : std_logic;
  signal sub_ovf     : std_logic;
  signal lt_signed   : std_logic;
  signal lt_unsigned : std_logic;
  signal cmp_out     : std_logic_vector(31 downto 0);

  signal result_int  : std_logic_vector(31 downto 0);

begin

  -----------------------------------------------
  -- somador / unidade logica estrutural
  -----------------------------------------------

  -- SLT e SLTU precisam de uma subtracao; as demais operacoes usam os
  -- tres bits baixos do control diretamente (retrocompatibilidade)
  adder_ctrl <= SUB_CTRL when (control = ALU_SLT or control = ALU_SLTU)
                else control(2 downto 0);

  ULA32 : ula_32bits
    port map (
      a       => A,
      b       => B,
      control => adder_ctrl,
      outi    => adder_out,
      cout    => cout31_int,
      c_out30 => cout30_int
    );

  -----------------------------------------------
  -- comparacoes
  -----------------------------------------------

  sub_neg <= adder_out(31);
  sub_ovf <= cout31_int xor cout30_int;

  -- com sinal: A < B quando o sinal da diferenca "discorda" do overflow
  lt_signed   <= sub_neg xor sub_ovf;

  -- sem sinal: na subtracao por complemento de dois, cout = '0'
  -- significa que houve emprestimo, isto e, A < B
  lt_unsigned <= not cout31_int;

  cmp_out <= (0 => lt_signed,   others => '0') when control = ALU_SLT else
             (0 => lt_unsigned, others => '0');

  -----------------------------------------------
  -- deslocamentos
  -----------------------------------------------

  shift_mode <= "00" when control = ALU_SLL else
                "01" when control = ALU_SRL else
                "10";

  SHIFTER : ula_shifter
    port map (
      data_in  => B,
      amount   => A(4 downto 0),
      mode     => shift_mode,
      data_out => shift_out
    );

  -----------------------------------------------
  -- lui
  -----------------------------------------------

  lui_out <= B(15 downto 0) & x"0000";

  -----------------------------------------------
  -- selecao do resultado
  -----------------------------------------------

  result_int <= adder_out when control(3) = '0' else
                cmp_out   when control = ALU_SLT or control = ALU_SLTU else
                shift_out when control = ALU_SLL or control = ALU_SRL
                             or control = ALU_SRA else
                lui_out   when control = ALU_LUI else
                B;  -- PASSB e o codigo reservado

  result <= result_int;

  -----------------------------------------------
  -- flags
  -----------------------------------------------

  FLAGS_IP : flags
    port map (
      c_out31       => cout31_int,
      c_out30       => cout30_int,
      ula_out       => result_int,
      flag_neg      => flag_neg,
      flag_zero     => flag_zero,
      flag_overflow => flag_overflow
    );

end architecture estrutural;
