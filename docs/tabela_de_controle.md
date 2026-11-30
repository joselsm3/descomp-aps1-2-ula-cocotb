# Tabela de sinais de controle por instrucao

> **Arquivo gerado.** Nao edite a mao: ele e escrito por
> `test/test_decoder_tabela.py`, que LE os sinais do
> `mips_decoder` para cada instrucao. Regerar:
> `./run_tests.sh tabela`.

Os nomes dos valores seguem o cabecalho de
`src/mips_decoder.vhd`. Sinais que ficam no valor inerte
(zero) aparecem na coluna **outros** apenas quando estao
ativos -- caso contrario a tabela seria quase toda zeros.

| instr | tipo | opcode | funct/rt | alu_op | alu_src_a | alu_src_b | reg_dst | w_data_src | write_enable | control_type | outros |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `add` | R | 0x00 | funct=0x20 | ADD | rs | rt | rd | ULA | 1 | PC+4 | - |
| `addu` | R | 0x00 | funct=0x21 | ADD | rs | rt | rd | ULA | 1 | PC+4 | - |
| `and` | R | 0x00 | funct=0x24 | AND | rs | rt | rd | ULA | 1 | PC+4 | - |
| `jalr` | R | 0x00 | funct=0x09 | ADD | rs | rt | rd | PC+4 | 1 | jr | - |
| `jr` | R | 0x00 | funct=0x08 | ADD | rs | rt | rd | ULA | 0 | jr | - |
| `mfhi` | R | 0x00 | funct=0x10 | ADD | rs | rt | rd | HI/LO | 1 | PC+4 | hilo_sel=1 |
| `mflo` | R | 0x00 | funct=0x12 | ADD | rs | rt | rd | HI/LO | 1 | PC+4 | - |
| `mthi` | R | 0x00 | funct=0x11 | ADD | rs | rt | rd | ULA | 0 | PC+4 | hi_we=1 |
| `mtlo` | R | 0x00 | funct=0x13 | ADD | rs | rt | rd | ULA | 0 | PC+4 | lo_we=1 |
| `mult` | R | 0x00 | funct=0x18 | ADD | rs | rt | rd | ULA | 0 | PC+4 | mult_en=1, mult_signed=1 |
| `multu` | R | 0x00 | funct=0x19 | ADD | rs | rt | rd | ULA | 0 | PC+4 | mult_en=1 |
| `nor` | R | 0x00 | funct=0x27 | NOR | rs | rt | rd | ULA | 1 | PC+4 | - |
| `or` | R | 0x00 | funct=0x25 | OR | rs | rt | rd | ULA | 1 | PC+4 | - |
| `sll` | R | 0x00 | funct=0x00 | SLL | shamt | rt | rd | ULA | 1 | PC+4 | - |
| `sllv` | R | 0x00 | funct=0x04 | SLL | rs | rt | rd | ULA | 1 | PC+4 | - |
| `slt` | R | 0x00 | funct=0x2a | SLT | rs | rt | rd | ULA | 1 | PC+4 | - |
| `sltu` | R | 0x00 | funct=0x2b | SLTU | rs | rt | rd | ULA | 1 | PC+4 | - |
| `sra` | R | 0x00 | funct=0x03 | SRA | shamt | rt | rd | ULA | 1 | PC+4 | - |
| `srav` | R | 0x00 | funct=0x07 | SRA | rs | rt | rd | ULA | 1 | PC+4 | - |
| `srl` | R | 0x00 | funct=0x02 | SRL | shamt | rt | rd | ULA | 1 | PC+4 | - |
| `srlv` | R | 0x00 | funct=0x06 | SRL | rs | rt | rd | ULA | 1 | PC+4 | - |
| `sub` | R | 0x00 | funct=0x22 | SUB | rs | rt | rd | ULA | 1 | PC+4 | - |
| `subu` | R | 0x00 | funct=0x23 | SUB | rs | rt | rd | ULA | 1 | PC+4 | - |
| `xor` | R | 0x00 | funct=0x26 | XOR | rs | rt | rd | ULA | 1 | PC+4 | - |
| `addi` | I | 0x08 | - | ADD | rs | imm_s | rt | ULA | 1 | PC+4 | - |
| `addiu` | I | 0x09 | - | ADD | rs | imm_s | rt | ULA | 1 | PC+4 | - |
| `andi` | I | 0x0c | - | AND | rs | imm_z | rt | ULA | 1 | PC+4 | - |
| `beq` | I | 0x04 | - | SUB | rs | rt | rd | ULA | 0 | PC+4 | is_branch=1 |
| `bgtz` | I | 0x07 | - | SUB | rs | rt | rd | ULA | 0 | PC+4 | branch_cond=gtz, is_branch=1 |
| `blez` | I | 0x06 | - | SUB | rs | rt | rd | ULA | 0 | PC+4 | branch_cond=lez, is_branch=1 |
| `bne` | I | 0x05 | - | SUB | rs | rt | rd | ULA | 0 | PC+4 | branch_cond=ne, is_branch=1 |
| `lb` | I | 0x20 | - | ADD | rs | imm_s | rt | MEM | 1 | PC+4 | mem_read=1, mem_size=byte, mem_signed=1 |
| `lbu` | I | 0x24 | - | ADD | rs | imm_s | rt | MEM | 1 | PC+4 | mem_read=1, mem_size=byte |
| `lh` | I | 0x21 | - | ADD | rs | imm_s | rt | MEM | 1 | PC+4 | mem_read=1, mem_size=half, mem_signed=1 |
| `lhu` | I | 0x25 | - | ADD | rs | imm_s | rt | MEM | 1 | PC+4 | mem_read=1, mem_size=half |
| `lui` | I | 0x0f | - | LUI | rs | imm_z | rt | ULA | 1 | PC+4 | - |
| `lw` | I | 0x23 | - | ADD | rs | imm_s | rt | MEM | 1 | PC+4 | mem_read=1 |
| `ori` | I | 0x0d | - | OR | rs | imm_z | rt | ULA | 1 | PC+4 | - |
| `sb` | I | 0x28 | - | ADD | rs | imm_s | rd | ULA | 0 | PC+4 | mem_write=1, mem_size=byte |
| `sh` | I | 0x29 | - | ADD | rs | imm_s | rd | ULA | 0 | PC+4 | mem_write=1, mem_size=half |
| `slti` | I | 0x0a | - | SLT | rs | imm_s | rt | ULA | 1 | PC+4 | - |
| `sltiu` | I | 0x0b | - | SLTU | rs | imm_s | rt | ULA | 1 | PC+4 | - |
| `sw` | I | 0x2b | - | ADD | rs | imm_s | rd | ULA | 0 | PC+4 | mem_write=1 |
| `xori` | I | 0x0e | - | XOR | rs | imm_z | rt | ULA | 1 | PC+4 | - |
| `bgez` | REGIMM | 0x01 | rt=0x01 | SUB | rs | rt | rd | ULA | 0 | PC+4 | branch_cond=gez, is_branch=1 |
| `bltz` | REGIMM | 0x01 | rt=0x00 | SUB | rs | rt | rd | ULA | 0 | PC+4 | branch_cond=ltz, is_branch=1 |
| `j` | J | 0x02 | - | ADD | rs | rt | rd | ULA | 0 | jump | - |
| `jal` | J | 0x03 | - | ADD | rs | rt | $31 | PC+4 | 1 | jump | - |

Total: **48 instrucoes**.
