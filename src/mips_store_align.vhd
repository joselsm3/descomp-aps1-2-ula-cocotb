-------------------------------------------------
-- Alinhador de store (conceito C+)
--
-- Prepara a escrita parcial na memoria para sb, sh e sw.
--
-- Recebe o dado do registrador rt, os 2 bits baixos do endereco e o
-- tamanho do acesso, e produz:
--
--   data_out : o dado JA POSICIONADO na faixa de bytes correta
--   we       : os byte enables, um bit por byte da palavra
--
-- Como a RAM tem byte enables, os bytes nao enderecados simplesmente
-- nao sao escritos -- os outros bytes da palavra ficam preservados sem
-- precisar de read-modify-write.
--
-- O TRUQUE DA REPLICACAO
--
-- Em vez de um mux que desloca o dado para a posicao certa, o dado e
-- REPLICADO em todas as faixas possiveis:
--
--   byte     -> rt(7..0) nos quatro bytes
--   halfword -> rt(15..0) nas duas metades
--   word     -> rt inteiro
--
-- Quem seleciona a faixa de verdade e o we. Isso sai mais barato que
-- um deslocador e a logica fica mais simples de conferir.
--
-- TABELA DE BYTE ENABLES (little endian: byte 0 nos bits baixos)
--
--   size  offset  we      bytes escritos
--   ----  ------  ----    --------------
--   byte  00      0001    7..0
--   byte  01      0010    15..8
--   byte  10      0100    23..16
--   byte  11      1000    31..24
--   half  00      0011    15..0
--   half  10      1100    31..16
--   word  00      1111    31..0
--
-- ACESSOS DESALINHADOS
--
-- O MIPS real levanta excecao em sh com offset impar e em sw com
-- offset diferente de 00. Aqui nao ha excecao de alinhamento: sh usa
-- apenas offset(1) para escolher a metade (ou seja, offset 01 se
-- comporta como 00, e 11 como 10) e sw sempre escreve a palavra
-- inteira. Documentado para nao parecer descuido: programas corretos
-- nunca dependem desses casos.
-------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

-------------------------------------------------

entity mips_store_align is
  port (
    data_in  : in  std_logic_vector(31 downto 0);  -- valor de rt
    offset   : in  std_logic_vector(1 downto 0);   -- addr(1 downto 0)
    size     : in  std_logic_vector(1 downto 0);   -- 00 byte, 01 half, 10 word
    store_en : in  std_logic;                      -- '1' se a instrucao escreve
    data_out : out std_logic_vector(31 downto 0);
    we       : out std_logic_vector(3 downto 0)
  );
end entity mips_store_align;

-------------------------------------------------

architecture RTL of mips_store_align is

  constant SZ_BYTE : std_logic_vector(1 downto 0) := "00";
  constant SZ_HALF : std_logic_vector(1 downto 0) := "01";

  signal byte_rep : std_logic_vector(31 downto 0);
  signal half_rep : std_logic_vector(31 downto 0);

  signal we_byte : std_logic_vector(3 downto 0);
  signal we_half : std_logic_vector(3 downto 0);
  signal we_int  : std_logic_vector(3 downto 0);

begin

  -- replicacao do dado em todas as faixas
  byte_rep <= data_in(7 downto 0) & data_in(7 downto 0) &
              data_in(7 downto 0) & data_in(7 downto 0);

  half_rep <= data_in(15 downto 0) & data_in(15 downto 0);

  data_out <= byte_rep when size = SZ_BYTE else
              half_rep when size = SZ_HALF else
              data_in;

  -- byte enables por tamanho
  we_byte <= "0001" when offset = "00" else
             "0010" when offset = "01" else
             "0100" when offset = "10" else
             "1000";

  -- sh olha so offset(1): a metade baixa ou a metade alta
  we_half <= "0011" when offset(1) = '0' else
             "1100";

  we_int <= we_byte when size = SZ_BYTE else
            we_half when size = SZ_HALF else
            "1111";

  -- fora de uma instrucao de escrita, nenhum byte e habilitado
  we <= we_int when store_en = '1' else "0000";

end architecture RTL;
