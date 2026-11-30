-------------------------------------------------
-- Unidade de condicao de branch (conceito B)
--
-- Decide se um branch e tomado, a partir do resultado da subtracao
-- rs - rt feita pela ULA principal.
--
-- Antes do conceito B o decoder olhava direto a flag zero e tratava
-- so beq e bne. Com bltz, bgez, blez e bgtz entram comparacoes com
-- sinal, entao vale a pena isolar a decisao num bloco proprio.
--
-- CODIFICACAO DE cond
--
--   000  BEQ    rs == rt          toma se zero = '1'
--   001  BNE    rs != rt          toma se zero = '0'
--   010  BLTZ   rs <  0           toma se rs for negativo
--   011  BGEZ   rs >= 0           toma se rs nao for negativo
--   100  BLEZ   rs <= 0           toma se rs for negativo ou zero
--   101  BGTZ   rs >  0           toma se rs for positivo e nao zero
--   11-  nunca toma (inerte)
--
-- COMO AS CONDICOES SAO AVALIADAS
--
-- beq/bne usam a flag zero da subtracao rs - rt, como antes.
--
-- As quatro comparacoes com zero NAO usam a ULA: elas olham
-- diretamente rs. Isso e mais simples e mais barato que subtrair:
--
--   rs <  0   e so o bit de sinal, rs(31)
--   rs == 0   e rs inteiro igual a zero
--
-- e as quatro condicoes saem de combinar esses dois sinais. Tambem
-- evita depender do resultado da ULA, que para essas instrucoes nem
-- precisa ser a subtracao.
--
-- POR QUE NAO HA LACO COMBINACIONAL
--
-- taken depende de zero (da ULA) e de rs, mas nenhum sinal que
-- controla a ULA depende de taken: o decoder fixa alu_op em SUB para
-- os branches independentemente da condicao. O caminho e
-- ULA -> taken -> mux do nextPC, sem volta.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity mips_branch_unit is
  port (
    cond     : in  std_logic_vector(2 downto 0);  -- qual comparacao
    is_branch: in  std_logic;                     -- '1' se a instrucao e branch
    zero     : in  std_logic;                     -- flag zero de rs - rt
    rs_data  : in  std_logic_vector(31 downto 0); -- valor de rs
    taken    : out std_logic
  );
end entity mips_branch_unit;

-------------------------------------------------

architecture RTL of mips_branch_unit is

  constant C_BEQ  : std_logic_vector(2 downto 0) := "000";
  constant C_BNE  : std_logic_vector(2 downto 0) := "001";
  constant C_BLTZ : std_logic_vector(2 downto 0) := "010";
  constant C_BGEZ : std_logic_vector(2 downto 0) := "011";
  constant C_BLEZ : std_logic_vector(2 downto 0) := "100";
  constant C_BGTZ : std_logic_vector(2 downto 0) := "101";

  signal rs_neg  : std_logic;   -- rs < 0
  signal rs_zero : std_logic;   -- rs = 0
  signal cumpre  : std_logic;

begin

  rs_neg  <= rs_data(31);
  rs_zero <= '1' when rs_data = x"00000000" else '0';

  cumpre <= zero                      when cond = C_BEQ  else
            not zero                  when cond = C_BNE  else
            rs_neg                    when cond = C_BLTZ else
            not rs_neg                when cond = C_BGEZ else
            (rs_neg or rs_zero)       when cond = C_BLEZ else
            (not rs_neg and not rs_zero) when cond = C_BGTZ else
            '0';

  taken <= cumpre and is_branch;

end architecture RTL;
