#!/usr/bin/env python3
"""Testes de consistencia do projeto (Python puro, sem simulador).

Estes testes nao exercitam hardware: eles travam erros de INTEGRACAO,
do tipo que a suite de simulacao nao pega porque a Makefile dos testes
tem a propria lista de fontes.

Motivacao real: ao acrescentar src/mips_cpu.vhd e src/ula_shifter.vhd,
os dois foram para a lista da Makefile mas esquecidos no .qsf. Toda a
suite cocotb passou e o Quartus falhou com

    Error (12006): Node instance "CPU" instantiates undefined
                   entity "mips_cpu"

Um arquivo VHDL que ninguem registra no .qsf nao vai para a FPGA.
"""

import re
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
SRC = RAIZ / "src"
QSF = RAIZ / "quartus" / "mips.qsf"
QSF_CORE = RAIZ / "quartus" / "mips_core.qsf"
MAKEFILE = RAIZ / "test" / "Makefile"


def fontes_no_disco() -> set[str]:
    return {p.name for p in SRC.glob("*.vhd")}


def fontes_de(qsf) -> set[str]:
    # set_global_assignment -name VHDL_FILE ../src/arquivo.vhd
    return set(re.findall(r"VHDL_FILE\s+\.\./src/([\w.]+\.vhd)", qsf.read_text()))


def fontes_no_qsf() -> set[str]:
    """Fontes registradas em QUALQUER um dos projetos Quartus.

    Sao dois: mips.qsf (sistema completo, com o jogo na ROM) e
    mips_core.qsf (so o processador, com o demo do conceito B+). Cada um
    tem o seu pacote de ROM, entao um arquivo estar em so um dos dois e
    normal -- o que nao pode e nao estar em nenhum.
    """
    return fontes_de(QSF) | fontes_de(QSF_CORE)


def test_todo_vhd_esta_no_qsf():
    no_disco = fontes_no_disco()
    no_qsf = fontes_no_qsf()

    faltando = no_disco - no_qsf
    assert not faltando, (
        "arquivos em src/ que NAO estao no quartus/mips.qsf "
        f"(nao vao para a FPGA): {sorted(faltando)}"
    )


def test_qsf_nao_referencia_arquivo_inexistente():
    no_disco = fontes_no_disco()
    no_qsf = fontes_no_qsf()

    sobrando = no_qsf - no_disco
    assert not sobrando, (
        "o quartus/mips.qsf referencia arquivos que nao existem em src/: "
        f"{sorted(sobrando)}"
    )


def test_pacote_gerado_da_rom_vem_antes_de_quem_o_usa():
    """mips_rom.vhd usa work.mips_rom_init, entao a ordem importa."""
    texto = QSF.read_text()
    pos_init = texto.find("mips_rom_init.vhd")
    pos_rom = texto.find("mips_rom.vhd")
    assert pos_init != -1, "mips_rom_init.vhd nao esta no .qsf"
    assert pos_rom != -1, "mips_rom.vhd nao esta no .qsf"
    assert pos_init < pos_rom, (
        "mips_rom_init.vhd tem que vir ANTES de mips_rom.vhd no .qsf"
    )


def test_toplevel_do_qsf_existe_como_entidade():
    texto = QSF.read_text()
    m = re.search(r"TOP_LEVEL_ENTITY\s+(\w+)", texto)
    assert m, "o .qsf nao define TOP_LEVEL_ENTITY"
    top = m.group(1)

    encontrada = any(
        re.search(rf"^\s*entity\s+{top}\s+is", p.read_text(), re.M | re.I)
        for p in SRC.glob("*.vhd")
    )
    assert encontrada, (
        f"TOP_LEVEL_ENTITY e '{top}', mas nenhuma entidade com esse nome "
        "foi encontrada em src/"
    )


def test_fontes_da_makefile_existem():
    """Nenhum caminho quebrado nas listas de fontes da Makefile."""
    texto = MAKEFILE.read_text()
    referenciados = set(re.findall(r"\$\(SRC\)/([\w.]+\.vhd)", texto))
    assert referenciados, "nao achei fontes na Makefile"

    no_disco = fontes_no_disco()
    faltando = referenciados - no_disco
    assert not faltando, (
        f"a Makefile referencia arquivos que nao existem em src/: "
        f"{sorted(faltando)}"
    )


def test_programas_asm_montam_sem_erro():
    """Todo .asm versionado em programs/ tem que montar."""
    import sys
    sys.path.insert(0, str(RAIZ / "tools"))
    from asm import assemble

    asms = list((RAIZ / "programs").glob("*.asm"))
    assert asms, "nenhum programa em programs/"

    for p in asms:
        prog = assemble(p.read_text())
        assert prog.words, f"{p.name} montou vazio"
