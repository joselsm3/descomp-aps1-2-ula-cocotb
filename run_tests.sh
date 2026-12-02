#!/usr/bin/env bash
# -------------------------------------------------------------------------
# Roda a suite de testes cocotb dentro da imagem Docker do CI.
#
# A maquina de desenvolvimento nao tem ghdl/cocotb instalados; a imagem
# rafaelcorsi/pl-descomp-cocotb e exatamente a mesma que o GitHub Actions
# usa, entao o que passa aqui passa no CI.
#
# Uso:
#   ./run_tests.sh            roda todos os testes
#   ./run_tests.sh ula        roda so um alvo (ula | rom | ram | asm)
#   ./run_tests.sh -i         abre um shell dentro do container
# -------------------------------------------------------------------------

set -euo pipefail

IMAGE="rafaelcorsi/pl-descomp-cocotb:latest"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# No Git Bash do Windows o Docker precisa do caminho no formato C:/...
if command -v cygpath >/dev/null 2>&1; then
    MOUNT="$(cygpath -m "$REPO")"
else
    MOUNT="$REPO"
fi

# ...e, no mesmo ambiente, o MSYS reescreve qualquer argumento que pareca
# um caminho Unix ('/var/www' vira 'C:/Program Files/Git/var/www'), o que
# quebra -w e o -C do make. Esta variavel desliga essa conversao.
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL="*"

if ! docker info >/dev/null 2>&1; then
    echo "erro: o daemon do Docker nao esta rodando." >&2
    echo "      Abra o Docker Desktop e tente de novo." >&2
    exit 1
fi

if [ "${1:-}" = "-i" ]; then
    exec docker run --rm -it -v "$MOUNT":/var/www -w /var/www "$IMAGE" bash
fi

TARGET="${1:-tests}"

# As variaveis de ambiente que os testes leem precisam ser REPASSADAS
# para dentro do container: 'VAR=x ./run_tests.sh alvo' sozinho nao
# chega la, porque o docker run nao herda o ambiente do shell.
#
# Sem isto, CAPTURA_PASSOS=420 era silenciosamente ignorado e a captura
# saia com o valor padrao -- o que e pior que falhar, porque parece ter
# funcionado.
ENV_ARGS=()
for var in CAPTURA_PASSOS CAPTURA_VGA ROM_PROGRAM_NAME; do
    valor="${!var:-}"
    if [ -n "$valor" ]; then
        ENV_ARGS+=(-e "$var=$valor")
        echo ">>> repassando $var=$valor"
    fi
done

echo ">>> rodando 'make $TARGET' em $IMAGE"
docker run --rm ${ENV_ARGS[@]+"${ENV_ARGS[@]}"} \
    -v "$MOUNT":/var/www -w /var/www "$IMAGE" \
    make -C /var/www/test "$TARGET"
