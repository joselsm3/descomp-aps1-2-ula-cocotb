<#
.SYNOPSIS
    Roda a suite de testes cocotb dentro da imagem Docker do CI.

.DESCRIPTION
    A maquina de desenvolvimento nao tem ghdl/cocotb instalados; a imagem
    rafaelcorsi/pl-descomp-cocotb e exatamente a mesma que o GitHub Actions
    usa, entao o que passa aqui passa no CI.

.EXAMPLE
    .\run_tests.ps1             # roda todos os testes
    .\run_tests.ps1 ula         # roda so um alvo (ula | rom | ram | asm)
    .\run_tests.ps1 -Shell      # abre um shell dentro do container
#>

param(
    [string]$Target = "tests",
    [switch]$Shell
)

$ErrorActionPreference = "Stop"

$Image = "rafaelcorsi/pl-descomp-cocotb:latest"
$Repo  = $PSScriptRoot

# O Docker no Windows aceita o caminho com barras normais
$Mount = $Repo -replace '\\', '/'

docker info *> $null
if (-not $?) {
    Write-Error "O daemon do Docker nao esta rodando. Abra o Docker Desktop e tente de novo."
}

if ($Shell) {
    docker run --rm -it -v "${Mount}:/var/www" -w /var/www $Image bash
    exit $LASTEXITCODE
}

Write-Host ">>> rodando 'make $Target' em $Image"
docker run --rm -v "${Mount}:/var/www" -w /var/www $Image make -C /var/www/test $Target
exit $LASTEXITCODE
