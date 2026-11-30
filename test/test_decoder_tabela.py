#!/usr/bin/env python3
"""Tabela de sinais de controle por instrucao -- GERADA do hardware.

O DUT e o mips_decoder, que e puramente combinacional. Este modulo
varre TODAS as 48 instrucoes implementadas, aplica o opcode/funct/rt de
cada uma e le os 20 sinais de controle que saem.

Com isso ele faz duas coisas:

  1. ESCREVE docs/tabela_de_controle.md, a tabela
     opcode/funct -> sinais que o README referencia;
  2. TESTA o decoder contra os casos que separam uma instrucao da
     vizinha (ver as asserts no fim do arquivo).

POR QUE GERAR, E NAO ESCREVER A MAO

Uma tabela de 48 linhas por 20 colunas escrita a mao tem duas
garantias: vai ter erro de digitacao, e vai envelhecer na primeira
mudanca do decoder. Gerada, ela nao pode discordar do hardware --
porque ela E a leitura do hardware.

A lista de instrucoes nao e repetida aqui: ela vem das tabelas de
codificacao do tools/asm.py, que e o que monta os programas. Se o
montador conhece uma instrucao, ela aparece na tabela; se o decoder
nao a implementar, o teste falha na verificacao de 'except'.
"""

import sys
from pathlib import Path

import cocotb
from cocotb.triggers import Timer

RAIZ = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(RAIZ / "tools"))

from asm import R_TYPE, I_TYPE, REGIMM, J_TYPE   # noqa: E402

SAIDA = RAIZ / "docs" / "tabela_de_controle.md"

# os sinais que o decoder gera, na ordem em que aparecem na tabela
SINAIS = [
    ("alu_op", 4),
    ("alu_src_a", 1),
    ("alu_src_b", 2),
    ("reg_dst", 2),
    ("w_data_src", 2),
    ("write_enable", 1),
    ("control_type", 2),
    ("branch_cond", 3),
    ("is_branch", 1),
    ("mem_write", 1),
    ("mem_read", 1),
    ("mem_size", 2),
    ("mem_signed", 1),
    ("hilo_sel", 1),
    ("mult_en", 1),
    ("mult_signed", 1),
    ("hi_we", 1),
    ("lo_we", 1),
    ("except", 1),
]

# nomes legiveis para os valores dos campos multi-bit, para a tabela
# nao ser uma parede de binario
ALU_OP = {
    0x0: "ADD", 0x1: "SUB", 0x4: "AND", 0x5: "OR", 0x6: "NOR",
    0x7: "XOR", 0x8: "SLT", 0x9: "SLTU", 0xA: "SLL", 0xB: "SRL",
    0xC: "SRA", 0xD: "LUI", 0xE: "PASSB",
}
ALU_SRC_A = {0: "rs", 1: "shamt"}
ALU_SRC_B = {0: "rt", 1: "imm_s", 2: "imm_z"}
REG_DST = {0: "rd", 1: "rt", 2: "$31"}
W_DATA_SRC = {0: "ULA", 1: "MEM", 2: "PC+4", 3: "HI/LO"}
CONTROL_TYPE = {0: "PC+4", 1: "branch", 2: "jump", 3: "jr"}
MEM_SIZE = {0: "byte", 1: "half", 2: "word"}
BRANCH_COND = {
    0: "eq", 1: "ne", 2: "ltz", 3: "gez", 4: "lez", 5: "gtz",
}


def instrucoes():
    """Toda instrucao implementada, com o encode do decoder.

    Devolve (nome, grupo, opcode, funct, rt). funct e rt sao None
    quando nao participam da decodificacao.
    """
    saida = []

    for nome, (funct, _fmt) in sorted(R_TYPE.items()):
        saida.append((nome, "R", 0x00, funct, None))

    for nome, (op, _fmt) in sorted(I_TYPE.items()):
        saida.append((nome, "I", op, None, None))

    for nome, rt in sorted(REGIMM.items()):
        saida.append((nome, "REGIMM", 0x01, None, rt))

    for nome, op in sorted(J_TYPE.items()):
        saida.append((nome, "J", op, None, None))

    return saida


async def decodifica(dut, opcode, funct, rt):
    """Aplica uma instrucao no decoder e le todos os sinais."""
    dut.opcode.value = opcode
    dut.funct.value = funct if funct is not None else 0
    dut.rt.value = rt if rt is not None else 0
    await Timer(1, unit="ns")

    valores = {}
    for nome, _largura in SINAIS:
        valores[nome] = int(getattr(dut, nome).value)
    return valores


def formata(nome_sinal, valor):
    """Valor legivel para a tabela."""
    tabelas = {
        "alu_op": ALU_OP,
        "alu_src_a": ALU_SRC_A,
        "alu_src_b": ALU_SRC_B,
        "reg_dst": REG_DST,
        "w_data_src": W_DATA_SRC,
        "control_type": CONTROL_TYPE,
        "mem_size": MEM_SIZE,
        "branch_cond": BRANCH_COND,
    }
    if nome_sinal in tabelas:
        return tabelas[nome_sinal].get(valor, f"?{valor}")
    return str(valor)


# ---------------------------------------------------------------------
# geracao da tabela
# ---------------------------------------------------------------------

# colunas que valem a pena na tabela principal; o resto so aparece nas
# instrucoes em que nao esta no valor inerte
PRINCIPAIS = ["alu_op", "alu_src_a", "alu_src_b", "reg_dst",
              "w_data_src", "write_enable", "control_type"]

EXTRAS = ["branch_cond", "is_branch", "mem_write", "mem_read",
          "mem_size", "mem_signed", "hilo_sel", "mult_en",
          "mult_signed", "hi_we", "lo_we"]

# O valor "inerte" de cada sinal extra. Para mem_size o inerte NAO e
# zero: o decoder deixa SZ_WORD ("10") como padrao, e 00 significa
# byte. Trocar os dois e o erro que este mapa existe para nao cometer.
INERTE = {
    "branch_cond": 0, "is_branch": 0, "mem_write": 0, "mem_read": 0,
    "mem_size": 2, "mem_signed": 0, "hilo_sel": 0, "mult_en": 0,
    "mult_signed": 0, "hi_we": 0, "lo_we": 0,
}


def monta_markdown(linhas):
    out = []
    out.append("# Tabela de sinais de controle por instrucao")
    out.append("")
    out.append("> **Arquivo gerado.** Nao edite a mao: ele e escrito por")
    out.append("> `test/test_decoder_tabela.py`, que LE os sinais do")
    out.append("> `mips_decoder` para cada instrucao. Regerar:")
    out.append("> `./run_tests.sh tabela`.")
    out.append("")
    out.append("Os nomes dos valores seguem o cabecalho de")
    out.append("`src/mips_decoder.vhd`. Sinais que ficam no valor inerte")
    out.append("(zero) aparecem na coluna **outros** apenas quando estao")
    out.append("ativos -- caso contrario a tabela seria quase toda zeros.")
    out.append("")

    cab = ["instr", "tipo", "opcode", "funct/rt"] + PRINCIPAIS + ["outros"]
    out.append("| " + " | ".join(cab) + " |")
    out.append("|" + "|".join(["---"] * len(cab)) + "|")

    for nome, grupo, opcode, funct, rt, v in linhas:
        if funct is not None:
            campo = f"funct={funct:#04x}"
        elif rt is not None:
            campo = f"rt={rt:#04x}"
        else:
            campo = "-"

        ativos = [
            f"{s}={formata(s, v[s])}"
            for s in EXTRAS if v[s] != INERTE[s]
        ]

        cels = [f"`{nome}`", grupo, f"{opcode:#04x}", campo]
        cels += [formata(s, v[s]) for s in PRINCIPAIS]
        cels.append(", ".join(ativos) if ativos else "-")
        out.append("| " + " | ".join(cels) + " |")

    out.append("")
    out.append(f"Total: **{len(linhas)} instrucoes**.")
    out.append("")
    return "\n".join(out)


@cocotb.test()
async def test_gera_a_tabela_de_controle(dut):
    """Varre todas as instrucoes e escreve docs/tabela_de_controle.md."""
    linhas = []
    for nome, grupo, opcode, funct, rt in instrucoes():
        v = await decodifica(dut, opcode, funct, rt)
        linhas.append((nome, grupo, opcode, funct, rt, v))

    SAIDA.parent.mkdir(parents=True, exist_ok=True)
    SAIDA.write_text(monta_markdown(linhas), encoding="utf-8")

    dut._log.info(f"tabela com {len(linhas)} instrucoes -> {SAIDA}")
    # 24 R-type + 20 I-type + 2 REGIMM + 2 J-type.
    #
    # Este numero travado pegou um erro real: o README dizia "58
    # instrucoes" e "conceito B -- 7", quando sao 48 e 8. Contar a mao
    # uma lista dessas erra; contar o que o montador conhece, nao.
    assert len(linhas) == 48, (
        f"o montador conhece {len(linhas)} instrucoes, esperado 48"
    )


@cocotb.test()
async def test_nenhuma_instrucao_implementada_levanta_except(dut):
    """Toda instrucao que o montador monta, o decoder tem que decodificar.

    Se o montador e o decoder discordarem, um programa valido geraria
    except em silencio e faria a coisa errada. Este teste e o que trava
    os dois juntos.
    """
    for nome, _grupo, opcode, funct, rt in instrucoes():
        v = await decodifica(dut, opcode, funct, rt)
        assert v["except"] == 0, (
            f"'{nome}' (opcode={opcode:#04x}) levanta except: o montador "
            "a monta mas o decoder nao a implementa"
        )


@cocotb.test()
async def test_opcode_invalido_levanta_except(dut):
    """Um opcode fora da lista tem que levantar except.

    O par do teste anterior: se except nunca subisse, aquele teste
    passaria com um decoder que ignora tudo.
    """
    # 0x3F nao e usado por nenhuma instrucao implementada
    v = await decodifica(dut, 0x3F, 0, 0)
    assert v["except"] == 1, "opcode 0x3F deveria levantar except"
    assert v["write_enable"] == 0, (
        "com except o banco de registradores nao pode ser escrito"
    )
    assert v["mem_write"] == 0, "com except a memoria nao pode ser escrita"

    # e um funct de R-type invalido tambem
    v = await decodifica(dut, 0x00, 0x3F, 0)
    assert v["except"] == 1, "funct 0x3F deveria levantar except"


@cocotb.test()
async def test_os_casos_que_separam_instrucoes_vizinhas(dut):
    """Verifica os sinais que distinguem instrucoes parecidas.

    Nao e a tabela inteira -- e justamente os pontos em que um erro de
    uma linha confunde duas instrucoes, e que a tabela gerada nao
    verifica por si so (ela so reporta o que o hardware faz).
    """
    # andi usa extensao com ZERO, addi com SINAL. Trocar os dois e o
    # erro classico, e faz andi $t0,$t0,0xFFFF virar uma mascara de 32
    # bits em vez de 16.
    v = await decodifica(dut, I_TYPE["addi"][0], None, None)
    assert formata("alu_src_b", v["alu_src_b"]) == "imm_s"
    v = await decodifica(dut, I_TYPE["andi"][0], None, None)
    assert formata("alu_src_b", v["alu_src_b"]) == "imm_z"

    # sll usa shamt na entrada A da ULA; sllv usa rs
    v = await decodifica(dut, 0x00, R_TYPE["sll"][0], None)
    assert formata("alu_src_a", v["alu_src_a"]) == "shamt"
    v = await decodifica(dut, 0x00, R_TYPE["sllv"][0], None)
    assert formata("alu_src_a", v["alu_src_a"]) == "rs"

    # jal escreve PC+4 em $31; j nao escreve em registrador nenhum
    v = await decodifica(dut, J_TYPE["jal"], None, None)
    assert v["write_enable"] == 1
    assert formata("reg_dst", v["reg_dst"]) == "$31"
    assert formata("w_data_src", v["w_data_src"]) == "PC+4"
    v = await decodifica(dut, J_TYPE["j"], None, None)
    assert v["write_enable"] == 0, "j nao escreve em registrador"

    # lw le a memoria e escreve no banco; sw escreve na memoria e nao
    # toca no banco
    v = await decodifica(dut, I_TYPE["lw"][0], None, None)
    assert v["mem_read"] == 1 and v["mem_write"] == 0
    assert v["write_enable"] == 1
    assert formata("w_data_src", v["w_data_src"]) == "MEM"
    v = await decodifica(dut, I_TYPE["sw"][0], None, None)
    assert v["mem_write"] == 1 and v["mem_read"] == 0
    assert v["write_enable"] == 0, "sw nao escreve em registrador"

    # lb estende sinal, lbu estende zero -- e os dois leem UM byte
    v = await decodifica(dut, I_TYPE["lb"][0], None, None)
    assert formata("mem_size", v["mem_size"]) == "byte"
    assert v["mem_signed"] == 1
    v = await decodifica(dut, I_TYPE["lbu"][0], None, None)
    assert formata("mem_size", v["mem_size"]) == "byte"
    assert v["mem_signed"] == 0

    # mult escreve HI e LO, e NAO escreve no banco de registradores.
    #
    # Quem carrega HI e LO com o produto e o proprio mult_en dentro do
    # mips_hilo -- hi_we e lo_we sao de mthi/mtlo, e ficam em zero aqui.
    # Levanta-los junto seria redundante e esconderia um caminho.
    v = await decodifica(dut, 0x00, R_TYPE["mult"][0], None)
    assert v["mult_en"] == 1 and v["mult_signed"] == 1
    assert v["hi_we"] == 0 and v["lo_we"] == 0, (
        "mult nao deve usar hi_we/lo_we: mult_en ja carrega os dois"
    )
    assert v["write_enable"] == 0, "mult nao escreve em registrador"
    v = await decodifica(dut, 0x00, R_TYPE["multu"][0], None)
    assert v["mult_signed"] == 0, "multu tem que ser sem sinal"

    # ja mthi/mtlo levantam exatamente UM dos dois, e nao mult_en
    v = await decodifica(dut, 0x00, R_TYPE["mthi"][0], None)
    assert v["hi_we"] == 1 and v["lo_we"] == 0 and v["mult_en"] == 0
    v = await decodifica(dut, 0x00, R_TYPE["mtlo"][0], None)
    assert v["lo_we"] == 1 and v["hi_we"] == 0 and v["mult_en"] == 0

    # e mfhi/mflo leem do HI/LO para o banco, sem mexer em nada
    v = await decodifica(dut, 0x00, R_TYPE["mfhi"][0], None)
    assert formata("w_data_src", v["w_data_src"]) == "HI/LO"
    assert v["write_enable"] == 1
    v_lo = await decodifica(dut, 0x00, R_TYPE["mflo"][0], None)
    assert v_lo["hilo_sel"] != v["hilo_sel"], (
        "mfhi e mflo sairam com o mesmo hilo_sel: os dois leriam o "
        "mesmo registrador"
    )

    # bltz e bgez tem o MESMO opcode e se separam pelo campo rt
    v_ltz = await decodifica(dut, 0x01, None, REGIMM["bltz"])
    v_gez = await decodifica(dut, 0x01, None, REGIMM["bgez"])
    assert v_ltz["is_branch"] == 1 and v_gez["is_branch"] == 1
    assert v_ltz["branch_cond"] != v_gez["branch_cond"], (
        "bltz e bgez sairam com a mesma condicao: o campo rt nao esta "
        "sendo olhado"
    )
