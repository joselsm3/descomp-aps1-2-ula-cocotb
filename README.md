# MIPS single-cycle em VHDL — APS final de DESCOMP

Processador MIPS de 32 bits, single-cycle, implementado em VHDL e
sintetizado para a placa **Terasic DE0-CV** (Cyclone V `5CEBA4F23C7`,
Quartus Prime Lite 25.1). Inclui periférico UART memory-mapped e uma
aplicação interativa (jogo da memória) executada pelo próprio
processador.

**Autor:** José Salas · Insper, 2026-2

---

## Sumário

- [Como rodar os testes](#como-rodar-os-testes)
- [Como gravar na FPGA](#como-gravar-na-fpga)
- [Diagrama do processador](#diagrama-do-processador)
- [Instruções implementadas](#instruções-implementadas)
- [Mapa de memória](#mapa-de-memória)
- [Resultados de síntese](#resultados-de-síntese)
- [Caminho crítico e Fmax](#caminho-crítico-e-fmax)
- [Programas MIPS](#programas-mips)
- [Estrutura do repositório](#estrutura-do-repositório)
- [Decisões de projeto](#decisões-de-projeto)

---

## Como rodar os testes

Toda a verificação é automatizada em **cocotb + GHDL**. Um único
comando roda a suíte inteira:

```bash
./run_tests.sh            # Linux/macOS/Git Bash
.\run_tests.ps1           # Windows PowerShell
```

Os scripts rodam a suíte dentro da **mesma imagem Docker do CI**
(`rafaelcorsi/pl-descomp-cocotb`), então não é preciso instalar
GHDL nem cocotb localmente — só o Docker.

Alvos individuais:

```bash
./run_tests.sh asm        # montador + consistência do projeto (Python puro)
./run_tests.sh ula        # ULA
./run_tests.sh rom        # memória de instruções
./run_tests.sh ram        # memória de dados e byte enables
./run_tests.sh cpu        # core: UM TESTE POR INSTRUÇÃO
./run_tests.sh programa   # processador completo com programa real
./run_tests.sh uart       # periférico UART
./run_tests.sh soc        # SoC completo: decodificador de endereços
```

### Cobertura

| Alvo | Testes | O que cobre |
|---|---:|---|
| `asm` | 85 | codificação de cada instrução, diretivas, erros, consistência `.qsf`/Makefile |
| `ula` | 14 | operações, flags, shifts, comparações |
| `rom` | 2 | ROM confere com o `.asm` que a gerou |
| `ram` | 2 | leitura/escrita, byte enables |
| `cpu` | 64 | **uma instrução por teste**, nos casos de borda |
| `programa` | 2 | Fibonacci real, estado final verificado |
| `uart` | 12 | protocolo 8N1 decodificado bit a bit, loopback, overrun |
| `soc` | 3 | decodificador de endereços, RAM vs periférico |
| **Total** | **184** | |

---

## Como gravar na FPGA

### 1. Escolher o programa

A ROM é gerada a partir de um arquivo `.asm` versionado:

```bash
python tools/asm.py programs/genius.asm --vhdl src/mips_rom_init.vhd
```

O padrão é `programs/genius.asm` (o jogo do conceito A+). Veja
[Programas MIPS](#programas-mips) para as outras opções.

### 2. Compilar

```bash
cd quartus
quartus_sh --flow compile mips
```

Gera `quartus/mips.sof`, que se grava pelo Programmer do Quartus
(modo JTAG).

### 3. Ligar a serial

A DE0-CV **não tem conversor USB-serial embutido**, então é preciso um
módulo externo (FTDI, CP2102 ou similar), obrigatoriamente de **3,3 V**:

| Placa | Módulo |
|---|---|
| `GPIO_0(0)` → | RXD |
| `GPIO_0(1)` ← | TXD |
| `GND` — | GND |

> ⚠️ Um módulo de 5 V danifica o pino da FPGA. Confirme que é 3,3 V.

### 4. Abrir o terminal

**115200 bps, 8N1**, sem controle de fluxo (PuTTY, minicom, `screen
/dev/ttyUSB0 115200`).

Aperte **KEY(0)** (reset) e o programa começa.

### Controles da placa

| Pino | Função |
|---|---|
| `KEY(0)` | reset (ativo em baixo) |
| `SW(9)` | displays mostram o PC (`0`) ou a instrução (`1`) |
| `HEX0–5` | PC ou instrução, em hexadecimal |
| `LEDR(0)` | pisca ≈1 Hz: a placa está viva |
| `LEDR(1)`, `LEDR(2)` | atividade em TX e RX |
| `LEDR(3)` | **instrução desconhecida** (`except`) |
| `LEDR(7..4)` | `PC(5..2)` |

---

## Diagrama do processador

### Visão geral do SoC

```mermaid
flowchart TB
    subgraph TOP["top_de0cv (toplevel da FPGA)"]
        CLK["CLOCK_50<br/>50 MHz"]
        KEY["KEY(0)<br/>reset"]
        HEXD["HEX0-5<br/>LEDR"]
        GPIO["GPIO_0(0..1)<br/>serial 3,3 V"]
    end

    subgraph SOC["mips_soc"]
        CPU["mips_cpu<br/><i>o processador</i>"]
        ROM["mips_rom<br/>1024 x 32<br/><i>instruções</i>"]
        DEC{"decodificador<br/>de endereços<br/>d_addr(28)"}
        RAM["mips_ram<br/>1024 x 32<br/>byte enables"]
        UART["mips_uart<br/>DATA / STATUS / CONTROL"]
    end

    CLK --> CPU
    KEY --> CPU
    CPU -->|"i_addr"| ROM
    ROM -->|"i_data"| CPU
    CPU -->|"d_addr, d_wdata<br/>d_we(3..0), d_re"| DEC
    DEC -->|"= 0 : RAM"| RAM
    DEC -->|"= 1 : periférico"| UART
    RAM -->|"d_rdata"| CPU
    UART -->|"d_rdata"| CPU
    UART <--> GPIO
    CPU -->|"pc, inst, except"| HEXD
```

### Datapath do core

```mermaid
flowchart LR
    PC["mips_pc_reg<br/>PC"]
    ADD4["ULA<br/>PC+4"]
    BADD["ULA<br/>PC+4 + imm&lt;&lt;2"]
    NPC{"mux4<br/>nextPC"}
    BU["mips_branch_unit<br/>beq bne bltz<br/>bgez blez bgtz"]

    IMEM[("barramento<br/>de instrução")]
    DECOD["mips_decoder<br/><i>unidade de controle</i>"]

    RD{"mux4<br/>reg_dst"}
    RF["mips_reg_file<br/>32 x 32"]
    SE["sign_extender"]
    SA{"mux2<br/>alu_src_a"}
    SB{"mux4<br/>alu_src_b"}
    ALU["ULA<br/>add sub and or xor nor<br/>slt sltu sll srl sra lui"]
    HILO["mips_hilo<br/>HI / LO<br/>mult multu"]

    STA["mips_store_align<br/>sb sh -> byte enables"]
    DMEM[("barramento<br/>de dados")]
    LDE["mips_load_extend<br/>lb lh lbu lhu"]
    WD{"mux4<br/>w_data_src"}

    PC --> ADD4 --> NPC
    PC --> IMEM
    IMEM --> DECOD
    ADD4 --> BADD --> NPC
    NPC --> PC
    BU --> NPC
    DECOD -.->|"controle"| NPC & RD & SA & SB & ALU & WD & BU & STA & LDE & HILO

    IMEM -->|"rs, rt, rd"| RF
    IMEM -->|"rd / rt / $31"| RD --> RF
    IMEM -->|"imm16"| SE --> SB
    IMEM -->|"shamt"| SA

    RF -->|"A_data (rs)"| SA
    RF -->|"A_data"| BU
    RF -->|"A_data"| NPC
    RF -->|"B_data (rt)"| SB
    RF -->|"B_data"| STA
    RF -->|"rs, rt"| HILO

    SA --> ALU
    SB --> ALU
    ALU -->|"resultado"| WD
    ALU -->|"flag_zero"| BU
    ALU -->|"endereço"| DMEM
    STA --> DMEM
    DMEM --> LDE --> WD
    HILO --> WD
    ADD4 -->|"PC+4 (jal)"| WD
    WD -->|"W_data"| RF
```

### Hierarquia da ULA

A ULA mantém a estrutura hierárquica do APS1 — o somador é
**ripple-carry montado a partir de células de 1 bit**, não um operador
`+`. Essa escolha é deliberada e é a principal razão do Fmax obtido
(ver [Caminho crítico](#caminho-crítico-e-fmax)).

```mermaid
flowchart TB
    ULA["ULA<br/>control(3..0)"]
    U32["ula_32bits<br/>ripple-carry de 32 estágios"]
    U1["ula_1bit x32"]
    FA["fa<br/>full adder"]
    LU["logicUnit<br/>and or nor xor"]
    SH["ula_shifter<br/>barrel shifter, 5 estágios"]
    FL["flags<br/>neg zero overflow"]
    CMP["slt / sltu<br/><i>derivados da subtração</i>"]

    ULA --> U32 --> U1
    U1 --> FA
    U1 --> LU
    ULA --> SH
    ULA --> FL
    U32 -->|"cout, c_out30"| CMP
    CMP --> ULA
```

---

## Instruções implementadas

**58 instruções**, cobrindo os conceitos C a B+ da rubrica. Cada uma
tem teste automatizado em `test/test_mips_cpu.py`.

### Conceito C — base de 32 bits (28)

| Grupo | Instruções |
|---|---|
| Aritmética | `add` `addu` `addi` `addiu` `sub` `subu` |
| Comparação | `slt` `sltu` `slti` `sltiu` |
| Lógica | `and` `andi` `or` `ori` `xor` `xori` `nor` `lui` |
| Deslocamento | `sll` `srl` `sra` |
| Memória | `lw` `sw` |
| Controle | `beq` `bne` `j` `jal` `jr` |

Pontos de atenção tratados e testados:

- `andi`/`ori`/`xori` usam **extensão por zero**; `addi`/`slti`/`sltiu`
  usam **extensão de sinal**;
- `sll`/`srl`/`sra` usam o campo **`shamt`**;
- `jal` grava **PC+4** em `$ra` (`$31`);
- `$zero` nunca pode ser escrito.

### Conceito C+ — byte e halfword (6)

`lb` `lh` `lbu` `lhu` `sb` `sh`

- seleção do byte/halfword pelos bits `[1:0]` do endereço;
- `lb`/`lh` estendem **sinal**, `lbu`/`lhu` estendem **zero** — e a
  extensão replica o bit alto *da faixa recortada*, não o bit 31;
- `sb`/`sh` usam **byte enables**, preservando os outros bytes da
  palavra sem read-modify-write;
- testados em **todos os offsets** (4 para byte, 2 para halfword).

### Conceito B — controle e deslocamentos variáveis (7)

`sllv` `srlv` `srav` `bltz` `bgez` `blez` `bgtz` `jalr`

- a quantidade de deslocamento vem de `rs[4:0]`;
- `bltz`/`bgez` usam o opcode **REGIMM** (`0x01`), distinguidos pelo
  campo `rt`;
- `jalr` grava PC+4 em `rd`, com `$31` como padrão;
- um teste monta a **tabela verdade completa** dos quatro branches de
  comparação contra `-1`, `0` e `1`.

### Conceito B+ — HI/LO e multiplicação (6)

`mult` `multu` `mfhi` `mflo` `mthi` `mtlo`

- resultado de 64 bits: `HI` = 32 bits altos, `LO` = baixos;
- testado com positivos, negativos, zero e nos limites
  (`0x7FFFFFFF`, `0x80000000`, `0xFFFFFFFF`);
- o caso que separa `mult` de `multu`: `0xFFFFFFFF²` dá o mesmo `LO`
  (`0x00000001`) mas `HI` diferente (`0x00000000` vs `0xFFFFFFFE`).

### Instruções não implementadas

`div`, `divu`, exceções de overflow (`add` não difere de `addu` neste
processador), coprocessadores, e instruções de ponto flutuante. O
sinal `except` é levantado para qualquer opcode ou `funct` fora da
lista acima, e está ligado a `LEDR(3)`.

---

## Mapa de memória

Arquitetura **Harvard**: instruções e dados em espaços separados. A ROM
responde a `i_addr` e nunca a `d_addr`, então um programa não consegue
ler a própria ROM com `lw`.

### Espaço de dados (`d_addr`)

| Faixa | Dispositivo | Tamanho |
|---|---|---|
| `0x0000_0000` – `0x0000_0FFF` | RAM | 4 KB (1024 × 32) |
| `0x1000_0000` – `0x1000_000F` | UART | 3 registradores |

### Registradores da UART

| Endereço | Nome | Acesso | Descrição |
|---|---|---|---|
| `0x1000_0000` | `DATA` | R/W | **escrita:** envia o byte<br/>**leitura:** byte recebido (e o **consome**) |
| `0x1000_0004` | `STATUS` | R | bit 0 `TX_READY`<br/>bit 1 `RX_VALID`<br/>bit 2 `RX_OVERRUN` |
| `0x1000_0008` | `CONTROL` | W | bit 0 = `1` limpa o overrun |

### Espaço de instruções (`i_addr`)

| Faixa | Dispositivo |
|---|---|
| `0x0000_0000` – `0x0000_0FFF` | ROM (1024 × 32) |

### Como o decodificador funciona

A seleção usa **um único bit**, `d_addr(28)`:

```
d_addr(28) = 0  ->  RAM
d_addr(28) = 1  ->  UART
```

Usar um bit alto em vez de comparar a faixa completa deixa o
decodificador praticamente sem custo em lógica e fora do caminho
crítico. A contrapartida é que as faixas ficam **espelhadas**
(`0x1800_0004` bate no mesmo registrador que `0x1000_0004`). Para um
sistema deste tamanho isso é aceitável; o mapa acima define os
endereços canônicos, que são os que os programas usam.

---

## Resultados de síntese

> Números extraídos de `quartus/mips.fit.rpt` (Fitter) e
> `quartus/mips.sta.rpt` (Timing Analyzer), compilação completa do
> `top_de0cv` com `programs/genius.asm` na ROM.

### Area e memoria

| Recurso | Usado | Disponivel | % |
|---|---:|---:|---:|
| **Logica (ALMs)** | **1.567** | 18.480 | **8 %** |
| Registradores | 1.224 | - | - |
| **Memoria de bloco** | **32.768 bits** | 3.153.920 | **1 %** |
| Blocos M10K | 4 | 308 | 1 % |
| **Blocos DSP** | **6** | 66 | **9 %** |
| Pinos de I/O | 103 | 224 | 46 % |
| PLLs | 0 | 4 | 0 % |

Distribuicao das ALMs pela hierarquia:

| Modulo | ALMs |
|---|---:|
| `top_de0cv` (total) | 1.566,5 |
| `mips_soc` | 1.520,4 |
| `mips_cpu` | 1.321,6 |
| UART + decodificador + glue das memorias | ~199 |
| displays, LEDs, divisor de clock | ~46 |

Onde os recursos foram:

- **os 4 blocos M10K (32.768 bits)** sao a memoria de dados:
  1024 x 32 bits. Ela so passou a usar memoria dedicada depois de duas
  correcoes (leitura na borda de descida e remocao do reset de
  conteudo) - ver [Decisoes de projeto](#decisoes-de-projeto);
- **os 6 blocos DSP** sao o multiplicador 32x32 -> 64 de
  `mult`/`multu`;
- **a ROM nao usa M10K**: ela e combinacional (leitura sem clock, para
  o fetch acontecer no mesmo ciclo), e um bloco de memoria nao suporta
  isso. Fica em logica, e e parte consideravel das ALMs do `mips_cpu`;
- **o banco de registradores tambem fica em logica**: duas portas de
  leitura assincronas nao sao mapeaveis em M10K. Sao 1024 flip-flops
  mais os multiplexadores de leitura.

### Como reproduzir estes numeros

```bash
cd quartus
quartus_sh --flow compile mips
```

Depois abra, nesta ordem:

| Arquivo | O que ler |
|---|---|
| `quartus/mips.fit.summary` | ALMs, registradores, memoria de bloco, DSP, pinos |
| `quartus/mips.fit.rpt` | secao *Compilation Hierarchy*, para a divisao por modulo |
| `quartus/mips.sta.summary` | slack de setup e de hold por dominio de clock |
| `quartus/mips.sta.rpt` | secao *Slow 1100mV 85C Model Fmax Summary* |

Na GUI: **Tools -> Timing Analyzer**, depois *Reports -> Slack ->
Setup* e *Reports -> Datasheet -> Fmax Summary*.

### Por que o programa na ROM afeta os números

A ROM é um **array constante** em VHDL, e o Quartus faz propagação de
constantes *através* dela. Com um programa trivial na ROM, a síntese
provava que a UART nunca recebe escrita e que `except` é sempre `'0'`,
removia **663 registradores** e reportava 210 ALMs, 0 DSP e 0 bits de
memória — números que não descrevem o processador, e sim o que sobrou
dele para aquele programa específico.

Por isso a ROM do projeto Quartus carrega a **aplicação real**
(`genius.asm`). Os números acima descrevem o circuito que de fato é
gravado na placa.

---

## Caminho crítico e Fmax

### Fmax medido

| Dominio | Fmax | Periodo | Rodando a | Slack de setup |
|---|---:|---:|---:|---:|
| **`CLK_CPU`** (processador) | **28,99 MHz** | 34,5 ns | **25 MHz** | **+2,755 ns** |
| `CLOCK_50` (divisor de clock) | 323,21 MHz | 3,1 ns | 50 MHz | +15,599 ns |

Modelo *Slow 1100mV 85C*, o pior caso: chip lento, quente, tensao
baixa. **TNS = 0,000** - nenhum caminho violado. Hold tambem fecha
(+0,283 ns).

### O pior caminho critico

```
de     mips_cpu|mips_pc_reg|pc_int[8]                      (registrador do PC)
ate    mips_ram|altsyncram|ram_block1a0~portb_address_reg  (endereco de leitura do M10K)

atraso combinacional : ~17,2 ns
niveis de logica     : 13
slack                : +2,755 ns
```

Em termos do datapath:

```
PC -> ROM (combinacional) -> decoder + banco de registradores
   -> mux alu_src -> ULA (32 carries em cadeia) -> d_addr
   -> registrador de endereco da porta de leitura da RAM
```

### Por que ESTE caminho limita a frequencia

Dois fatores se somam, e os dois sao consequencia de decisoes de
projeto explicitas.

**1. A ULA e um ripple-carry de 32 estagios.**

`ula_32bits` e uma cadeia de 32 celulas `ula_1bit`, cada uma com um
full adder - a estrutura do APS1, mantida de proposito. O carry do bit
0 precisa propagar ate o bit 31 antes de o resultado ser valido, e esse
atraso cresce **linearmente** com a largura. Um somador usando a cadeia
de carry dedicada do Cyclone V (ou um carry-lookahead) seria varias
vezes mais rapido, mas descaracterizaria o trabalho estrutural do APS1.

Agrava: num processador **single-cycle** esse somador esta no caminho de
*toda* instrucao, e e atravessado em serie com a busca da instrucao, a
leitura do banco e a escrita - tudo num unico ciclo. Nao existe
pipeline para quebrar o caminho.

**2. O destino e capturado na borda de DESCIDA, entao o orcamento e
meio periodo.**

A RAM le na borda de descida, o que e necessario para inferir M10K (ver
[Decisoes de projeto](#decisoes-de-projeto)). Isso significa que o
endereco produzido pela ULA precisa estar estavel **20 ns** depois da
borda de subida, e nao 40 ns.

E isso que fixa o Fmax: o caminho combinacional de ~17,2 ns tem que
caber em METADE do periodo, logo

```
periodo minimo ~ 2 x 17,2 ns ~ 34,5 ns  ->  Fmax ~ 29 MHz
```

que e exatamente o valor reportado.

### Por que o processador roda a 25 MHz

Compilado diretamente nos 50 MHz do oscilador da placa, o resultado era:

```
Fmax        = 36,84 MHz
Setup slack = -3,571 ns   (VIOLADO)
TNS         = -829,294 ns
```

**O circuito nao fechava timing.** Gravado assim, funcionaria de forma
intermitente conforme temperatura e lote do chip - o tipo de falha que
aparece na demonstracao e nao no laboratorio.

A resposta certa, dado que a ULA estrutural deve ser preservada, e
**respeitar o Fmax medido**: `top_de0cv` divide `CLOCK_50` por 2 e o
processador roda a 25 MHz, com 2,755 ns de folga sobre os 28,99 MHz
medidos. A UART acompanha (`CLKS_PER_BIT` = 217 em vez de 434), entao a
serial continua a 115200 bps reais.

### O caminho que foi eliminado

Antes do divisor de clock o pior caminho era outro, e era um erro de
projeto:

```
de     PC_REGISTER|pc_int[5]
ate    mips_soc|sel_uart_reg
atraso 16,989 ns  -  14 niveis  -  slack -3,571 ns
```

`sel_uart_reg` registrava a selecao do mux de leitura na borda de
descida, com a ideia de congelar a fonte enquanto a RAM entregava o
dado. Era desnecessario: num single-cycle o endereco fica estavel desde
que a ULA assenta ate o fim do ciclo. E, por ser capturado na borda de
descida, tinha meio ciclo de orcamento para um caminho de 17 ns.

Remove-lo tornou o mux combinacional e eliminou o caminho. O que sobrou
- o endereco de leitura da RAM - e inerente a escolha de ler na borda
de descida, e esta analisado acima.

### Como melhorar (nao feito, e por que)

| Mudanca | Ganho esperado | Por que nao foi feita |
|---|---|---|
| Somador com cadeia de carry dedicada (`+`) | Fmax varias vezes maior | Descaracterizaria a ULA estrutural do APS1, que e entregavel |
| Pipeline de 5 estagios | Fmax muito maior | A rubrica pede **single-cycle** |
| Somadores dedicados para PC+4 e branch | Pequeno: nao estao no caminho critico | Baixo retorno; cada instancia extra de ULA custa ~13 ALMs |
| RAM com leitura registrada na subida | Dobraria o orcamento do caminho | `lw` passaria a custar 2 ciclos, quebrando o single-cycle |

---

## Programas MIPS

Todo programa é escrito em assembly, versionado em `programs/`, e
montado por `tools/asm.py` (montador próprio, escrito em Python).

| Programa | Palavras | O que faz |
|---|---:|---|
| `genius.asm` | 198 | **jogo da memória** (conceito A+), interativo pela serial |
| `uart_echo.asm` | 94 | eco com conversão para maiúscula + tabuada (conceito A) |
| `uart_hello.asm` | 21 | envia `MIPS!` e grava na RAM — usado pelo teste do SoC |
| `fibonacci.asm` | 38 | 12 números de Fibonacci + soma por função (`jal`/`jr`) |
| `smoke.asm` | 4 | programa mínimo, usado para validar o montador |

### O montador

`tools/asm.py` monta o subconjunto do MIPS32 exigido pela rubrica.
Suporta rótulos, as diretivas `.text` `.data` `.org` `.word` `.half`
`.byte` `.ascii` `.asciiz` `.space` `.align` `.equ`, e as
pseudo-instruções `nop` `li` `la` `move` `b` `beqz` `bnez`.

```bash
python tools/asm.py programs/genius.asm -o build/genius
#  -> build/genius.hex   uma palavra hex por linha
#  -> build/genius.mif   Memory Initialization File do Quartus
#  -> build/genius.lst   listagem endereço / código / fonte

python tools/asm.py programs/genius.asm --vhdl src/mips_rom_init.vhd
#  -> pacote VHDL com o conteúdo da ROM
```

A ROM é carregada por um **pacote VHDL gerado**, e não por leitura de
arquivo com `textio`: assim o mesmo arquivo funciona no GHDL e no
Quartus, sem depender de caminho relativo nem do suporte a `textio` na
síntese. O CI tem um job (`rom-drift`) que regenera o pacote e falha se
o arquivo versionado divergir do `.asm`.

### O jogo (conceito A+)

`genius.asm` mostra uma sequência crescente de letras `A`–`D` e pede
que o jogador a repita. A sequência é **diferente a cada partida**: o
programa conta ciclos enquanto espera a primeira tecla e usa essa
contagem como semente de um gerador congruencial linear
(`semente * 1103515245 + 12345`), implementado com `mult`/`mflo`.

A letra sai dos **bits 17..16** da semente, não dos bits baixos: num
LCG os bits menos significativos têm período curtíssimo (o bit 0
alterna `0,1,0,1…`), o que tornaria a sequência previsível.

---

## Estrutura do repositório

```
aps1.2/
├── run_tests.sh / run_tests.ps1   entrada única para os testes (via Docker)
├── README.md
│
├── src/                           VHDL
│   ├── ula_fullAdder.vhd          full adder de 1 bit
│   ├── ula_logicUnit.vhd          and / or / nor / xor de 1 bit
│   ├── ula_1bit.vhd               célula da ULA
│   ├── ula_32bits.vhd             ripple-carry de 32 estágios
│   ├── ula_flags.vhd              neg / zero / overflow
│   ├── ula_shifter.vhd            barrel shifter (sll/srl/sra)
│   ├── ula.vhd                    ULA completa, control de 4 bits
│   │
│   ├── mips_pc_reg.vhd            PC
│   ├── mips_reg_file.vhd          banco 32 x 32
│   ├── mips_sign_extender.vhd     extensão de sinal
│   ├── mips_mux2.vhd              mux genérico de 2
│   ├── mips_mux4.vhd              mux genérico de 4
│   ├── mips_branch_unit.vhd       condições de branch
│   ├── mips_hilo.vhd              HI / LO + multiplicador
│   ├── mips_store_align.vhd       byte enables para sb/sh
│   ├── mips_load_extend.vhd       recorte e extensão para lb/lh/lbu/lhu
│   ├── mips_decoder.vhd           unidade de controle
│   ├── mips_cpu.vhd               core (barramentos externos)
│   │
│   ├── mips_rom.vhd               memória de instruções
│   ├── mips_rom_init.vhd          GERADO por tools/asm.py
│   ├── mips_ram.vhd               memória de dados com byte enables
│   │
│   ├── uart_tx.vhd                transmissor serial
│   ├── uart_rx.vhd                receptor serial
│   ├── mips_uart.vhd              periférico memory-mapped
│   │
│   ├── mips_word_toplevel.vhd     core + memórias (usado em simulação)
│   ├── mips_soc.vhd               core + memórias + UART + decodificador
│   ├── top_de0cv.vhd              TOPLEVEL DA FPGA
│   └── toplevel_ula.vhd           toplevel auxiliar (teste da ULA em SW/LEDR)
│
├── test/                          cocotb
│   ├── Makefile                   um alvo por bloco + 'tests' para todos
│   ├── mips_harness.py            memórias modeladas em Python
│   ├── test_asm.py                montador
│   ├── test_projeto.py            consistência .qsf / Makefile / programas
│   ├── test_ula.py
│   ├── test_mips_rom.py
│   ├── test_mips_ram.py
│   ├── test_mips_cpu.py           UM TESTE POR INSTRUÇÃO
│   ├── test_mips_programa.py      programa real no processador completo
│   ├── test_uart.py               protocolo serial bit a bit
│   └── test_mips_soc.py           decodificador de endereços
│
├── programs/                      assembly MIPS versionado
│   ├── genius.asm                 jogo (conceito A+)
│   ├── uart_echo.asm              eco + tabuada (conceito A)
│   ├── uart_hello.asm             usado pelo teste do SoC
│   ├── fibonacci.asm              programa de verificação
│   └── smoke.asm                  programa mínimo
│
├── tools/
│   └── asm.py                     montador MIPS
│
└── quartus/
    ├── mips.qpf / mips.qsf        projeto (103 pinos da DE0-CV)
    └── mips.sdc                   restrições de tempo
```

---

## Decisões de projeto

### O core não contém memórias

`mips_cpu.vhd` expõe barramentos de instrução e de dados externos. Isso
serve a dois propósitos:

1. **Testabilidade.** Os testes cocotb alimentam cada instrução direto
   do Python e modelam a memória em Python, o que permite **um teste
   por instrução** sem remontar e recompilar um programa a cada caso.
2. **O conceito A.** O decodificador de endereços que separa RAM de
   periférico mora exatamente nesse barramento.

### A RAM lê na borda de descida

Um bloco M10K da FPGA **não tem porta de leitura combinacional**.
Enquanto a leitura era assíncrona, o Quartus avisava:

```
Info (276007): RAM logic "...|memRAM" is uninferred due to
               asynchronous read logic
```

e a memória virava 32768 bits em LUTs. Ler na borda de descida resolve
sem quebrar o single-cycle: a ULA produz o endereço no início do ciclo,
o dado fica pronto na metade, e o banco de registradores captura na
borda de subida seguinte. **`lw` continua custando um ciclo.**

O custo é que o caminho `ULA → RAM → banco` tem meio ciclo em vez de um
ciclo inteiro — o que aparece na análise de tempo.

Como escrita e leitura usam bordas diferentes, o Quartus infere uma RAM
de dois clocks e avisa que o comportamento de *read-during-write* é
indefinido. Isso é inofensivo aqui: nenhuma instrução do MIPS lê e
escreve a memória no mesmo ciclo.

### A RAM não zera no reset

Um M10K não tem reset de conteúdo, e exigi-lo impedia a inferência pelo
mesmo motivo. Memória real não nasce com valor conhecido — quem precisa
de conteúdo inicial escreve nele. `test_mips_ram.py` tem um teste que
*trava* esse comportamento, para ninguém reintroduzir o problema.

### `slt` e `sltu` reaproveitam o somador

Nenhum comparador novo foi acrescentado: as duas comparações saem da
subtração que o somador ripple-carry já faz.

```
slt  (com sinal) : A < B  <=>  neg xor overflow
sltu (sem sinal) : A < B  <=>  carry_out = 0  (houve empréstimo)
```

### `control` da ULA é retrocompatível

Ao crescer de 3 para 4 bits, todos os códigos com `control(3) = '0'`
mantiveram exatamente o significado anterior. Por isso os cinco testes
originais da ULA continuam valendo sem uma linha alterada.

### Byte enables em vez de read-modify-write

`sb`/`sh` escrevem apenas os bytes endereçados. A alternativa
(ler a palavra, modificar, escrever de volta) custaria um ciclo extra e
quebraria o single-cycle.

O alinhador **replica** o dado em todas as faixas possíveis e deixa os
byte enables selecionarem a certa — sai mais barato que um deslocador.

### O receptor UART sincroniza o pino externo

`uart_rx` passa o pino por **dois flip-flops em série** antes de usá-lo.
O pino vem de fora e é assíncrono em relação ao clock; amostrá-lo direto
causaria metaestabilidade. É um detalhe fácil de esquecer e que causa
falhas intermitentes difíceis de depurar.

A amostragem é feita no **centro de cada bit**, o ponto mais distante
das bordas e portanto o mais tolerante à diferença entre os clocks do
transmissor e do receptor.

### O multiplicador usa o operador `*`

`mult`/`multu` usam `*` do `numeric_std`, que o Quartus mapeia nos
blocos DSP do Cyclone V. Descrever um multiplicador 32×32
estruturalmente custaria muita lógica sem acrescentar nada conceitual —
a parte estrutural exigida pelo trabalho é o **somador da ULA**, que foi
mantido como cadeia de células de 1 bit.

### Por que não existe o alvo `make all`

A `Makefile.sim` do cocotb já define `all: sim`. Definir `all` de novo
apenas acrescentaria pré-requisitos ao alvo existente, e o `sim` dele
continuaria rodando — repetindo a ULA no fim da suíte. O alvo agregado
se chama **`tests`**.

### Cada alvo de teste tem seu próprio `SIM_BUILD`

Passado explicitamente na linha de comando de cada sub-make. Sem isso
todos compartilham o mesmo diretório: o make pai exporta `SIM_BUILD` já
expandido com o `TOPLEVEL` padrão, e o `?=` do filho não sobrescreve um
valor vindo do ambiente — o resultado são artefatos de uma entidade
contaminando a compilação de outra.

### O GHDL não falha com componente não compilado

Ele apenas avisa `instance "x" of component "y" is not bound` e simula a
instância como **caixa-preta com saídas indefinidas**. Um arquivo
esquecido na lista de fontes vira um bug silencioso — aconteceu com
`mips_store_align`, e o único sintoma era "laço infinito" em todos os
testes.

`test_projeto.py` existe para travar essa classe de erro: ele verifica
que todo `src/*.vhd` está no `.qsf`, que não há referências órfãs, que a
ordem de dependência dos pacotes está correta e que todos os `.asm`
montam.
