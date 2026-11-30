#!/usr/bin/env python3
"""Testes cocotb do core do MIPS -- uma instrucao por teste.

Cada teste monta um programinha, roda no core e confere o estado final
dos registradores (despejados na memoria pelo harness) ou da memoria.
Ver test/mips_harness.py para como as memorias sao modeladas.

Cobre as 28 instrucoes do conceito C:
  add addu addi addiu sub subu slt sltu slti sltiu
  and andi or ori xor xori nor lui
  sll srl sra
  lw sw
  beq bne j jal jr
"""

import cocotb

from mips_harness import run_program

MASK = 0xFFFFFFFF


# -------------------------------------------------------------------------
# aritmeticas
# -------------------------------------------------------------------------

@cocotb.test()
async def test_add(dut):
    r = await run_program(dut, """
        li   $t0, 100
        li   $t1, 23
        add  $t2, $t0, $t1
    """, check=["$t2"])
    assert r["regs"]["$t2"] == 123, r["regs"]


@cocotb.test()
async def test_add_com_negativo(dut):
    r = await run_program(dut, """
        li   $t0, 10
        li   $t1, -3
        add  $t2, $t0, $t1
    """, check=["$t2"])
    assert r["regs"]["$t2"] == 7, r["regs"]


@cocotb.test()
async def test_addu(dut):
    r = await run_program(dut, """
        li   $t0, 0xFFFFFFFF
        li   $t1, 1
        addu $t2, $t0, $t1
    """, check=["$t2"])
    # sem excecao de overflow: da a volta para zero
    assert r["regs"]["$t2"] == 0, r["regs"]


@cocotb.test()
async def test_addi(dut):
    r = await run_program(dut, """
        li   $t0, 1000
        addi $t1, $t0, -24
    """, check=["$t1"])
    assert r["regs"]["$t1"] == 976, r["regs"]


@cocotb.test()
async def test_addi_estende_sinal(dut):
    """addi usa extensao de SINAL: 0xFFFF vale -1, nao 65535."""
    r = await run_program(dut, """
        li   $t0, 10
        addi $t1, $t0, 0xFFFF
    """, check=["$t1"])
    assert r["regs"]["$t1"] == 9, r["regs"]


@cocotb.test()
async def test_addiu(dut):
    r = await run_program(dut, """
        li    $t0, 5
        addiu $t1, $t0, 7
    """, check=["$t1"])
    assert r["regs"]["$t1"] == 12, r["regs"]


@cocotb.test()
async def test_sub(dut):
    r = await run_program(dut, """
        li  $t0, 50
        li  $t1, 80
        sub $t2, $t0, $t1
    """, check=["$t2"])
    assert r["regs"]["$t2"] == (-30) & MASK, r["regs"]


@cocotb.test()
async def test_subu(dut):
    r = await run_program(dut, """
        li   $t0, 0
        li   $t1, 1
        subu $t2, $t0, $t1
    """, check=["$t2"])
    assert r["regs"]["$t2"] == 0xFFFFFFFF, r["regs"]


# -------------------------------------------------------------------------
# comparacoes
# -------------------------------------------------------------------------

@cocotb.test()
async def test_slt(dut):
    r = await run_program(dut, """
        li  $t0, -1
        li  $t1, 1
        slt $t2, $t0, $t1
        slt $t3, $t1, $t0
    """, check=["$t2", "$t3"])
    assert r["regs"]["$t2"] == 1, r["regs"]   # -1 < 1
    assert r["regs"]["$t3"] == 0, r["regs"]   # 1 > -1


@cocotb.test()
async def test_sltu(dut):
    """sltu trata -1 como o MAIOR valor possivel, ao contrario de slt."""
    r = await run_program(dut, """
        li   $t0, -1
        li   $t1, 1
        sltu $t2, $t0, $t1
        sltu $t3, $t1, $t0
    """, check=["$t2", "$t3"])
    assert r["regs"]["$t2"] == 0, r["regs"]   # 0xFFFFFFFF > 1
    assert r["regs"]["$t3"] == 1, r["regs"]   # 1 < 0xFFFFFFFF


@cocotb.test()
async def test_slti(dut):
    r = await run_program(dut, """
        li   $t0, 5
        slti $t1, $t0, 10
        slti $t2, $t0, 5
    """, check=["$t1", "$t2"])
    assert r["regs"]["$t1"] == 1, r["regs"]
    assert r["regs"]["$t2"] == 0, r["regs"]


@cocotb.test()
async def test_sltiu(dut):
    """sltiu estende o imediato com SINAL, mas compara SEM sinal."""
    r = await run_program(dut, """
        li    $t0, 1
        sltiu $t1, $t0, -1
    """, check=["$t1"])
    # -1 estendido vira 0xFFFFFFFF; 1 < 0xFFFFFFFF sem sinal
    assert r["regs"]["$t1"] == 1, r["regs"]


# -------------------------------------------------------------------------
# logicas
# -------------------------------------------------------------------------

@cocotb.test()
async def test_and_or_xor_nor(dut):
    r = await run_program(dut, """
        li  $t0, 0xFF00FF00
        li  $t1, 0x0F0F0F0F
        and $t2, $t0, $t1
        or  $t3, $t0, $t1
        xor $t4, $t0, $t1
        nor $t5, $t0, $t1
    """, check=["$t2", "$t3", "$t4", "$t5"])
    a, b = 0xFF00FF00, 0x0F0F0F0F
    assert r["regs"]["$t2"] == a & b, r["regs"]
    assert r["regs"]["$t3"] == a | b, r["regs"]
    assert r["regs"]["$t4"] == a ^ b, r["regs"]
    assert r["regs"]["$t5"] == (~(a | b)) & MASK, r["regs"]


@cocotb.test()
async def test_andi_ori_xori_estendem_com_zero(dut):
    """andi/ori/xori usam extensao por ZERO, nao por sinal."""
    r = await run_program(dut, """
        li   $t0, 0xFFFFFFFF
        andi $t1, $t0, 0xFFFF
        ori  $t2, $zero, 0xFFFF
        xori $t3, $t0, 0xFFFF
    """, check=["$t1", "$t2", "$t3"])
    # se a extensao fosse de sinal, andi daria 0xFFFFFFFF
    assert r["regs"]["$t1"] == 0x0000FFFF, r["regs"]
    assert r["regs"]["$t2"] == 0x0000FFFF, r["regs"]
    assert r["regs"]["$t3"] == 0xFFFF0000, r["regs"]


@cocotb.test()
async def test_lui(dut):
    r = await run_program(dut, """
        lui $t0, 0x1234
    """, check=["$t0"])
    assert r["regs"]["$t0"] == 0x12340000, r["regs"]


# -------------------------------------------------------------------------
# deslocamentos por shamt
# -------------------------------------------------------------------------

@cocotb.test()
async def test_sll(dut):
    r = await run_program(dut, """
        li  $t0, 1
        sll $t1, $t0, 4
        sll $t2, $t0, 31
    """, check=["$t1", "$t2"])
    assert r["regs"]["$t1"] == 0x10, r["regs"]
    assert r["regs"]["$t2"] == 0x80000000, r["regs"]


@cocotb.test()
async def test_srl(dut):
    r = await run_program(dut, """
        li  $t0, 0x80000000
        srl $t1, $t0, 4
    """, check=["$t1"])
    assert r["regs"]["$t1"] == 0x08000000, r["regs"]


@cocotb.test()
async def test_sra_replica_o_sinal(dut):
    r = await run_program(dut, """
        li  $t0, 0x80000000
        sra $t1, $t0, 4
        li  $t2, -1
        sra $t3, $t2, 31
    """, check=["$t1", "$t3"])
    assert r["regs"]["$t1"] == 0xF8000000, r["regs"]
    assert r["regs"]["$t3"] == 0xFFFFFFFF, r["regs"]


@cocotb.test()
async def test_srl_versus_sra(dut):
    """Mesmo operando negativo: srl entra zero, sra entra um."""
    r = await run_program(dut, """
        li  $t0, -1
        srl $t1, $t0, 8
        sra $t2, $t0, 8
    """, check=["$t1", "$t2"])
    assert r["regs"]["$t1"] == 0x00FFFFFF, r["regs"]
    assert r["regs"]["$t2"] == 0xFFFFFFFF, r["regs"]


# -------------------------------------------------------------------------
# memoria
# -------------------------------------------------------------------------

@cocotb.test()
async def test_sw_e_lw(dut):
    r = await run_program(dut, """
        li $t0, 0xDEADBEEF
        sw $t0, 16($zero)
        lw $t1, 16($zero)
    """, check=["$t1"])
    assert r["mem"][16] == 0xDEADBEEF, r["mem"]
    assert r["regs"]["$t1"] == 0xDEADBEEF, r["regs"]


@cocotb.test()
async def test_lw_sw_com_offset_de_registrador(dut):
    r = await run_program(dut, """
        li $t0, 32
        li $t1, 0x11223344
        sw $t1, 8($t0)
        lw $t2, 8($t0)
    """, check=["$t2"])
    assert r["mem"][40] == 0x11223344, r["mem"]
    assert r["regs"]["$t2"] == 0x11223344, r["regs"]


@cocotb.test()
async def test_lw_com_offset_negativo(dut):
    r = await run_program(dut, """
        li $t0, 64
        li $t1, 0xCAFE
        sw $t1, -4($t0)
        lw $t2, -4($t0)
    """, check=["$t2"])
    assert r["mem"][60] == 0xCAFE, r["mem"]
    assert r["regs"]["$t2"] == 0xCAFE, r["regs"]


# -------------------------------------------------------------------------
# branches e jumps
# -------------------------------------------------------------------------

@cocotb.test()
async def test_beq_tomado(dut):
    r = await run_program(dut, """
        li  $t0, 5
        li  $t1, 5
        li  $t2, 0
        beq $t0, $t1, pulou
        li  $t2, 111        # tem que ser PULADA
    pulou:
        addi $t2, $t2, 7
    """, check=["$t2"])
    assert r["regs"]["$t2"] == 7, r["regs"]


@cocotb.test()
async def test_beq_nao_tomado(dut):
    r = await run_program(dut, """
        li  $t0, 5
        li  $t1, 6
        li  $t2, 0
        beq $t0, $t1, pulou
        li  $t2, 111        # tem que EXECUTAR
    pulou:
        addi $t2, $t2, 7
    """, check=["$t2"])
    assert r["regs"]["$t2"] == 118, r["regs"]


@cocotb.test()
async def test_bne_tomado(dut):
    r = await run_program(dut, """
        li  $t0, 5
        li  $t1, 6
        li  $t2, 0
        bne $t0, $t1, pulou
        li  $t2, 111
    pulou:
        addi $t2, $t2, 7
    """, check=["$t2"])
    assert r["regs"]["$t2"] == 7, r["regs"]


@cocotb.test()
async def test_bne_nao_tomado(dut):
    r = await run_program(dut, """
        li  $t0, 5
        li  $t1, 5
        li  $t2, 0
        bne $t0, $t1, pulou
        li  $t2, 111
    pulou:
        addi $t2, $t2, 7
    """, check=["$t2"])
    assert r["regs"]["$t2"] == 118, r["regs"]


@cocotb.test()
async def test_branch_para_tras_faz_laco(dut):
    """Laco que soma 1 cinco vezes: exercita branch com offset negativo."""
    r = await run_program(dut, """
        li  $t0, 0          # contador
        li  $t1, 5          # limite
        li  $t2, 0          # acumulador
    laco:
        addi $t2, $t2, 10
        addi $t0, $t0, 1
        bne  $t0, $t1, laco
    """, check=["$t2", "$t0"])
    assert r["regs"]["$t2"] == 50, r["regs"]
    assert r["regs"]["$t0"] == 5, r["regs"]


@cocotb.test()
async def test_j(dut):
    r = await run_program(dut, """
        li $t0, 0
        j  destino
        li $t0, 111         # tem que ser PULADA
    destino:
        addi $t0, $t0, 9
    """, check=["$t0"])
    assert r["regs"]["$t0"] == 9, r["regs"]


@cocotb.test()
async def test_jal_grava_pc_mais_4_em_ra(dut):
    """jal em 0x04 tem que gravar 0x08 em $ra."""
    r = await run_program(dut, """
        li  $t0, 0          # 0x00
        jal rotina          # 0x04  -> $ra deve virar 0x08
        j   fim             # 0x08
    rotina:
        li  $t1, 42
        j   fim
    fim:
        nop
    """, check=["$ra", "$t1"])
    assert r["regs"]["$ra"] == 0x08, f"$ra = 0x{r['regs']['$ra']:08X}"
    assert r["regs"]["$t1"] == 42, r["regs"]


@cocotb.test()
async def test_jal_e_jr_fazem_chamada_e_retorno(dut):
    """Chamada de funcao completa: jal vai, jr $ra volta."""
    r = await run_program(dut, """
        li  $t0, 0
        jal dobra
        addi $t0, $t0, 1    # executa DEPOIS do retorno
        j   fim

    dobra:
        li  $t1, 21
        add $t1, $t1, $t1
        jr  $ra

    fim:
        nop
    """, check=["$t0", "$t1"])
    assert r["regs"]["$t1"] == 42, r["regs"]
    # se o jr nao tivesse voltado, $t0 continuaria 0
    assert r["regs"]["$t0"] == 1, r["regs"]


# -------------------------------------------------------------------------
# propriedades gerais
# -------------------------------------------------------------------------

@cocotb.test()
async def test_registrador_zero_nunca_muda(dut):
    r = await run_program(dut, """
        addi $zero, $zero, 123
        li   $t0, 5
        add  $zero, $t0, $t0
    """, check=["$zero"])
    assert r["regs"]["$zero"] == 0, r["regs"]


@cocotb.test()
async def test_nenhuma_instrucao_valida_levanta_except(dut):
    r = await run_program(dut, """
        li   $t0, 1
        add  $t1, $t0, $t0
        sll  $t2, $t1, 2
        lui  $t3, 0x1234
        slt  $t4, $t0, $t1
    """, check=["$t2"])
    assert r["except"] == 0, "nenhuma dessas instrucoes deveria dar except"


# -------------------------------------------------------------------------
# conceito C+ : byte e halfword
#
# A memoria do harness e modelada por PALAVRA, e o core usa byte
# enables, entao estes testes gravam e releem pelo proprio processador:
# o que importa e que o valor visto por um load bata com o que o store
# colocou, em cada offset.
# -------------------------------------------------------------------------

@cocotb.test()
async def test_sb_e_lbu_em_todos_os_offsets(dut):
    """sb grava um byte em cada offset e lbu le de volta sem extensao."""
    r = await run_program(dut, """
        li $t0, 0x100
        li $t1, 0xAA
        li $t2, 0xBB
        li $t3, 0xCC
        li $t4, 0xDD
        sb $t1, 0($t0)
        sb $t2, 1($t0)
        sb $t3, 2($t0)
        sb $t4, 3($t0)
        lbu $s0, 0($t0)
        lbu $s1, 1($t0)
        lbu $s2, 2($t0)
        lbu $s3, 3($t0)
    """, check=["$s0", "$s1", "$s2", "$s3"])
    assert r["regs"]["$s0"] == 0xAA, r["regs"]
    assert r["regs"]["$s1"] == 0xBB, r["regs"]
    assert r["regs"]["$s2"] == 0xCC, r["regs"]
    assert r["regs"]["$s3"] == 0xDD, r["regs"]


@cocotb.test()
async def test_sb_preserva_os_outros_bytes(dut):
    """Um sb nao pode destruir os outros bytes da palavra.

    E exatamente o que os byte enables garantem -- sem eles, seria
    preciso read-modify-write.
    """
    r = await run_program(dut, """
        li $t0, 0x200
        li $t1, 0x11223344
        sw $t1, 0($t0)          # palavra conhecida
        li $t2, 0x99
        sb $t2, 1($t0)          # troca SO o byte 1
        lw $s0, 0($t0)
    """, check=["$s0"])
    # little endian: o byte 1 sao os bits 15..8
    assert r["regs"]["$s0"] == 0x11229944, (
        f"esperado 0x11229944, obtido 0x{r['regs']['$s0']:08X}"
    )


@cocotb.test()
async def test_lb_estende_sinal_e_lbu_nao(dut):
    """A diferenca entre lb e lbu: o byte 0x80 vale -128 ou 128."""
    r = await run_program(dut, """
        li $t0, 0x300
        li $t1, 0x80
        sb $t1, 0($t0)
        lb  $s0, 0($t0)         # extensao de SINAL  -> 0xFFFFFF80
        lbu $s1, 0($t0)         # extensao com ZERO  -> 0x00000080
    """, check=["$s0", "$s1"])
    assert r["regs"]["$s0"] == 0xFFFFFF80, (
        f"lb deveria estender sinal: obtido 0x{r['regs']['$s0']:08X}"
    )
    assert r["regs"]["$s1"] == 0x00000080, (
        f"lbu deveria estender com zero: obtido 0x{r['regs']['$s1']:08X}"
    )


@cocotb.test()
async def test_lb_com_sinal_em_cada_offset(dut):
    """A extensao de sinal usa o bit 7 DA FAIXA, nao o bit 31 da palavra."""
    r = await run_program(dut, """
        li $t0, 0x380
        li $t1, 0xFF
        sb $t1, 0($t0)
        sb $t1, 1($t0)
        sb $t1, 2($t0)
        sb $t1, 3($t0)
        lb $s0, 0($t0)
        lb $s1, 1($t0)
        lb $s2, 2($t0)
        lb $s3, 3($t0)
    """, check=["$s0", "$s1", "$s2", "$s3"])
    for reg in ("$s0", "$s1", "$s2", "$s3"):
        assert r["regs"][reg] == 0xFFFFFFFF, (
            f"lb de 0xFF em {reg}: esperado 0xFFFFFFFF, "
            f"obtido 0x{r['regs'][reg]:08X}"
        )


@cocotb.test()
async def test_sh_e_lhu_nos_dois_offsets(dut):
    r = await run_program(dut, """
        li $t0, 0x400
        li $t1, 0x1234
        li $t2, 0x5678
        sh $t1, 0($t0)
        sh $t2, 2($t0)
        lhu $s0, 0($t0)
        lhu $s1, 2($t0)
        lw  $s2, 0($t0)
    """, check=["$s0", "$s1", "$s2"])
    assert r["regs"]["$s0"] == 0x1234, r["regs"]
    assert r["regs"]["$s1"] == 0x5678, r["regs"]
    # little endian: a halfword do offset 0 fica nos bits baixos
    assert r["regs"]["$s2"] == 0x56781234, (
        f"palavra montada pelos dois sh: esperado 0x56781234, "
        f"obtido 0x{r['regs']['$s2']:08X}"
    )


@cocotb.test()
async def test_lh_estende_sinal_e_lhu_nao(dut):
    r = await run_program(dut, """
        li $t0, 0x480
        li $t1, 0x8000
        sh $t1, 0($t0)
        lh  $s0, 0($t0)         # -> 0xFFFF8000
        lhu $s1, 0($t0)         # -> 0x00008000
    """, check=["$s0", "$s1"])
    assert r["regs"]["$s0"] == 0xFFFF8000, (
        f"lh deveria estender sinal: obtido 0x{r['regs']['$s0']:08X}"
    )
    assert r["regs"]["$s1"] == 0x00008000, (
        f"lhu deveria estender com zero: obtido 0x{r['regs']['$s1']:08X}"
    )


@cocotb.test()
async def test_sh_preserva_a_outra_metade(dut):
    r = await run_program(dut, """
        li $t0, 0x500
        li $t1, 0xAAAABBBB
        sw $t1, 0($t0)
        li $t2, 0xCCCC
        sh $t2, 2($t0)          # troca SO a metade alta
        lw $s0, 0($t0)
    """, check=["$s0"])
    assert r["regs"]["$s0"] == 0xCCCCBBBB, (
        f"esperado 0xCCCCBBBB, obtido 0x{r['regs']['$s0']:08X}"
    )


@cocotb.test()
async def test_bytes_e_halfwords_convivem_na_mesma_palavra(dut):
    """Monta uma palavra byte a byte e confere com lw."""
    r = await run_program(dut, """
        li $t0, 0x600
        li $t1, 0
        sw $t1, 0($t0)          # zera a palavra
        li $t1, 0xDE
        li $t2, 0xAD
        li $t3, 0xBE
        li $t4, 0xEF
        sb $t4, 0($t0)
        sb $t3, 1($t0)
        sb $t2, 2($t0)
        sb $t1, 3($t0)
        lw $s0, 0($t0)
    """, check=["$s0"])
    assert r["regs"]["$s0"] == 0xDEADBEEF, (
        f"esperado 0xDEADBEEF, obtido 0x{r['regs']['$s0']:08X}"
    )


# -------------------------------------------------------------------------
# conceito B : deslocamentos variaveis, branches de comparacao, jalr
# -------------------------------------------------------------------------

@cocotb.test()
async def test_sllv_srlv_srav(dut):
    """Deslocamentos com a quantidade vinda de um registrador (rs)."""
    r = await run_program(dut, """
        li   $t0, 4             # quantidade
        li   $t1, 0x80000000    # dado
        sllv $s0, $t1, $t0
        srlv $s1, $t1, $t0
        srav $s2, $t1, $t0
    """, check=["$s0", "$s1", "$s2"])
    assert r["regs"]["$s0"] == 0x00000000, r["regs"]   # 0x8.. << 4
    assert r["regs"]["$s1"] == 0x08000000, r["regs"]   # logico
    assert r["regs"]["$s2"] == 0xF8000000, r["regs"]   # aritmetico


@cocotb.test()
async def test_shift_variavel_usa_so_5_bits_de_rs(dut):
    """A quantidade e rs(4 downto 0): os bits altos tem que ser ignorados."""
    r = await run_program(dut, """
        li   $t0, 0xFFFFFFE4    # ...11100100: os 5 bits baixos sao 00100 = 4
        li   $t1, 1
        sllv $s0, $t1, $t0
    """, check=["$s0"])
    assert r["regs"]["$s0"] == 0x10, (
        f"esperado deslocamento de 4, obtido 0x{r['regs']['$s0']:08X}"
    )


@cocotb.test()
async def test_sllv_equivale_a_sll(dut):
    """Com a mesma quantidade, a forma variavel e a imediata coincidem."""
    r = await run_program(dut, """
        li   $t0, 7
        li   $t1, 0x12345678
        sll  $s0, $t1, 7
        sllv $s1, $t1, $t0
    """, check=["$s0", "$s1"])
    assert r["regs"]["$s0"] == r["regs"]["$s1"], r["regs"]
    assert r["regs"]["$s0"] == (0x12345678 << 7) & MASK, r["regs"]


@cocotb.test()
async def test_bltz(dut):
    r = await run_program(dut, """
        li   $t0, -5
        li   $s0, 0
        bltz $t0, tomou
        li   $s0, 111
    tomou:
        addi $s0, $s0, 7
    """, check=["$s0"])
    assert r["regs"]["$s0"] == 7, r["regs"]


@cocotb.test()
async def test_bltz_nao_toma_com_zero(dut):
    """bltz e estritamente menor: zero NAO deve tomar."""
    r = await run_program(dut, """
        li   $t0, 0
        li   $s0, 0
        bltz $t0, tomou
        li   $s0, 111
    tomou:
        addi $s0, $s0, 7
    """, check=["$s0"])
    assert r["regs"]["$s0"] == 118, r["regs"]


@cocotb.test()
async def test_bgez(dut):
    """bgez toma com positivo E com zero."""
    r = await run_program(dut, """
        li   $t0, 0
        li   $s0, 0
        bgez $t0, tomou
        li   $s0, 111
    tomou:
        addi $s0, $s0, 7
    """, check=["$s0"])
    assert r["regs"]["$s0"] == 7, r["regs"]


@cocotb.test()
async def test_bgez_nao_toma_com_negativo(dut):
    r = await run_program(dut, """
        li   $t0, -1
        li   $s0, 0
        bgez $t0, tomou
        li   $s0, 111
    tomou:
        addi $s0, $s0, 7
    """, check=["$s0"])
    assert r["regs"]["$s0"] == 118, r["regs"]


@cocotb.test()
async def test_blez(dut):
    """blez toma com negativo e com zero."""
    r = await run_program(dut, """
        li   $t0, 0
        li   $s0, 0
        blez $t0, tomou
        li   $s0, 111
    tomou:
        addi $s0, $s0, 7
    """, check=["$s0"])
    assert r["regs"]["$s0"] == 7, r["regs"]


@cocotb.test()
async def test_blez_nao_toma_com_positivo(dut):
    r = await run_program(dut, """
        li   $t0, 1
        li   $s0, 0
        blez $t0, tomou
        li   $s0, 111
    tomou:
        addi $s0, $s0, 7
    """, check=["$s0"])
    assert r["regs"]["$s0"] == 118, r["regs"]


@cocotb.test()
async def test_bgtz(dut):
    r = await run_program(dut, """
        li   $t0, 5
        li   $s0, 0
        bgtz $t0, tomou
        li   $s0, 111
    tomou:
        addi $s0, $s0, 7
    """, check=["$s0"])
    assert r["regs"]["$s0"] == 7, r["regs"]


@cocotb.test()
async def test_bgtz_nao_toma_com_zero(dut):
    """bgtz e estritamente maior: zero NAO deve tomar."""
    r = await run_program(dut, """
        li   $t0, 0
        li   $s0, 0
        bgtz $t0, tomou
        li   $s0, 111
    tomou:
        addi $s0, $s0, 7
    """, check=["$s0"])
    assert r["regs"]["$s0"] == 118, r["regs"]


@cocotb.test()
async def test_branches_de_comparacao_na_fronteira(dut):
    """Os quatro branches contra zero, com -1, 0 e 1.

    Monta uma mascara de 12 bits: cada branch tomado acende um bit.
    Assim um unico teste cobre a tabela verdade inteira.
    """
    programa = []
    esperado = 0
    bit = 0
    for valor, vtxt in ((-1, "-1"), (0, "0"), (1, "1")):
        for mnem in ("bltz", "bgez", "blez", "bgtz"):
            toma = {
                "bltz": valor < 0,
                "bgez": valor >= 0,
                "blez": valor <= 0,
                "bgtz": valor > 0,
            }[mnem]
            if toma:
                esperado |= 1 << bit
            programa.append(f"""
        li   $t0, {valor}
        {mnem} $t0, tomou{bit}
        j    fim{bit}
    tomou{bit}:
        ori  $s0, $s0, {1 << bit}
    fim{bit}:
            """)
            bit += 1

    src = "        li $s0, 0\n" + "\n".join(programa)
    r = await run_program(dut, src, check=["$s0"])
    assert r["regs"]["$s0"] == esperado, (
        f"mascara de branches tomados: esperado 0b{esperado:012b}, "
        f"obtido 0b{r['regs']['$s0']:012b}"
    )


@cocotb.test()
async def test_jalr_grava_em_ra_por_padrao(dut):
    """'jalr rs' sem destino explicito grava o retorno em $ra."""
    r = await run_program(dut, """
        li   $t0, 0
        la   $t1, rotina
        jalr $t1                # $ra recebe o endereco da proxima
        addi $t0, $t0, 1        # executa DEPOIS do retorno
        j    fim

    rotina:
        li   $t2, 42
        jr   $ra

    fim:
        nop
    """, check=["$t0", "$t2"])
    assert r["regs"]["$t2"] == 42, r["regs"]
    assert r["regs"]["$t0"] == 1, "o jr $ra nao voltou para depois do jalr"


@cocotb.test()
async def test_jalr_com_destino_explicito(dut):
    """'jalr rd, rs' grava o retorno em rd, nao em $ra."""
    r = await run_program(dut, """
        li   $ra, 0
        li   $t0, 0
        la   $t1, rotina
        jalr $s1, $t1           # retorno em $s1
        addi $t0, $t0, 1
        j    fim

    rotina:
        jr   $s1                # volta usando $s1

    fim:
        nop
    """, check=["$t0", "$ra"])
    assert r["regs"]["$t0"] == 1, "o retorno por $s1 nao funcionou"
    assert r["regs"]["$ra"] == 0, "jalr com rd explicito nao deveria tocar $ra"


# -------------------------------------------------------------------------
# conceito B+ : HI/LO e multiplicacao
# -------------------------------------------------------------------------

@cocotb.test()
async def test_mult_positivos(dut):
    r = await run_program(dut, """
        li   $t0, 1000
        li   $t1, 1000
        mult $t0, $t1
        mfhi $s0
        mflo $s1
    """, check=["$s0", "$s1"])
    assert r["regs"]["$s0"] == 0, r["regs"]          # 1_000_000 cabe em 32 bits
    assert r["regs"]["$s1"] == 1000 * 1000, r["regs"]


@cocotb.test()
async def test_mult_resultado_de_64_bits(dut):
    """Produto que NAO cabe em 32 bits: HI precisa estar certo."""
    r = await run_program(dut, """
        li   $t0, 0x10000       # 2^16
        li   $t1, 0x10000       # 2^16
        mult $t0, $t1           # = 2^32 -> HI=1, LO=0
        mfhi $s0
        mflo $s1
    """, check=["$s0", "$s1"])
    assert r["regs"]["$s0"] == 1, (
        f"HI esperado 1, obtido 0x{r['regs']['$s0']:08X}"
    )
    assert r["regs"]["$s1"] == 0, (
        f"LO esperado 0, obtido 0x{r['regs']['$s1']:08X}"
    )


@cocotb.test()
async def test_mult_com_negativo(dut):
    r = await run_program(dut, """
        li   $t0, -3
        li   $t1, 5
        mult $t0, $t1           # = -15
        mfhi $s0
        mflo $s1
    """, check=["$s0", "$s1"])
    # -15 em 64 bits: HI = 0xFFFFFFFF, LO = 0xFFFFFFF1
    assert r["regs"]["$s0"] == 0xFFFFFFFF, (
        f"HI esperado 0xFFFFFFFF, obtido 0x{r['regs']['$s0']:08X}"
    )
    assert r["regs"]["$s1"] == 0xFFFFFFF1, (
        f"LO esperado 0xFFFFFFF1, obtido 0x{r['regs']['$s1']:08X}"
    )


@cocotb.test()
async def test_mult_negativo_vezes_negativo(dut):
    r = await run_program(dut, """
        li   $t0, -1
        li   $t1, -1
        mult $t0, $t1           # (-1)*(-1) = 1
        mfhi $s0
        mflo $s1
    """, check=["$s0", "$s1"])
    assert r["regs"]["$s0"] == 0, r["regs"]
    assert r["regs"]["$s1"] == 1, r["regs"]


@cocotb.test()
async def test_multu_difere_de_mult_no_hi(dut):
    """O caso que separa mult de multu.

    0xFFFFFFFF * 0xFFFFFFFF:
      mult  (como -1 * -1 = 1)       -> HI=0x00000000  LO=0x00000001
      multu (como 2^32-1 ao quadrado)-> HI=0xFFFFFFFE  LO=0x00000001
    LO coincide; HI nao.
    """
    r = await run_program(dut, """
        li    $t0, 0xFFFFFFFF
        li    $t1, 0xFFFFFFFF

        mult  $t0, $t1
        mfhi  $s0
        mflo  $s1

        multu $t0, $t1
        mfhi  $s2
        mflo  $s3
    """, check=["$s0", "$s1", "$s2", "$s3"])
    assert r["regs"]["$s0"] == 0x00000000, (
        f"mult HI esperado 0, obtido 0x{r['regs']['$s0']:08X}"
    )
    assert r["regs"]["$s1"] == 0x00000001, r["regs"]
    assert r["regs"]["$s2"] == 0xFFFFFFFE, (
        f"multu HI esperado 0xFFFFFFFE, obtido 0x{r['regs']['$s2']:08X}"
    )
    assert r["regs"]["$s3"] == 0x00000001, r["regs"]


@cocotb.test()
async def test_mult_nos_limites_de_32_bits(dut):
    """Operandos nos extremos da faixa com sinal."""
    r = await run_program(dut, """
        li   $t0, 0x80000000    # menor negativo (-2^31)
        li   $t1, 0x7FFFFFFF    # maior positivo (2^31 - 1)
        mult $t0, $t1
        mfhi $s0
        mflo $s1
    """, check=["$s0", "$s1"])
    esperado = ((-(2**31)) * (2**31 - 1)) & ((1 << 64) - 1)
    assert r["regs"]["$s0"] == (esperado >> 32), (
        f"HI esperado 0x{esperado >> 32:08X}, obtido 0x{r['regs']['$s0']:08X}"
    )
    assert r["regs"]["$s1"] == (esperado & 0xFFFFFFFF), (
        f"LO esperado 0x{esperado & 0xFFFFFFFF:08X}, "
        f"obtido 0x{r['regs']['$s1']:08X}"
    )


@cocotb.test()
async def test_mult_por_zero(dut):
    r = await run_program(dut, """
        li   $t0, 0x12345678
        li   $t1, 0
        mult $t0, $t1
        mfhi $s0
        mflo $s1
    """, check=["$s0", "$s1"])
    assert r["regs"]["$s0"] == 0, r["regs"]
    assert r["regs"]["$s1"] == 0, r["regs"]


@cocotb.test()
async def test_mthi_e_mtlo(dut):
    """Escrita direta em HI e LO, lida de volta por mfhi/mflo."""
    r = await run_program(dut, """
        li   $t0, 0xCAFEBABE
        li   $t1, 0xDEADBEEF
        mthi $t0
        mtlo $t1
        mfhi $s0
        mflo $s1
    """, check=["$s0", "$s1"])
    assert r["regs"]["$s0"] == 0xCAFEBABE, (
        f"HI esperado 0xCAFEBABE, obtido 0x{r['regs']['$s0']:08X}"
    )
    assert r["regs"]["$s1"] == 0xDEADBEEF, (
        f"LO esperado 0xDEADBEEF, obtido 0x{r['regs']['$s1']:08X}"
    )


@cocotb.test()
async def test_mult_sobrescreve_mthi_mtlo(dut):
    """Uma multiplicacao depois de mthi/mtlo substitui os dois valores."""
    r = await run_program(dut, """
        li   $t0, 0xFFFFFFFF
        mthi $t0
        mtlo $t0
        li   $t1, 6
        li   $t2, 7
        mult $t1, $t2           # 42 -> HI=0, LO=42
        mfhi $s0
        mflo $s1
    """, check=["$s0", "$s1"])
    assert r["regs"]["$s0"] == 0, r["regs"]
    assert r["regs"]["$s1"] == 42, r["regs"]


@cocotb.test()
async def test_hi_lo_sobrevivem_a_outras_instrucoes(dut):
    """HI e LO sao registradores de verdade: guardam o valor."""
    r = await run_program(dut, """
        li   $t0, 123
        li   $t1, 456
        mult $t0, $t1
        li   $t2, 1             # varias instrucoes no meio
        add  $t3, $t2, $t2
        sll  $t4, $t3, 4
        lui  $t5, 0x1234
        mflo $s0                # LO ainda tem 123*456
    """, check=["$s0"])
    assert r["regs"]["$s0"] == 123 * 456, r["regs"]
