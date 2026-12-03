# MIPS single-cycle em VHDL — APS final de DESCOMP

Processador MIPS de 32 bits, single-cycle, implementado em VHDL e
sintetizado para a placa **Terasic DE0-CV** (Cyclone V `5CEBA4F23C7`,
Quartus Prime Lite 25.1).

**Entrega: conceito B+.** O processador implementa **48 instruções**
cobrindo os conceitos C, C+, B e B+ — aritmética e lógica de 32 bits,
acesso a byte e halfword com byte enables, deslocamentos variáveis,
branches contra zero, e os registradores `HI`/`LO` com `mult`/`multu`.

Tudo verificado por **239 testes automatizados** em cocotb + GHDL, com
**um teste por instrução** e um programa de demonstração cujos 20
resultados são conferidos valor por valor.

O repositório também contém, prontos e testados, um controlador de
vídeo VGA, cinco periféricos e um jogo Snake em assembly — conceito
A/A+, mantidos como material adicional.

**Autor:** José Salas · Insper, 2026-2

---

## Sumário

**Conceito B+ — o que é entregue**

- [O que é entregue no conceito B+](#o-que-é-entregue-no-conceito-b)
- [Instruções implementadas](#instruções-implementadas)
- [Como rodar os testes](#como-rodar-os-testes)
- [Caminho crítico e Fmax](#caminho-crítico-e-fmax)
- [Decisões de projeto](#decisões-de-projeto)

**Conceito A/A+ — material adicional**

- [O jogo](#o-jogo--conceito-a-material-adicional)
- [Como estas imagens foram geradas](#como-estas-imagens-foram-geradas)
- [Os periféricos](#os-periféricos)
- [Mapa de memória](#mapa-de-memória)

Documento gerado à parte:
[tabela de sinais de controle por instrução](docs/tabela_de_controle.md).

---

## O que é entregue no conceito B+

**Este é o escopo da entrega.** O processador completo, de C a B+. O
controlador VGA, os cinco periféricos e o jogo Snake também estão neste
repositório, prontos e testados, mas são conceito A/A+ e ficam como
material adicional — o que falta neles é só o trabalho físico
(validar os pinos VGA na placa e gravar os vídeos).

### As 48 instruções

| Etapa | Instruções | |
|---|---|---:|
| **C** | `add` `addu` `addi` `addiu` `sub` `subu` `slt` `sltu` `slti` `sltiu` `and` `andi` `or` `ori` `xor` `xori` `nor` `lui` `sll` `srl` `sra` `lw` `sw` `beq` `bne` `j` `jal` `jr` | 28 |
| **C+** | `lb` `lh` `lbu` `lhu` `sb` `sh` | 6 |
| **B** | `sllv` `srlv` `srav` `bltz` `bgez` `blez` `bgtz` `jalr` | 8 |
| **B+** | `mult` `multu` `mfhi` `mflo` `mthi` `mtlo` | 6 |

Cada uma tem teste próprio em `test/test_mips_cpu.py`, e a tabela
completa de sinais de controle está em
[`docs/tabela_de_controle.md`](docs/tabela_de_controle.md) — **gerada
lendo o decoder**, então não pode discordar do hardware.

### Os três comandos que mostram que funciona

```bash
./run_tests.sh cpu      # 64 testes, UM POR INSTRUÇÃO, nos casos de borda
./run_tests.sh demo     # o programa de demonstração: 20 resultados conferidos
cd quartus && quartus_sh --flow compile mips_core    # síntese só do processador
```

O alvo `demo` é o mais direto de mostrar: um único programa
(`programs/demo_bmais.asm`, 198 instruções) que exercita **todos** os
grupos exigidos e grava 20 resultados em endereços conhecidos da RAM,
cada um conferido contra um valor calculado à mão.

| Endereço | Valor | O que prova |
|---|---|---|
| `0x200` | `0x00375F00` | `fatorial(10)` recursivo — `jal`/`jr` com **pilha** e `mult` |
| `0x204` `0x208` | `0x01020304` `0x05070809` | bubble sort em **bytes** com `lb`/`sb` |
| `0x20C` | `0x12345000` | `mult` + `mflo`, produto que cabe em `LO` |
| `0x210` | `0x3FFFFFFF` | `mult` + `mfhi`, `0x7FFFFFFF²` |
| `0x214` `0x218` | `0xFFFFFFFE` `0x00000001` | `multu` de `0xFFFFFFFF²` |
| `0x21C` | `0x00000000` | o **mesmo** produto com `mult`: `HI` diferente |
| `0x220` `0x224` | `0xCAFE0001` `0xBEEF0002` | `mthi`/`mtlo` — o outro caminho de escrita de `HI`/`LO` |
| `0x228`–`0x230` | `0xF0` `0x08000000` `0xF8000000` | `sllv` `srlv` `srav`, quantidade vinda de registrador |
| `0x234` | `0x00000A65` | tabela verdade dos **12** casos de `bltz`/`bgez`/`blez`/`bgtz` |
| `0x238` | `0x00000001` | `jalr` saltou e voltou |
| `0x23C`–`0x248` | `0xFFFFFFFF` `0xFF` `0xFFFF8000` `0x8000` | `lb`/`lbu`/`lh`/`lhu`, extensão de sinal vs zero |

Um segundo teste confere que o bubble sort escreve **um byte por vez**:
que cada `sb` ativa exatamente um byte enable, e que o byte enable
corresponde aos 2 bits baixos do endereço. Sem isso o sort poderia estar
funcionando por read-modify-write disfarçado, sem exercitar o C+.

### Síntese: o processador sozinho

> `quartus/mips_core.qsf` — mesmo device e mesma placa, sem periférico
> nenhum: core + ROM + RAM, com PC e instrução nos displays para a
> síntese não podar o design. ROM carregada com `demo_bmais.asm`.

| Recurso | Usado | Disponível | % |
|---|---:|---:|---:|
| **Lógica (ALMs)** | **1.524** | 18.480 | **8 %** |
| Registradores | 1.165 | — | — |
| **Memória de bloco** | **32.768 bits** | 3.153.920 | **1 %** |
| Blocos M10K | 4 | 308 | 1 % |
| **Blocos DSP** | **6** | 66 | **9 %** |
| Pinos de I/O | 63 | 224 | 28 % |

Os 4 blocos M10K são a RAM de dados (1024 × 32). Os 6 DSP são o
multiplicador 32×32 → 64 de `mult`/`multu`. A ROM **não** usa M10K: ela
é combinacional, porque o fetch acontece no mesmo ciclo, e um bloco de
memória não tem porta de leitura combinacional — então fica em lógica.

| Domínio | Fmax | Rodando a | Slack de setup | TNS |
|---|---:|---:|---:|---:|
| **`CLK_CPU`** | **32,90 MHz** | 25 MHz | **+4,803 ns** | 0,000 |
| `CLOCK_50` | 321,65 MHz | 50 MHz | +13,6 ns | 0,000 |

Modelo *Slow 1100mV 85C*, o pior caso. Caminho crítico:

```
de     mips_cpu|mips_pc_reg|pc_int[8]
até    mips_ram|...|ram_block1a0~portb_address_reg8
       11 níveis de lógica, chegada em 21,329 ns
```

Mesmo caminho do sistema completo — `PC → ROM → banco → ULA → endereço
da RAM` — mas com **3,5× mais folga** (+4,80 ns contra +1,36 ns),
porque a ROM é menor e não há periféricos disputando roteamento. Veja
[Caminho crítico](#caminho-crítico-e-fmax) para a análise do porquê
desse caminho.

Note que 32,90 MHz ainda é **menor que 50 MHz**: o divisor por 2 não é
conservadorismo, é necessidade — e isso é mensurável, não opinião.

### Na placa

```bash
python tools/asm.py programs/demo_bmais.asm --vhdl src/mips_rom_init.vhd
cd quartus && quartus_sh --flow compile mips_core
# grave quartus/mips_core.sof pelo Programmer (JTAG)
```

`SW(9)` é o reset; `SW(0)` escolhe se os displays mostram o PC ou a
instrução atual; `LEDR(1)` acende se o processador encontrar uma
instrução que o decoder não implementa. Depois do reset o programa roda
e para num laço no fim — e aí o PC congela nos displays, que é o jeito
de ver na placa que ele chegou ao final.

---

## O jogo — conceito A+, material adicional

> Esta parte **não é o escopo entregue**; o que está sendo entregue é
> o [conceito B+](#o-que-é-entregue-no-conceito-b). O jogo e os
> periféricos estão aqui prontos e testados, e o que falta neles é
> apenas o trabalho físico: validar os pinos VGA na placa e gravar
> os vídeos.

**Snake**, escrito em assembly MIPS (`programs/snake.asm`, 388
instruções) e executado pelo processador deste repositório. Não existe
animação em hardware nem sequência pré-definida: o hardware oferece uma
grade de tiles, quatro botões, um timer e um gerador aleatório, e todo o
resto — movimento, crescimento, colisão, pontuação, game over,
reinício — é código rodando no MIPS.

![O Snake rodando no processador](docs/snake.gif)

> **Esta animação não é um mockup.** Ela é o jogo rodando de verdade no
> processador, em simulação GHDL: um teste aperta os botões, o programa
> MIPS executa, e cada quadro acima é o conteúdo da RAM de tiles
> reconstruído das escritas que o processador fez no barramento. As
> cores são a paleta do `mips_vga.vhd`. Veja
> [Como estas imagens foram geradas](#como-estas-imagens-foram-geradas).

<p align="center">
  <img src="docs/snake.png" width="420"
       alt="Um quadro do jogo em 640x480: moldura azul, cobra verde com
            a cabeça mais clara, comida vermelha">
</p>

Grade de **40 × 30 tiles de 16 × 16 pixels** na saída VGA 640x480.
Moldura azul é parede, verde é o corpo, verde-claro é a cabeça, vermelho
é a comida. A pontuação sai nos displays de 7 segmentos, não na tela.

| Controle | Função |
|---|---|
| `KEY3` `KEY0` | esquerda, direita |
| `KEY2` `KEY1` | cima, baixo |
| `SW(9)` | reset do hardware |
| `SW(8) = 0` | displays mostram a **pontuação** (deixe assim para jogar) |
| `HEX5–0` | pontuação em decimal |

Comer acelera o jogo. Bater na parede ou no próprio corpo deixa a
moldura vermelha; qualquer botão começa outra partida — e esse reinício
é **lógica do programa lendo os botões**, não um pulso de reset.

A sequência de comidas é diferente a cada partida: o programa conta
ciclos enquanto espera a primeira apertada e usa a contagem como
semente do LFSR.

---

---

## Como estas imagens foram geradas

As imagens do jogo neste README saem da **simulação**, não de uma foto
da placa — e são geradas por dois caminhos independentes que servem de
verificação cruzada um do outro.

### 1. A animação: o barramento espionado

```bash
./run_tests.sh captura        # grava build/snake_frames.txt
python tools/render_snake.py  # vira docs/snake.gif e docs/snake.png
```

`test/test_captura.py` roda o SoC completo com o `snake.asm` na ROM e
**joga sozinho**: a cada passo olha onde está a comida e aperta o botão
que aproxima a cabeça. Uma corrotina espiona `d_addr`/`d_wdata`/`d_we`
e reconstrói a grade de tiles das escritas que o processador faz.

Cada quadro da animação é, literalmente, o que o programa desenhou. A
captura que gerou o GIF acima tem **160 passos e termina com 10
pontos** — a cobra de 11 tiles na imagem é consequência de ter comido 10
vezes, não de um desenho feito à mão.

Isso roda com a geometria de vídeo reduzida (80 × 54 em vez de
800 × 525), porque o laço do jogo espera a flag de quadro a cada passo e
um quadro real são 420.000 ciclos de simulação. A grade de tiles e a
lógica do jogo não dependem disso.

### 2. A prova: os pinos VGA amostrados

```bash
./run_tests.sh captura-vga    # grava build/vga_frame.ppm
```

O caminho acima prova que o **programa** desenha certo, mas não que o
**hardware de vídeo** transforma aquilo em pixels corretos. Para fechar
a lacuna, este alvo roda na geometria **real** de 800 × 525 e amostra os
pinos `vga_r`/`vga_g`/`vga_b` **pixel por pixel**, gravando um quadro
inteiro de 640x480 — exatamente o que o monitor receberia. São 420.000
amostras, e leva alguns minutos.

Os 4 bits de cada canal viram 8 replicando o nibble (`0xA` → `0xAA`),
que é o que o DAC resistivo da DE0-CV faz na prática.

<p align="center">
  <img src="docs/vga_frame.png" width="420"
       alt="Quadro capturado dos pinos VGA: moldura azul, cabeça verde-clara, comida vermelha">
</p>

<p align="center"><em>Captura dos pinos <code>vga_r/g/b</code>, pixel por
pixel, na geometria real. A cobra tem um tile só porque esta captura é
de poucos passos depois do reset — um quadro real custa 420.000
amostras.</em></p>

As cores batem com as da animação, e os dois cantos opostos são parede
azul: o caminho `RAM de tiles → paleta → pixel → pino` está verificado
de ponta a ponta. O próprio teste já checa isso, para um PPM todo preto
(ENABLE caído ou sincronismo desalinhado) não passar despercebido.

### O que isto não substitui

Nenhuma das duas prova que os **pinos físicos** estão nos lugares certos
no `.qsf` — isso só a placa responde. É por isso que
`programs/vga_teste.asm` existe e deve ser rodado antes do jogo.

---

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
./run_tests.sh tabela     # gera a tabela de controle e testa o decoder
./run_tests.sh rom        # memória de instruções
./run_tests.sh ram        # memória de dados e byte enables
./run_tests.sh cpu        # core: UM TESTE POR INSTRUÇÃO
./run_tests.sh programa   # processador completo com programa real
./run_tests.sh uart       # periférico UART
./run_tests.sh vga        # VGA: temporização real + conteúdo da tela
./run_tests.sh periph     # botões, timer e LFSR
./run_tests.sh soc        # SoC: decodificador de endereços (UART)
./run_tests.sh soc_perif  # SoC: TODOS os periféricos, pelo barramento
./run_tests.sh snake      # O JOGO rodando no processador
```

### Cobertura

| Alvo | Testes | O que cobre |
|---|---:|---|
| `asm` | 85 | codificação de cada instrução, diretivas, erros, consistência `.qsf`/Makefile |
| `ula` | 14 | operações, flags, shifts, comparações |
| `tabela` | 4 | gera a tabela de controle lendo o decoder; casos que separam instruções vizinhas |
| `rom` | 2 | ROM confere com o `.asm` que a gerou |
| `ram` | 2 | leitura/escrita, byte enables |
| `cpu` | 64 | **uma instrução por teste**, nos casos de borda |
| `programa` | 2 | Fibonacci real, estado final verificado |
| `demo` | 2 | **programa de C a B+**, 20 resultados conferidos + byte enables |
| `uart` | 12 | protocolo 8N1 decodificado bit a bit, loopback, overrun |
| `vga` | 3 | linha de 800 ciclos, quadro de 525 linhas, polaridade — na **geometria real** |
| `vga_tela` | 9 | tiles, paleta, cor de fundo, flag de quadro, `ENABLE` |
| `botoes` | 8 | sincronização, debounce, quique curto rejeitado |
| `timer` | 10 | contagem, flag pegajosa, clear, reprogramação |
| `lfsr` | 7 | sequência conferida contra o polinômio, estado zero, avanço na leitura |
| `soc` | 3 | decodificador de endereços, RAM vs periférico |
| `soc_perif` | 3 | **todos** os periféricos acessados por `lw`/`sw` reais |
| `snake` | 9 | **o jogo**: arena, movimento, botões, colisão, comer, reinício |
| **Total** | **239** | |

A suíte inteira leva cerca de **5 minutos**, dominada pelo teste de
temporização do VGA (um quadro real são 420.000 ciclos) e pelo teste do
jogo.

---

## Como gravar na FPGA

### 0. Os bitstreams já estão prontos

```
bitstreams/vga_teste.sof    valida o hardware -- GRAVE ESTE PRIMEIRO
bitstreams/snake.sof        o jogo
```

```bash
quartus_pgm -c 1 -m jtag -o "p;bitstreams/vga_teste.sof"
quartus_pgm -c 1 -m jtag -o "p;bitstreams/snake.sof"
```

Com o `vga_teste.sof` você deve ver moldura azul fechada, uma faixa com
as 16 cores da paleta e um bloco branco por botão apertado. Se isso
aparece, o hardware de vídeo está certo e o jogo vai funcionar.

### 1. Ou compilar do zero

São **dois projetos Quartus**, cada um com o seu programa na ROM:

| Projeto | Toplevel | ROM | Para quê |
|---|---|---|---|
| `mips` | `top_de0cv` | `src/mips_rom_init.vhd` ← `snake.asm` | o sistema completo, com VGA e periféricos |
| `mips_core` | `top_de0cv_core` | `src/mips_rom_init_core.vhd` ← `demo_bmais.asm` | só o processador (conceito B+) |

```bash
cd quartus
quartus_sh --flow compile mips        # o jogo
quartus_sh --flow compile mips_core   # só o processador
```

Para trocar o programa de um deles, regenere o pacote da ROM
correspondente (`make -C test rom-gen` gera os dois a partir dos `.asm`
versionados).

> O programa na ROM **muda os números de síntese**. A ROM é um array
> constante e o Quartus propaga constantes através dela; veja
> [Por que o programa na ROM afeta os números](#por-que-o-programa-na-rom-afeta-os-números).

### 2. Ligar o monitor

Um cabo **VGA** no conector DB15 da placa. O modo é 640x480 @ 59,5 Hz,
que qualquer monitor VGA aceita (veja
[Por que 25 MHz e não 25,175](#decisões-de-projeto)).

Nada mais é necessário: o jogo usa só o monitor, os botões e os
displays da própria placa.

### 3. Jogar

1. **`SW(9)`** para cima e para baixo — isso é o reset.
2. **`SW(8)` em `0`** — os displays mostram a pontuação.
3. Aperte qualquer **`KEY`** para começar. A arena aparece.
4. `KEY3`/`KEY0` viram para esquerda/direita, `KEY2`/`KEY1` para
   cima/baixo.

### Controles da placa

| Pino | Função |
|---|---|
| `SW(9)` | **reset** (ativo em alto) |
| `SW(8)` | displays: `0` = pontuação, `1` = depuração |
| `SW(0)` | com `SW(8)=1`: `0` mostra o PC, `1` a instrução |
| `KEY3` `KEY2` `KEY1` `KEY0` | esquerda, cima, baixo, direita |
| `HEX5–0` | pontuação, PC ou instrução |
| `VGA` | imagem do jogo |
| `LEDR(0)` | pisca ≈1 Hz: a placa está viva |
| `LEDR(1)`, `LEDR(2)` | atividade em TX e RX da serial |
| `LEDR(3)` | **instrução desconhecida** (`except`) |
| `LEDR(7..4)` | estado dos botões **já filtrado pelo debounce** |
| `LEDR(8)` | o que está nos displays |
| `LEDR(9)` | reset acionado |

`LEDR(7..4)` mostra o sinal depois do filtro de debounce, e não o pino
cru: se o LED não acende, o processador também não viu a apertada. É o
primeiro lugar para olhar se um botão parecer não funcionar.

### A serial, se você quiser o outro jogo

`genius.asm` (jogo da memória pela serial) continua funcionando. A
DE0-CV **não tem conversor USB-serial embutido**, então é preciso um
módulo externo (FTDI, CP2102 ou similar), obrigatoriamente de
**3,3 V**:

| Placa | Módulo |
|---|---|
| `GPIO_0(0)` → | RXD |
| `GPIO_0(1)` ← | TXD |
| `GND` — | GND |

> ⚠️ Um módulo de 5 V danifica o pino da FPGA. Confirme que é 3,3 V.

Terminal a **115200 bps, 8N1**, sem controle de fluxo.

---

## Diagrama do processador

### Visão geral do SoC

```mermaid
flowchart TB
    subgraph TOP["top_de0cv — toplevel da FPGA"]
        CLK["CLOCK_50<br/>50 MHz"]
        DIV["÷2<br/>clk 25 MHz"]
        SWK["SW(9) reset<br/>SW(8) display"]
        KEYP["KEY3..KEY0"]
        HEXD["HEX5..HEX0<br/>LEDR"]
        VGAP["VGA_HS/VS<br/>VGA_R/G/B"]
        GPIO["GPIO_0(0..1)<br/>serial 3,3 V"]
    end

    subgraph SOC["mips_soc"]
        CPU["mips_cpu<br/><i>o processador</i>"]
        ROM["mips_rom<br/>1024 x 32<br/><i>instruções</i>"]
        DEC{"decodificador<br/>de endereços<br/>d_addr(28)<br/>d_addr(26..24)"}
        RAM["mips_ram<br/>1024 x 32<br/>byte enables"]
        UART["mips_uart<br/>0x1000_0000"]
        VGA["mips_vga<br/>0x1100_0000 regs<br/>0x1200_0000 tiles"]
        BTN["periph_buttons<br/>0x1300_0000"]
        TMR["periph_timer<br/>0x1400_0000"]
        LFSR["periph_lfsr<br/>0x1500_0000"]
        HEXR["periph_hex<br/>0x1600_0000"]
    end

    CLK --> DIV
    DIV -->|"25 MHz — UM domínio só"| CPU
    DIV --> VGA
    SWK --> CPU
    CPU -->|"i_addr"| ROM
    ROM -->|"i_data"| CPU
    CPU -->|"d_addr, d_wdata<br/>d_we(3..0), d_re"| DEC
    DEC --> RAM & UART & VGA & BTN & TMR & LFSR & HEXR
    RAM -->|"d_rdata"| CPU
    UART -->|"d_rdata"| CPU
    VGA -->|"d_rdata"| CPU
    BTN -->|"d_rdata"| CPU
    TMR -->|"d_rdata"| CPU
    LFSR -->|"d_rdata"| CPU
    HEXR -->|"d_rdata"| CPU
    KEYP --> BTN
    VGA --> VGAP
    HEXR --> HEXD
    UART <--> GPIO
    CPU -->|"pc, inst, except"| HEXD
```

O ponto que mais define este projeto está no diagrama: **existe um
único domínio de clock**. `CLOCK_50` é dividido por 2 e os mesmos
25 MHz alimentam o processador e o VGA — veja
[Um clock só para tudo](#um-clock-só-para-tudo).

### O controlador de vídeo

```mermaid
flowchart LR
    subgraph VGA["mips_vga"]
        SYNC["vga_sync<br/>contadores 800 x 525<br/>hsync, vsync, px, py"]
        IDX["índice do tile<br/>py(9..4) * 40<br/>+ px(9..4)"]
        TRAM[("RAM de tiles<br/>2048 x 4 bits<br/><i>dual-port, 1 clock</i>")]
        PAL["paleta<br/>16 cores<br/>4+4+4 bits"]
        DLY["atraso de<br/>1 ciclo"]
        BLK{"visível<br/>e enable?"}
        REGS["STATUS / CONTROL<br/>flag de quadro"]
    end

    CPUW["CPU: sw em<br/>0x1200_0000 + 4i"] -->|"porta A: escrita"| TRAM
    SYNC --> IDX -->|"porta B: leitura"| TRAM
    TRAM -->|"código de cor"| PAL --> BLK
    SYNC -->|"hsync, vsync, visible"| DLY --> BLK
    BLK -->|"RGB, ou preto"| PINS["VGA_R/G/B<br/>VGA_HS/VS"]
    SYNC -->|"frame_tick"| REGS
    REGS -->|"lw"| CPUR["CPU"]
```

A RAM de tiles é **escrita pela CPU e lida pela varredura no mesmo
clock**, o que elimina qualquer cruzamento de domínio. A leitura é
registrada (um M10K não tem porta de leitura combinacional), e é por
isso que hsync/vsync/visible passam pelo atraso de um ciclo: sem ele a
imagem sairia deslocada um pixel em relação ao sincronismo.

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

**48 instruções**, cobrindo os conceitos C a B+ da rubrica. Cada uma
tem teste automatizado em `test/test_mips_cpu.py`.

> A tabela completa **opcode/funct → sinais de controle** está em
> [`docs/tabela_de_controle.md`](docs/tabela_de_controle.md). Ela é
> **gerada** por `test/test_decoder_tabela.py`, que lê os 20 sinais do
> `mips_decoder` para cada instrução — então não pode discordar do
> hardware. Regerar: `./run_tests.sh tabela`.
>
> Foi essa geração que pegou um erro deste README: a contagem estava
> escrita como "58 instruções" e "conceito B — 7", quando são 48 e 8.
> Contar uma lista dessas a mão erra; contar o que o montador conhece,
> não.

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

### Conceito B — controle e deslocamentos variáveis (8)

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
| `0x0000_0000` – `0x0000_0FFF` | RAM de dados | 4 KB (1024 × 32) |
| `0x1000_0000` – `0x1000_000F` | UART | 3 registradores |
| `0x1100_0000` – `0x1100_000F` | VGA — registradores | 2 registradores |
| `0x1200_0000` – `0x1200_12BF` | VGA — RAM de tiles | 1200 tiles, 1 palavra cada |
| `0x1300_0000` – `0x1300_000F` | Botões | 1 registrador |
| `0x1400_0000` – `0x1400_000F` | Timer | 4 registradores |
| `0x1500_0000` – `0x1500_000F` | LFSR | 1 registrador |
| `0x1600_0000` – `0x1600_000F` | Displays de 7 segmentos | 1 registrador |

### Espaço de instruções (`i_addr`)

| Faixa | Dispositivo |
|---|---|
| `0x0000_0000` – `0x0000_0FFF` | ROM (1024 × 32) |

### Como o decodificador funciona

São **dois níveis**, e os dois olham apenas **bits do endereço** —
nenhuma comparação de faixa completa:

```
d_addr(28) = 0   ->  RAM de dados
d_addr(28) = 1   ->  periférico, escolhido por d_addr(26 downto 24):

                     0 -> UART         4 -> TIMER
                     1 -> VGA regs     5 -> LFSR
                     2 -> VGA tiles    6 -> DISPLAYS
                     3 -> BOTÕES       7 -> (livre)
```

Decodificar por bits deixa o decodificador praticamente sem custo em
lógica e **fora do caminho crítico** — o que importa num processador
que já está limitado pelo caminho `ULA → RAM` (veja
[Caminho crítico](#caminho-crítico-e-fmax)).

A contrapartida é que as faixas ficam **espelhadas**: `0x1800_0004`
bate no mesmo registrador que `0x1000_0004`, porque os bits 27 e 29–31
são ignorados. Para um sistema deste tamanho isso é aceitável; a tabela
acima define os endereços canônicos, que são os que os programas usam.

Cada periférico recebe só `d_addr(3 downto 0)` — o offset do
registrador dentro dele. A exceção é a RAM de tiles, que precisa de 11
bits para endereçar 1200 posições e recebe `d_addr(12 downto 2)`.

### O teste que prova isso

`test_soc_perif.py` roda `programs/perif_test.asm` no SoC completo. O
programa escreve em **todos** os periféricos no offset `0x20` — que é
exatamente o endereço que ele usa como sentinela na RAM — e depois lê
tudo de volta, relatando o resultado pela serial, byte a byte, para o
teste decodificar.

Isso pega o que os testes de bloco **não podem** pegar: eles acionam
cada periférico com `sel` já no valor certo, então um bit trocado em
`d_addr(26 downto 24)` mandaria o acesso para o periférico vizinho e
todos continuariam passando.

---

## Os periféricos

Seis periféricos memory-mapped. Todos têm testes de bloco próprios
(acionados pelo cocotb direto nos pinos) **e** são exercitados pelo
processador em `test_soc_perif.py`.

### VGA — controlador de vídeo em modo tile

`src/vga_sync.vhd` + `src/mips_vga.vhd`

640x480 @ 60 Hz, grade de **40 × 30 tiles de 16 × 16 pixels**. Cada
posição da grade guarda um código de 4 bits que escolhe uma cor numa
paleta fixa. Pintar um bloco custa **um `sw`**.

| Endereço | Nome | Acesso | Descrição |
|---|---|---|---|
| `0x1100_0000` | `STATUS` | R | bit 0 `VBLANK` (nível)<br/>bit 1 `FRAME` (flag pegajosa, sobe a cada quadro) |
| `0x1100_0004` | `CONTROL` | R/W | bit 0 `ENABLE`<br/>bit 1 = `1` limpa `FRAME`<br/>bits 7..4 cor de fundo |
| `0x1200_0000 + 4·(y·40+x)` | tile | **W** | código de cor nos bits 3..0 |

**Por que modo tile e não framebuffer.** Um framebuffer de 640x480 com
4 bits por pixel pediria 1.228.800 bits — cabe nos 3.153.920 do chip,
mas consumiria 120 dos 308 blocos M10K e, pior, o programa precisaria
de 256 `sw` para pintar um quadrado de 16x16. Em modo tile a tela
inteira são 1200 × 4 = 4800 bits, menos de um bloco, e o jogo escreve
uma palavra por bloco. Para um Snake, onde tudo acontece numa grade, a
RAM de tiles **é** o tabuleiro.

**A flag `FRAME` é pegajosa de propósito.** A 25 MHz cabem ~420.000
instruções em cada quadro de 16,8 ms. Se a flag fosse um pulso de um
ciclo, o programa teria 40 ns para vê-la e perderia praticamente todos
os quadros. Sendo pegajosa, o quadro fica guardado até ser
reconhecido — e quando o `set` e o `clear` caem no mesmo ciclo, **o
`set` vence**: repetir um reconhecimento é melhor que perder um quadro
em silêncio.

**A RAM de tiles é write-only pela CPU.** Não é preguiça: uma porta de
leitura do lado da CPU teria que entregar o dado no mesmo ciclo do
endereço, caindo no mesmo caminho de meio período que hoje limita o
Fmax. Sendo só de escrita, a escrita acontece na borda de subida e tem
o período inteiro. O Snake mantém o tabuleiro na RAM de dados e usa a
RAM de tiles apenas como saída de vídeo.

### Botões — `KEY3..KEY0` com debounce

`src/periph_buttons.vhd`

| Endereço | Nome | Acesso | Descrição |
|---|---|---|---|
| `0x1300_0000` | `BUTTONS` | R | bits 3..0 = `KEY3..KEY0`, `1` = pressionado |

Os botões da DE0-CV são **ativos em baixo**; a inversão é feita aqui,
uma vez, para o assembly ler a lógica natural.

Dois cuidados, os dois necessários:

- **sincronização de dois estágios.** O pino não tem relação de fase
  com o clock; amostrá-lo direto pode deixar a saída metaestável, e
  dois registradores diferentes lerem valores diferentes do mesmo
  botão. É o mesmo cuidado que `uart_rx.vhd` toma com o pino da serial;
- **debounce por estabilidade**, 10 ms (250.000 ciclos). Um botão
  mecânico quica por alguns milissegundos; sem o filtro, uma apertada
  viraria várias e a cobra giraria sozinha. O nível só é aceito depois
  de ficar inalterado pela janela inteira, e **qualquer** oscilação
  zera a contagem — então um trem de quiques nunca passa.

A janela é um `generic`: a simulação a encurta para 8 ciclos, porque o
teste aperta os botões dezenas de vezes.

### Timer programável

`src/periph_timer.vhd`

| Endereço | Nome | Acesso | Descrição |
|---|---|---|---|
| `0x1400_0000` | `PERIOD` | R/W | período em ciclos; **0 desliga** |
| `0x1400_0004` | `STATUS` | R | bit 0 `EXPIRED` (flag pegajosa) |
| `0x1400_0008` | `CONTROL` | W | bit 0 = `1` limpa `EXPIRED` |
| `0x1400_000C` | `COUNT` | R | contador atual |

**Por que existem dois temporizadores no sistema.** O VGA já dá uma
base de tempo (a flag de quadro, 59,5 Hz), mas ela é *fixa*. Com o
timer o período é um número que o programa escreve, então a velocidade
do jogo é um parâmetro — e é assim que o Snake acelera quando a cobra
cresce. Os dois se complementam: **o timer decide quando o jogo avança
um passo, a flag de quadro decide quando é seguro desenhar.**

Escrever `PERIOD` reinicia a contagem. Sem isso, baixar o período com o
contador já além do novo valor faria o timer estourar imediatamente e
só voltar ao normal depois de uma volta completa de 32 bits — 171
segundos a 25 MHz.

### LFSR — gerador pseudoaleatório

`src/periph_lfsr.vhd`

| Endereço | Nome | Acesso | Descrição |
|---|---|---|---|
| `0x1500_0000` | `VALUE` | R | valor atual; **ler avança** o gerador |
| | | W | carrega uma semente (zero é substituído por 1) |

Taps **32, 22, 2, 1** — o polinômio primitivo
`x³² + x²² + x² + x + 1`. "Primitivo" é a propriedade que garante o
período máximo de 2³² − 1; um conjunto de taps escolhido a esmo
normalmente dá vários ciclos curtos e o gerador fica preso num deles.
Custa quatro XORs e 32 flip-flops.

**O estado zero é absorvente**: se os 32 bits forem zero, a
realimentação também dá zero e o registrador fica preso para sempre. Daí
o valor inicial `0x0000_0001` e a substituição de zero na semente. O
sintoma desse bug, no jogo, seria a comida nascendo sempre no mesmo
lugar.

`test_lfsr.py` reimplementa o LFSR em Python e compara **valor por
valor**: é a única forma de garantir que os taps estão certos, porque
taps errados também produzem números que *parecem* aleatórios.

### Displays de 7 segmentos

`src/periph_hex.vhd`

| Endereço | Nome | Acesso | Descrição |
|---|---|---|---|
| `0x1600_0000` | `VALUE` | R/W | 24 bits em 6 dígitos hexadecimais |

Só um registrador: a conversão de 4 bits para segmentos fica no
`top_de0cv`, que é quem conhece os pinos e a polaridade dos displays.

A pontuação é convertida para **decimal no software** (`snake.asm`,
rotina `bcd_inc`): cada nibble guarda um dígito de 0 a 9 e somar um
ponto é incrementar com propagação. São poucas instruções, e evitam pôr
no hardware um conversor binário-para-decimal (double-dabble), que seria
bem mais lógica sem nenhum conceito novo. O hardware oferece o
mecanismo, o software decide a política.

### UART

`src/uart_tx.vhd` + `src/uart_rx.vhd` + `src/mips_uart.vhd`

| Endereço | Nome | Acesso | Descrição |
|---|---|---|---|
| `0x1000_0000` | `DATA` | R/W | **escrita:** envia o byte<br/>**leitura:** byte recebido (e o **consome**) |
| `0x1000_0004` | `STATUS` | R | bit 0 `TX_READY`<br/>bit 1 `RX_VALID`<br/>bit 2 `RX_OVERRUN` |
| `0x1000_0008` | `CONTROL` | W | bit 0 = `1` limpa o overrun |

115200 bps, 8N1. O receptor passa o pino por dois flip-flops antes de
usá-lo e amostra no **centro** de cada bit, o ponto mais tolerante à
diferença entre os clocks do transmissor e do receptor.

---

## Resultados de síntese

> Números extraídos de `quartus/mips.fit.summary` (Fitter) e
> `quartus/mips.sta.rpt` (Timing Analyzer), compilação completa do
> `top_de0cv` — o **sistema inteiro**, com os seis periféricos.
>
> A ROM carregada é a `demo_bmais.asm`, que é a versionada em
> `src/mips_rom_init.vhd`. Para os números com o jogo na ROM, veja
> [a comparação por programa](#por-que-o-programa-na-rom-afeta-os-números).
> Para o processador **sozinho**, que é o escopo entregue, veja
> [Síntese: o processador sozinho](#síntese-o-processador-sozinho).

### Área e memória

| Recurso | Usado | Disponível | % |
|---|---:|---:|---:|
| **Lógica (ALMs)** | **1.747** | 18.480 | **9 %** |
| Registradores | 1.507 | — | — |
| **Memória de bloco** | **40.960 bits** | 3.153.920 | **1 %** |
| Blocos M10K | 5 | 308 | **2 %** |
| **Blocos DSP** | **6** | 66 | **9 %** |
| Pinos de I/O | 117 | 224 | 52 % |
| PLLs | **0** | 4 | 0 % |

### Para onde foi a memória

| Bloco | Bits | M10K |
|---|---:|---:|
| RAM de dados (1024 × 32) | 32.768 | 4 |
| **RAM de tiles do VGA (2048 × 4)** | **8.192** | **1** |
| **Total** | **40.960** | **5** |

A RAM de tiles **foi inferida como memória de bloco**, não em LUTs — é
o que se queria, e o motivo de a leitura ser registrada e de a porta da
CPU ser só de escrita.

A **ROM não usa M10K**: ela é combinacional (leitura sem clock, para o
fetch acontecer no mesmo ciclo), e um bloco de memória não suporta isso.
Fica em lógica, e é parte considerável das ALMs do `mips_cpu`.

O **banco de registradores também fica em lógica**: duas portas de
leitura assíncronas não são mapeáveis em M10K. São 1024 flip-flops mais
os multiplexadores de leitura — e são as 698 ALMs mais caras do
projeto.

Os **6 blocos DSP** são o multiplicador 32×32 → 64 de `mult`/`multu`.

**Nenhuma PLL.** O VGA costuma precisar de uma para sintetizar o pixel
clock de 25,175 MHz; aqui não, porque o processador já roda a 25 MHz e
os dois compartilham o clock. Veja
[Um clock só para tudo](#um-clock-só-para-tudo).

### Distribuição das ALMs pela hierarquia

| Módulo | ALMs |
|---|---:|
| `top_de0cv` (total) | **1.746,5** |
| ├ `mips_soc` | 1.690,3 |
| │ ├ `mips_cpu` | 1.268,0 |
| │ │ ├ `mips_reg_file` | **708,4** |
| │ │ ├ `ULA` principal (shifter 69,7 + somador 60,9 + flags) | 216,7 |
| │ │ ├ `mips_hilo` | 87,3 |
| │ │ ├ `mux` de escrita do banco | 77,8 |
| │ │ ├ `mips_decoder` | 29,2 |
| │ │ ├ `mips_load_extend` | 28,0 |
| │ │ └ demais (ULAs de PC+4 e branch, muxes, PC, store align) | ~104 |
| │ ├ **`mips_rom`** (combinacional, em lógica) | **131,3** |
| │ ├ `periph_timer` | 66,3 |
| │ ├ `periph_buttons` | 55,0 |
| │ ├ `mips_uart` (rx 23,2 + tx 20,3) | 48,4 |
| │ ├ **`mips_vga`** (inclui `vga_sync`, 16,5) | **36,5** |
| │ ├ `periph_lfsr` | 24,8 |
| │ ├ `periph_hex` | 7,2 |
| │ ├ `mips_ram` | **0** (inteira em M10K) |
| │ └ decodificador de endereços + mux de leitura | ~52 |
| └ displays, LEDs, divisor de clock | 56,2 |

Três coisas que esta tabela mostra:

1. **O banco de registradores é o módulo mais caro do projeto** — 708
   ALMs, 41 % do total. São 1024 flip-flops mais dois multiplexadores
   de leitura de 32 para 1, de 32 bits cada. Duas portas de leitura
   assíncronas não são mapeáveis em M10K;
2. **o controlador de vídeo inteiro custa 38 ALMs**, 2 % do projeto. O
   custo do VGA está na memória de tiles (1 bloco M10K), não em
   lógica — que é exatamente o objetivo do modo tile. Os periféricos de
   apoio somam mais que ele porque são contadores largos: 32 bits no
   timer, quatro de 18 bits no debounce dos botões;
3. **a ROM custa 131 ALMs** com este programa, e chega a 274 com o
   `snake.asm`. Ela é combinacional e fica em lógica, então seu tamanho
   acompanha o número de constantes distintas do programa — veja a
   seção abaixo.

### Como reproduzir estes números

```bash
cd quartus
quartus_sh --flow compile mips
```

Depois abra, nesta ordem:

| Arquivo | O que ler |
|---|---|
| `quartus/mips.fit.summary` | ALMs, registradores, memória de bloco, DSP, pinos |
| `quartus/mips.fit.rpt` | seção *Compilation Hierarchy*, para a divisão por módulo |
| `quartus/mips.sta.summary` | slack de setup e de hold por domínio de clock |
| `quartus/mips.sta.rpt` | seção *Slow 1100mV 85C Model Fmax Summary* |

Para o caminho crítico detalhado existe um script pronto:

```bash
cd quartus
quartus_sta -t path.tcl      # imprime os 4 piores caminhos
```

Na GUI: **Tools → Timing Analyzer**, depois *Reports → Slack → Setup* e
*Reports → Datasheet → Fmax Summary*.

### Por que o programa na ROM afeta os números

A ROM é um **array constante** em VHDL, e o Quartus faz propagação de
constantes *através* dela. Com um programa trivial na ROM ele provava
que a UART nunca recebe escrita e que `except` é sempre `'0'`, removia
**663 registradores** e reportava 210 ALMs, 0 DSP e 0 bits de
memória — números que não descrevem o processador, e sim o que sobrou
dele para aquele programa específico.

Dá para ver o efeito na própria evolução deste projeto:

| ROM | Palavras | ALMs | ALMs da ROM | Fmax `CLK_CPU` | Slack |
|---|---:|---:|---:|---:|---:|
| `vga_teste.asm` | 110 | 1.696 | 77 | 28,29 MHz | +2,328 ns |
| **`demo_bmais.asm`** | **198** | **1.747** | **131** | **28,25 MHz** | **+2,303 ns** |
| `snake.asm` | 388 | 1.883 | 274 | 26,82 MHz | +1,360 ns |

Três compilações do **mesmo RTL**, só trocando o programa na ROM.

O programa maior usa mais constantes distintas, então a ROM
combinacional fica maior e mais lenta — e ela está **dentro** do
caminho crítico (`PC → ROM → banco → ULA → RAM`). A linha em negrito é
a que está versionada em `src/mips_rom_init.vhd`, e é de onde saem os
números da tabela de área acima.

---

## Caminho crítico e Fmax

### Fmax medido

| Domínio | Fmax | Período | Rodando a | Slack de setup |
|---|---:|---:|---:|---:|
| **`CLK_CPU`** (processador + VGA) | **28,25 MHz** | 35,4 ns | **25 MHz** | **+2,303 ns** |
| `CLOCK_50` (divisor de clock) | 334,67 MHz | 3,0 ns | 50 MHz | +13,6 ns |

> Estes são os números do **sistema completo**. Para o processador
> sozinho — o escopo entregue — o Fmax sobe para 32,90 MHz e o slack
> para +4,803 ns; veja
> [Síntese: o processador sozinho](#síntese-o-processador-sozinho).

Modelo *Slow 1100mV 85C* — o pior caso: chip lento, quente, tensão
baixa. **TNS = 0,000**: nenhum caminho violado. Hold também fecha
(+0,456 ns), e a largura mínima de pulso também (+9,066 ns).

Note que **só existem dois domínios**, e o segundo é apenas o flip-flop
do divisor. O processador e o controlador de vídeo estão no mesmo
`CLK_CPU`.

### O pior caminho crítico

```
de     mips_cpu|mips_pc_reg|pc_int[8]                       (registrador do PC)
até    mips_ram|altsyncram|ram_block1a0~portb_address_reg    (endereço de leitura do M10K)

níveis de lógica     : 11
slack                : +2,303 ns   (sistema completo)
                       +4,803 ns   (processador sozinho)
```

Em termos do datapath:

```
PC -> ROM (combinacional) -> decoder + banco de registradores
   -> mux alu_src -> ULA (32 carries em cadeia) -> d_addr
   -> registrador de endereço da porta de leitura da RAM
```

Os quatro piores caminhos do projeto são variações deste mesmo, com
bits diferentes do PC na origem e bytes diferentes da RAM no destino
(`quartus_sta -t path.tcl` lista todos).

**O VGA não aparece aqui.** A RAM de tiles é escrita na borda de subida
e tem o período inteiro; os contadores de varredura são somas de
10 bits. O controlador de vídeo não chegou perto de ser o gargalo.

### Por que ESTE caminho limita a frequência

Três fatores se somam, e os três são consequência de decisões de
projeto explícitas.

**1. A ULA é um ripple-carry de 32 estágios.**

`ula_32bits` é uma cadeia de 32 células `ula_1bit`, cada uma com um full
adder — a estrutura do APS1, mantida de propósito. O carry do bit 0
precisa propagar até o bit 31 antes de o resultado ser válido, e esse
atraso cresce **linearmente** com a largura. Um somador usando a cadeia
de carry dedicada do Cyclone V seria várias vezes mais rápido, mas
descaracterizaria o trabalho estrutural do APS1.

Agrava: num processador **single-cycle** esse somador está no caminho de
*toda* instrução, em série com a busca da instrução, a leitura do banco
e a escrita — tudo num único ciclo. Não existe pipeline para quebrar o
caminho.

**2. A ROM é combinacional e está dentro do caminho.**

O fetch tem que acontecer no mesmo ciclo, então a ROM lê sem clock — e
um bloco M10K não tem porta de leitura combinacional. Ela vira lógica:
131 ALMs com o programa atual (274 com o jogo), e níveis
compartilhados com o resto do caminho. É também por isso que **o
programa carregado muda o Fmax**.

**3. O destino é capturado na borda de DESCIDA, então o orçamento é
meio período.**

A RAM de dados lê na borda de descida, o que é necessário para inferir
M10K. Isso significa que o endereço produzido pela ULA precisa estar
estável **20 ns** depois da borda de subida, e não 40 ns.

É isso que fixa o Fmax: o caminho combinacional tem que caber em METADE
do período.

### Por que o processador roda a 25 MHz

Compilado diretamente nos 50 MHz do oscilador da placa, o resultado era:

```
Fmax        = 36,84 MHz
Setup slack = -3,571 ns   (VIOLADO)
TNS         = -829,294 ns
```

**O circuito não fechava timing.** Gravado assim, funcionaria de forma
intermitente conforme temperatura e lote do chip — o tipo de falha que
aparece na demonstração e não no laboratório.

A resposta certa, dado que a ULA estrutural deve ser preservada, é
**respeitar o Fmax medido**: `top_de0cv` divide `CLOCK_50` por 2 e o
processador roda a 25 MHz, com folga positiva sobre os 26,82 MHz
medidos. A UART acompanha (`CLKS_PER_BIT` = 217 em vez de 434), então a
serial continua a 115200 bps reais.

E, por sorte útil, 25 MHz **é** o pixel clock de 640x480 — o que
transformou uma restrição de timing na simplificação central do projeto.
Veja [Um clock só para tudo](#um-clock-só-para-tudo).

### A margem depende do programa, e isso é um risco real

A folga do sistema completo vai de **+2,30 ns** com a ROM atual a
**+1,36 ns** com o `snake.asm` — de 5,8 % a 3,4 % do período. Nos dois
casos o slack é positivo no pior corner, com TNS zero e hold fechando,
então o projeto está fechado. Mas a tendência é clara: a ROM é
combinacional e está no caminho crítico, então **um programa muito
maior pode não fechar timing**.

Se isso acontecer, as saídas em ordem de preferência são dividir o
clock por 3 (16,7 MHz — e aí o VGA precisaria de PLL própria) ou
registrar a saída da ROM, o que quebraria o single-cycle.

No escopo entregue isso não é problema: o processador sozinho tem
+4,80 ns, o dobro da folga.

### O caminho que foi eliminado

Antes do divisor de clock o pior caminho era outro, e era um erro de
projeto:

```
de     PC_REGISTER|pc_int[5]
até    mips_soc|sel_uart_reg
atraso 16,989 ns  -  14 níveis  -  slack -3,571 ns
```

`sel_uart_reg` registrava a seleção do mux de leitura na borda de
descida, com a ideia de congelar a fonte enquanto a RAM entregava o
dado. Era desnecessário: num single-cycle o endereço fica estável desde
que a ULA assenta até o fim do ciclo. E, por ser capturado na borda de
descida, tinha meio ciclo de orçamento para um caminho de 17 ns.

Removê-lo tornou o mux combinacional e eliminou o caminho — e foi o que
permitiu, depois, acrescentar mais seis fontes a esse mesmo mux sem
custo de timing.

### Como melhorar (não feito, e por quê)

| Mudança | Ganho esperado | Por que não foi feita |
|---|---|---|
| Somador com cadeia de carry dedicada (`+`) | Fmax várias vezes maior | Descaracterizaria a ULA estrutural do APS1, que é entregável |
| Pipeline de 5 estágios | Fmax muito maior | A rubrica pede **single-cycle** |
| ROM em M10K com saída registrada | Tiraria 131–274 ALMs e vários níveis do caminho | O fetch passaria a custar 2 ciclos, quebrando o single-cycle |
| Somadores dedicados para PC+4 e branch | Pequeno: não estão no caminho crítico | Baixo retorno |
| RAM com leitura registrada na subida | Dobraria o orçamento do caminho | `lw` passaria a custar 2 ciclos |

---

## Programas MIPS

Todo programa é escrito em assembly, versionado em `programs/`, e
montado por `tools/asm.py` (montador próprio, escrito em Python).

| Programa | Palavras | O que faz |
|---|---:|---|
| **`snake.asm`** | **388** | **o jogo do conceito A+**, na saída VGA |
| `vga_teste.asm` | 110 | validação do hardware na placa: moldura, paleta, botões |
| `perif_test.asm` | 97 | exercita todos os periféricos e relata pela serial (usado por `test_soc_perif.py`) |
| `genius.asm` | 198 | jogo da memória pela serial |
| `uart_echo.asm` | 94 | eco com conversão para maiúscula + tabuada |
| `uart_hello.asm` | 21 | envia `MIPS!` e grava na RAM — usado pelo teste do SoC |
| `fibonacci.asm` | 38 | 12 números de Fibonacci + soma por função (`jal`/`jr`) |
| `smoke.asm` | 4 | programa mínimo, usado para validar o montador |

### O montador

`tools/asm.py` monta o subconjunto do MIPS32 exigido pela rubrica.
Suporta rótulos, as diretivas `.text` `.data` `.org` `.word` `.half`
`.byte` `.ascii` `.asciiz` `.space` `.align` `.equ`, e as
pseudo-instruções `nop` `li` `la` `move` `b` `beqz` `bnez`.

```bash
python tools/asm.py programs/snake.asm -o build/snake
#  -> build/snake.hex   uma palavra hex por linha
#  -> build/snake.mif   Memory Initialization File do Quartus
#  -> build/snake.lst   listagem endereço / código / fonte

python tools/asm.py programs/snake.asm --vhdl src/mips_rom_init.vhd
#  -> pacote VHDL com o conteúdo da ROM
```

A ROM é carregada por um **pacote VHDL gerado**, e não por leitura de
arquivo com `textio`: assim o mesmo arquivo funciona no GHDL e no
Quartus, sem depender de caminho relativo nem do suporte a `textio` na
síntese. O CI tem um job (`rom-drift`) que regenera o pacote e falha se
o arquivo versionado divergir do `.asm`.

#### `--equ`: sobrescrever constantes na montagem

```bash
python tools/asm.py programs/snake.asm --equ VEL_INICIAL=200 --vhdl ...
```

Um `--equ` da linha de comando **vence** o `.equ` do fonte. Existe por
um motivo concreto: o laço do jogo espera o timer (3.125.000 ciclos) a
cada passo, e simular isso levaria minutos por passo. O alvo `snake` da
Makefile encurta as três constantes de velocidade, e a geometria do VGA
por `generic` — então o **programa testado é o mesmo bit a bit**, sem
uma versão "de teste" do jogo para manter em sincronia.

### O jogo (conceito A+)

`snake.asm`, 388 instruções. Estruturas de dados na RAM de 4 KB:

| Faixa | Conteúdo |
|---|---|
| `0x000`–`0x07F` | variáveis do jogo |
| `0x080`–`0x87F` | corpo da cobra: fila circular de 512 posições, uma **palavra** por segmento, guardando o índice do tile |
| `0x880`–`0xD2F` | grade de ocupação: 1200 **bytes**, um por tile |
| `0xD30`–`0xFFC` | pilha, crescendo para baixo |

Três decisões do programa que valem comentário:

**A grade de ocupação é de bytes, e é aqui que `lb`/`sb` ganham o
lugar.** Ela só guarda "tem corpo aqui ou não", então um byte basta —
1200 bytes em vez de 4800. É o uso natural dos byte enables do conceito
C+: um array de bytes indexado por um índice calculado. A alternativa
seria varrer a fila do corpo a cada passo para detectar colisão, o que
custaria até 512 iterações por passo contra **um `lbu`**.

**Existe uma pilha de verdade.** As rotinas se chamam umas às outras
(`passo` → `nova_comida` → `escreve_idx`), e `jal` sobrescreve `$ra`.
Sem pilha, cada nível precisaria de um `$s` diferente para guardar o
retorno, e acrescentar um nível quebraria o de cima. Com `$sp` em
`0xFFC` e um push/pop de `$ra` nas rotinas que chamam outras, o
aninhamento é livre.

**A comida é sorteada por rejeição.** Não existe divisor em hardware, e
o campo é 38 × 28 — nenhuma potência de 2. Em vez de "dobrar" o número
sorteado (`x mod 38`, que daria viés para as posições baixas), o
programa mascara os bits baixos e **descarta** o que cair fora do campo
ou sobre a cobra, sorteando de novo. A distribuição fica uniforme. O
laço tem limite de tentativas e cai numa varredura linear se esgotar,
porque numa tela quase cheia o sorteio aleatório trava.

E a semente: o LFSR nasce com valor fixo e a placa não tem relógio de
tempo real, então toda partida teria a mesma sequência de comidas. A
fonte de entropia usada é **o jogador** — o programa conta ciclos
enquanto espera a primeira apertada. Ninguém aperta um botão no mesmo
ciclo de 40 ns duas vezes.

### Como o jogo é testado

`test/test_snake.py` roda o SoC completo com `snake.asm` na ROM e
**joga**: aciona os botões e observa o resultado.

O VPI do GHDL não expõe arrays compostos, então a RAM de tiles não pode
ser lida de fora. O teste então **espiona o barramento de dados**
(`d_addr`, `d_wdata`, `d_we`) e reconstrói a tela em Python, como um
analisador lógico faria. Isso é melhor que ler a memória, não pior: o
caminho verificado passa pelo decodificador de endereços de verdade —
uma escrita que fosse para o dispositivo errado não apareceria na tela
reconstruída.

Os nove testes: a arena é desenhada; a cobra anda sozinha um tile por
passo; o rastro vira corpo e a cauda é removida; os botões mudam a
direção; a inversão de 180° é recusada; bater na parede dá game over e
o jogo para; um botão reinicia; e um teste que **dirige a cobra até a
comida** decidindo a direção a cada passo pelo que vê na tela, e depois
confere pontuação, comida nova e crescimento. Mais um que verifica que
`except` nunca sobe.

### O outro jogo

`genius.asm` mostra uma sequência crescente de letras `A`–`D` pela
serial e pede que o jogador a repita. A sequência é diferente a cada
partida: o programa conta ciclos enquanto espera a primeira tecla e usa
a contagem como semente de um gerador congruencial linear
(`semente * 1103515245 + 12345`), implementado com `mult`/`mflo`.

A letra sai dos **bits 17..16** da semente, não dos bits baixos: num
LCG os bits menos significativos têm período curtíssimo (o bit 0
alterna `0,1,0,1…`), o que tornaria a sequência previsível. É
precisamente o problema que o periférico LFSR não tem, e foi o que
motivou fazê-lo em hardware.

---

## Estrutura do repositório

```
aps1.2/
├── run_tests.sh / run_tests.ps1   entrada única para os testes (via Docker)
├── README.md
│
├── docs/
│   └── tabela_de_controle.md      GERADO: opcode/funct -> sinais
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
│   ├── vga_sync.vhd               varredura 640x480, hsync/vsync
│   ├── mips_vga.vhd               VGA em modo tile, memory-mapped
│   ├── periph_buttons.vhd         KEY3..KEY0 com debounce
│   ├── periph_timer.vhd           timer programável
│   ├── periph_lfsr.vhd            gerador pseudoaleatório
│   ├── periph_hex.vhd             registrador dos displays
│   ├── uart_tx.vhd                transmissor serial
│   ├── uart_rx.vhd                receptor serial
│   ├── mips_uart.vhd              UART memory-mapped
│   │
│   ├── mips_word_toplevel.vhd     core + memórias (usado em simulação)
│   ├── mips_soc.vhd               SoC: core + memórias + 6 periféricos
│   ├── top_de0cv_core.vhd         TOPLEVEL só do processador (B+)
│   ├── top_de0cv.vhd              TOPLEVEL DA FPGA
│   └── toplevel_ula.vhd           toplevel auxiliar (teste da ULA em SW/LEDR)
│
├── test/                          cocotb
│   ├── Makefile                   um alvo por bloco + 'tests' para todos
│   ├── mips_harness.py            memórias modeladas em Python
│   ├── test_asm.py                montador
│   ├── test_projeto.py            consistência .qsf / Makefile / programas
│   ├── test_ula.py
│   ├── test_decoder_tabela.py     GERA a tabela de controle + testa o decoder
│   ├── test_mips_rom.py
│   ├── test_mips_ram.py
│   ├── test_mips_cpu.py           UM TESTE POR INSTRUÇÃO
│   ├── test_mips_programa.py      programa real no processador completo
│   ├── test_demo_bmais.py         os 20 resultados do demo de C a B+
│   ├── test_uart.py               protocolo serial bit a bit
│   ├── test_vga.py                temporização na geometria REAL
│   ├── test_vga_tela.py           tiles e paleta, geometria reduzida
│   ├── test_buttons.py            sincronização e debounce
│   ├── test_timer.py
│   ├── test_lfsr.py
│   ├── test_mips_soc.py           decodificador de endereços (UART)
│   ├── test_soc_perif.py          TODOS os periféricos, pelo barramento
│   └── test_snake.py              O JOGO rodando no processador
│
├── programs/                      assembly MIPS versionado
│   ├── demo_bmais.asm             demonstração de C a B+ (ENTREGA)
│   ├── snake.asm                  O JOGO (conceito A+)
│   ├── vga_teste.asm              validação do hardware na placa
│   ├── perif_test.asm             exercita todos os periféricos
│   ├── genius.asm                 jogo da memória pela serial
│   ├── uart_echo.asm              eco + tabuada
│   ├── uart_hello.asm             usado pelo teste do SoC
│   ├── fibonacci.asm              programa de verificação
│   └── smoke.asm                  programa mínimo
│
├── tools/
│   └── asm.py                     montador MIPS
│
└── quartus/
    ├── mips.qpf / mips.qsf        sistema completo (117 pinos)
    ├── mips_core.qpf / .qsf       SÓ O PROCESSADOR (conceito B+)
    ├── mips_core.sdc              restrições do projeto do core
    ├── mips.sdc                   restrições de tempo
    └── path.tcl                   imprime os piores caminhos críticos
```

---

## Decisões de projeto

### Um clock só para tudo

**A decisão que mais simplificou o projeto.**

O processador já rodava a 25 MHz por causa do Fmax medido. E 25 MHz é,
a 0,7 % de distância, o pixel clock de 640x480 @ 60 Hz. Então o VGA usa
**o mesmo clock do processador**.

O que isso elimina:

- **nenhuma PLL.** O caminho usual é sintetizar 25,175 MHz numa PLL; o
  relatório de síntese mostra 0 de 4 PLLs usadas;
- **nenhum cruzamento de domínio de clock.** A RAM de tiles é escrita
  pela CPU e lida pela varredura no mesmo clock, então é um simple
  dual-port comum — sem sincronizadores, sem FIFO, sem risco de
  metaestabilidade e sem a classe de bug mais difícil de depurar num
  projeto de FPGA;
- **nenhuma restrição de tempo extra.** O `mips.sdc` declara um clock
  derivado e acabou.

O custo é a taxa de quadro: 59,52 Hz em vez de 60,00 Hz, porque
25,000 MHz / (800 × 525) = 59,52. A especificação VESA admite bem mais
que isso, e o circuito de deflexão do monitor se tranca na frequência
que recebe. Em troca, o diagrama do sistema tem **um** domínio de clock.

### A RAM de tiles é write-only pela CPU

A CPU escreve, a varredura lê, e o processador **não consegue ler** a
RAM de tiles.

Não é limitação de preguiça. Uma porta de leitura do lado da CPU teria
que entregar o dado no mesmo ciclo do endereço — caindo exatamente no
caminho de meio período que hoje limita o Fmax (`ULA → endereço de
leitura → banco`). Sendo só de escrita, a escrita acontece na borda de
subida e tem o período inteiro, e a RAM de tiles fica **fora** do
caminho crítico.

A consequência para o software: o Snake mantém o tabuleiro na RAM de
dados (a grade de ocupação de 1200 bytes) e usa a RAM de tiles apenas
como saída de vídeo. O estado do jogo e a imagem do jogo são coisas
separadas — o que, de todo modo, é a organização certa.

### As flags de evento são pegajosas, e o `set` vence o `clear`

Tanto a flag de quadro do VGA como a de estouro do timer são
*pegajosas*: sobem no evento e ficam até o programa escrever o bit de
clear.

Se fossem pulsos de um ciclo, o programa teria 40 ns para vê-las e
perderia praticamente todos os eventos — o laço de espera ficaria preso.

E quando o evento e o clear caem no **mesmo ciclo**, o `set` vence. A
escolha é deliberada: repetir um reconhecimento é inofensivo, perder um
quadro ou uma marcação de tempo em silêncio não é.

### Geometria e constantes de tempo são `generic` / `--equ`

Dois mecanismos com o mesmo propósito: permitir que a **simulação**
encurte o que é longo no hardware, sem manter uma segunda cópia do
projeto.

| O que | Mecanismo | Real | Simulação |
|---|---|---:|---:|
| geometria do VGA | `generic` de `vga_sync`, repassado por `mips_vga` e `mips_soc` | 800 × 525 | 80 × 54 |
| janela do debounce | `generic` de `periph_buttons` | 250.000 | 8 |
| `CLKS_PER_BIT` da UART | `generic` de `mips_uart` | 217 | 8 |
| velocidade do jogo | `--equ` do montador | 3.125.000 | 200 |

O número vem de medição: com a geometria real, cada teste que precisa
saber em que pixel a varredura está gasta ~25 s de simulação só para
chegar na borda de vsync que serve de âncora. A suíte do VGA levava
**6m33s**; com a tela reduzida nos testes de conteúdo, leva **1m29s**.

O que **não** foi parametrizado: nada da lógica. A geometria real
continua verificada em `test_vga.py`, contando os 800 ciclos de linha e
as 525 linhas de quadro; e o `snake.asm` testado é o mesmo bit a bit,
tirando três constantes de velocidade.

### A tabela de sinais de controle é gerada, não escrita

[`docs/tabela_de_controle.md`](docs/tabela_de_controle.md) sai de
`test_decoder_tabela.py`, que varre as 48 instruções (a lista vem das
tabelas de codificação do próprio montador) e **lê** os 20 sinais do
`mips_decoder`.

Uma tabela de 48 linhas por 20 colunas escrita a mão tem duas
garantias: vai ter erro de digitação, e vai envelhecer na primeira
mudança do decoder. Gerada, ela não pode discordar do hardware.

Isso já se pagou: a geração pegou dois erros de contagem **neste
README** — "58 instruções" e "conceito B — 7", quando são 48 e 8.

O mesmo arquivo também trava o montador e o decoder juntos: todo opcode
que o montador monta tem que não levantar `except`, e um opcode fora da
lista tem que levantar.

### O programa relata pela serial o que o teste não consegue ver

`perif_test.asm` escreve em cada periférico, lê de volta e manda um
byte dizendo se bateu — maiúscula passou, minúscula falhou.

A razão é a armadilha nº 3 da lista abaixo: o VPI do GHDL não expõe
arrays compostos, então um teste não lê a RAM de dados nem a RAM de
tiles de fora. Mas a UART é um pino: o teste decodifica a forma de onda
bit a bit e vê exatamente o que o programa concluiu. **O processador
vira a testemunha do próprio barramento** — e cada verificação passa
pelo caminho completo CPU → decodificador → periférico → mux de
leitura → banco.

### O reset saiu do `KEY(0)`

O jogo precisa dos quatro botões para as quatro direções, e `KEY(0)`
era o reset. O reset foi para `SW(9)`, que por ser uma chave também
serve como "segurar em reset" durante a gravação.

A consequência importa para a rubrica: quem reinicia a partida depois de
um game over é o **programa**, lendo os botões pelo periférico — não um
pulso de reset do hardware. O processador nunca para de executar.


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

---

## Vídeo

**Link:** _(preencher)_

---

### Roteiro — conceito A (até 1 minuto)

> Objetivo: mostrar o processador e os periféricos funcionando na placa.
> Ritmo apertado; o cronômetro abaixo é para não estourar.

| Tempo | O que mostrar | O que dizer |
|---|---|---|
| **0:00–0:08** | Rosto ou a placa na mesa, com o monitor ligado ao lado | "APS final de DESCOMP, José Salas. Um MIPS single-cycle de 32 bits em VHDL, rodando numa DE0-CV." |
| **0:08–0:20** | Diagrama do SoC na tela (print do README) | "48 instruções, conceitos C a B+. Em volta do processador há seis periféricos mapeados em memória: VGA, UART, botões, timer, gerador aleatório e os displays. O decodificador de endereços escolhe pelo endereço, com dois níveis de bits." |
| **0:20–0:32** | `vga_teste.asm` rodando: moldura, faixa de 16 cores | "Este é o controlador de vídeo: 640x480, grade de 40 por 30 tiles de 16 pixels. A moldura fechada prova o cálculo de endereço do tile; a faixa mostra as 16 cores da paleta. E tudo isso está sendo escrito pelo processador, um `sw` por bloco." |
| **0:32–0:44** | Apertar KEY0..KEY3, um a um: blocos acendem na tela, LEDs acendem | "Os quatro botões, com sincronização e debounce em hardware. Os LEDs mostram o sinal já filtrado — se o LED acende, o processador viu a apertada." |
| **0:44–0:52** | Apontar os displays contando quadros | "Os displays estão contando quadros de vídeo, lidos da flag de sincronismo vertical: eles só avançam porque a varredura está rodando de verdade." |
| **0:52–1:00** | Terminal com `./run_tests.sh` passando (pode ser acelerado) | "224 testes automatizados em cocotb, incluindo a temporização de linha e de quadro medida na resolução real. Fecha timing a 25 MHz, com TNS zero." |

**Checklist de gravação:** `SW(8)` em `0`; ROM com
`vga_teste.asm`; monitor enquadrado junto com a placa para ficar claro
que a imagem vem dela.

---

### Roteiro — conceito A+ (até 1 minuto)

> Objetivo: deixar claro que o jogo **é** o programa executado pelo
> MIPS, e não uma animação em hardware.

| Tempo | O que mostrar | O que dizer |
|---|---|---|
| **0:00–0:07** | Placa + monitor com a arena do Snake | "Conceito A+: Snake, escrito em assembly MIPS e executado pelo processador do trabalho." |
| **0:07–0:15** | Jogar: virar com os botões, comer uma comida, pontuação mudar no HEX | "Os botões controlam a cobra, a comida é sorteada pelo LFSR em hardware, e a pontuação sai nos displays em decimal." |
| **0:15–0:30** | `snake.asm` aberto no editor, rolando pelas rotinas | "São 388 instruções. Nada disso é hardware: `jal` e `jr` para as rotinas de desenhar tile, ler input, mover e checar colisão; `lb` e `sb` para a grade de ocupação, que é um array de bytes; e uma pilha de verdade em `$sp`, porque as rotinas se aninham." |
| **0:30–0:40** | Diagrama do mapa de memória | "O jogo fala com o hardware só por `lw` e `sw`. Escrever um tile é um `sw` em `0x1200_0000` mais o índice; ler os botões é um `lw` em `0x1300_0000`. Não existe instrução de I/O." |
| **0:40–0:50** | Jogar até bater na parede: moldura fica vermelha; apertar um botão e reiniciar | "Colisão com a parede e com o próprio corpo, game over, e o reinício é o programa lendo o botão — não um reset. O processador não para de executar em nenhum momento." |
| **0:50–1:00** | Terminal com `./run_tests.sh snake` passando | "E o jogo inteiro é testado em simulação: o teste aperta os botões, espiona o barramento para reconstruir a tela, e dirige a cobra até a comida decidindo a direção pelo que vê." |

**Checklist de gravação:** `SW(8)` em `0` para a pontuação aparecer;
começar com o reset para a semente do aleatório ser diferente; comer ao
menos duas comidas antes de morrer, para a cobra ficar visivelmente
maior e o jogo visivelmente mais rápido.
