-------------------------------------------------
-- Memoria de dados (RAM) do MIPS
--
-- 10 bits internos de endereco -> 1024 palavras de 32 bits.
-- A porta addr recebe o endereco de BYTE (32 bits), vindo direto da
-- saida da ULA; os 2 bits menos significativos nao enderecam a palavra,
-- eles escolhem a faixa de bytes atraves de we.
--
-- Escrita sincrona na borda de SUBIDA, com BYTE ENABLES.
-- Leitura sincrona na borda de DESCIDA, sempre da palavra inteira.
--
-- BYTE ENABLES (conceito C+)
--
-- we tem um bit por byte da palavra:
--   we(0) -> data_out( 7 downto  0)   byte 0 (o menos significativo)
--   we(1) -> data_out(15 downto  8)   byte 1
--   we(2) -> data_out(23 downto 16)   byte 2
--   we(3) -> data_out(31 downto 24)   byte 3
--
-- Cada byte e escrito de forma independente, entao sb e sh alteram
-- apenas os bytes enderecados e PRESERVAM os outros, sem precisar de
-- read-modify-write (que num processador single-cycle custaria um
-- ciclo extra). Quem monta we e alinha o dado e o mips_store_align.
--
-- O mapeamento acima e LITTLE ENDIAN: o byte de endereco 0 fica nos
-- bits baixos da palavra. A escolha e consistente com o montador
-- (tools/asm.py grava .word em little endian) e com o
-- mips_load_extend.
--
-- POR QUE A LEITURA E NA BORDA DE DESCIDA
--
-- Um bloco M10K da FPGA nao tem porta de leitura combinacional.
-- Enquanto a leitura era assincrona o Quartus avisava:
--
--   Info (276007): RAM logic "...|memRAM" is uninferred due to
--                  asynchronous read logic
--
-- e a memoria virava 1024*32 = 32768 bits em LUTs. Ler na borda de
-- descida resolve sem quebrar o single-cycle:
--   - no inicio do ciclo a ULA produz o endereco;
--   - na metade do ciclo o dado lido fica pronto;
--   - na proxima borda de subida o banco de registradores captura.
-- Ou seja, lw/lb/lh continuam custando UM ciclo.
--
-- O preco e que o caminho ULA -> RAM -> banco tem meio ciclo em vez de
-- um ciclo inteiro, entao aparece com folga menor no Timing Analyzer.
-- Esta na analise de caminho critico do README.
--
-- SOBRE O AVISO DE "dual-clock RAM" DO QUARTUS
--
-- Como a escrita usa a borda de subida e a leitura a de descida, o
-- Quartus infere uma RAM de dois clocks e avisa:
--
--   Warning (276027): Inferred dual-clock RAM ... the read-during-write
--                     behavior of a dual-clock RAM is undefined
--
-- Inofensivo aqui: nenhuma instrucao do MIPS le e escreve a memoria no
-- mesmo ciclo. Durante um store a leitura acontece, mas o dado e
-- descartado, porque o decoder mantem mem_read = '0' e o mux de
-- escrita do banco escolhe a saida da ULA.
--
-- POR QUE NAO EXISTE RESET DO CONTEUDO
--
-- Um M10K tambem nao tem reset de conteudo: zerar o array num reset
-- assincrono impedia a inferencia. Memoria de verdade nao nasce com
-- valor conhecido, quem precisa de conteudo inicial escreve nele. A
-- porta reset foi mantida para nao mexer na interface de quem
-- instancia, mas nao age sobre o conteudo.
-------------------------------------------------

library IEEE;
use IEEE.std_logic_1164.all;
use ieee.numeric_std.all;

-------------------------------------------------

entity mips_ram IS
   generic (
          dataWidth: natural := 32;
          addrWidth: natural := 32;
          memoryAddrWidth:  natural := 10
   );
   port ( clk      : in  std_logic;
          addr     : in  std_logic_vector(addrWidth-1 downto 0);
          data_in  : in  std_logic_vector(dataWidth-1 downto 0);
          data_out : out std_logic_vector(dataWidth-1 downto 0);
          we       : in  std_logic_vector(3 downto 0);
          reset    : in  std_logic
        );
end entity;

-------------------------------------------------

architecture bhv OF mips_ram IS

  -- A memoria e declarada como array de BYTES por palavra. Essa forma
  -- e a que o Quartus reconhece para inferir um M10K com byte enables,
  -- em vez de replicar a memoria ou cair em logica.
  type blocoMemoria IS ARRAY(0 TO 2**memoryAddrWidth - 1) OF std_logic_vector(dataWidth-1 DOWNTO 0);

  signal memRAM: blocoMemoria := (others => (others => '0'));

  signal addr_local : std_logic_vector(memoryAddrWidth-1 downto 0);

begin

  -- Os 2 bits baixos nao entram no endereco da palavra: eles escolhem
  -- os bytes, e isso ja esta refletido em we.
  addr_local <= addr(memoryAddrWidth+1 downto 2);

  -- escrita: borda de subida, um byte por bit de we
  process(clk)
    variable idx : natural;
  begin
      if(rising_edge(clk)) then
          idx := to_integer(unsigned(addr_local));
          for i in 0 to 3 loop
              if(we(i) = '1') then
                  memRAM(idx)(8*i + 7 downto 8*i) <= data_in(8*i + 7 downto 8*i);
              end if;
          end loop;
      end if;
  end process;

  -- leitura: borda de descida, palavra inteira (quem recorta e estende
  -- o byte/halfword e o mips_load_extend)
  process(clk)
  begin
      if(falling_edge(clk)) then
          data_out <= memRAM(to_integer(unsigned(addr_local)));
      end if;
  end process;

end architecture;
