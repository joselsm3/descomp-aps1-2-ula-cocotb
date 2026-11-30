-------------------------------------------------
-- Recortador e extensor de load (conceito C+)
--
-- A memoria sempre entrega a PALAVRA inteira. Este bloco recorta dela
-- o byte ou a halfword enderecados e estende o resultado para 32 bits,
-- com sinal ou com zero.
--
-- Atende as seis instrucoes de load:
--
--   lw            palavra inteira, sem extensao
--   lb   signed   byte,     extensao de SINAL
--   lbu  unsigned byte,     extensao com ZERO
--   lh   signed   halfword, extensao de SINAL
--   lhu  unsigned halfword, extensao com ZERO
--
-- SELECAO PELO ENDERECO (little endian: byte 0 nos bits baixos)
--
--   size  offset  faixa lida de data_in
--   ----  ------  ---------------------
--   byte  00       7 downto  0
--   byte  01      15 downto  8
--   byte  10      23 downto 16
--   byte  11      31 downto 24
--   half  0-      15 downto  0
--   half  1-      31 downto 16
--   word  --      31 downto  0
--
-- A extensao de sinal replica o bit mais alto da faixa recortada (bit
-- 7 do byte, bit 15 da halfword), nao o bit 31 da palavra -- essa e a
-- diferenca entre lb e lbu, e e o erro classico aqui.
--
-- ACESSOS DESALINHADOS
--
-- Como no mips_store_align, nao ha excecao de alinhamento: lh usa so
-- offset(1). Documentado de proposito.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity mips_load_extend is
  port (
    data_in  : in  std_logic_vector(31 downto 0);  -- palavra lida da memoria
    offset   : in  std_logic_vector(1 downto 0);   -- addr(1 downto 0)
    size     : in  std_logic_vector(1 downto 0);   -- 00 byte, 01 half, 10 word
    is_signed: in  std_logic;                      -- '1' = lb/lh, '0' = lbu/lhu
    data_out : out std_logic_vector(31 downto 0)
  );
end entity mips_load_extend;

-------------------------------------------------

architecture RTL of mips_load_extend is

  constant SZ_BYTE : std_logic_vector(1 downto 0) := "00";
  constant SZ_HALF : std_logic_vector(1 downto 0) := "01";

  -- faixa recortada
  signal sel_byte : std_logic_vector(7 downto 0);
  signal sel_half : std_logic_vector(15 downto 0);

  -- bit de preenchimento: o sinal da faixa, ou zero
  signal fill_byte : std_logic;
  signal fill_half : std_logic;

  signal ext_byte : std_logic_vector(31 downto 0);
  signal ext_half : std_logic_vector(31 downto 0);

begin

  -- recorte do byte pelos dois bits de offset
  sel_byte <= data_in( 7 downto  0) when offset = "00" else
              data_in(15 downto  8) when offset = "01" else
              data_in(23 downto 16) when offset = "10" else
              data_in(31 downto 24);

  -- recorte da halfword, so pelo bit alto do offset
  sel_half <= data_in(15 downto  0) when offset(1) = '0' else
              data_in(31 downto 16);

  -- a extensao de sinal replica o bit alto DA FAIXA, nao o bit 31
  fill_byte <= sel_byte(7)  and is_signed;
  fill_half <= sel_half(15) and is_signed;

  ext_byte <= (31 downto 8  => fill_byte) & sel_byte;
  ext_half <= (31 downto 16 => fill_half) & sel_half;

  data_out <= ext_byte when size = SZ_BYTE else
              ext_half when size = SZ_HALF else
              data_in;

end architecture RTL;
