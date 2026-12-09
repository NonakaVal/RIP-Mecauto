#!/usr/bin/env bash
# build-windows.sh — gera o executável Windows (.exe) do MecAuto (RIP-Mecauto)
#
# Uso:
#   ./build-windows.sh [--clean] [--skip-tests] [--no-zip] [--allow-dirty]
#
# Saída (na raiz do repo):
#   dist/mecauto-windows-x86_64.exe
#   dist/mecauto-windows-x86_64.zip   (salvo --no-zip)
#   dist/SHA256SUMS
#   dist/README-Windows.txt
#
# Decisões (plano em plano-build-windows-exe.md, seção 8.1):
#   - Alvo: x86_64-pc-windows-gnu (GCC MinGW-w64) ou x86_64-pc-windows-gnullvm
#     (llvm-mingw). MSVC exigiria Windows + Visual Studio, fora do escopo de um .sh.
#   - Toolchain: rustup (stable) + alvo Windows GNU/LLVM correspondente.
#   - Linker C: x86_64-w64-mingw32-gcc / x86_64-w64-mingw32-clang — exigido pelo
#     SQLite embutido (rusqlite "bundled" compila o SQLite em C junto).
#   - Console mantido na fase 1 (não há windows_subsystem no código);
#     esconder o console é fase 2 e exige mudança no código.
#   - O .exe é portátil sozinho: o banco SQLite é criado no primeiro uso
#     em %APPDATA%\MecAuto\mecauto.sqlite3 (ou MECAUTO_DB_PATH).
#
# Pré-requisitos: rustup/cargo, alvo x86_64-pc-windows-gnu,
# x86_64-w64-mingw32-gcc (+ objdump), zip, sha256sum.
# Instalação sugerida:
#   Debian/Ubuntu: sudo apt install mingw-w64 zip
#   macOS:         brew install mingw-w64
#   CachyOS/Arch:  sudo pacman -S rustup mingw-w64-toolchain zip file
#   Rust:          https://rustup.rs  (depois: rustup target add x86_64-pc-windows-gnu)
#
set -euo pipefail

TARGET="x86_64-pc-windows-gnu"
EXE_NAME="mecauto"
DIST_DIR="dist"
CLEAN=0
SKIP_TESTS=0
NO_ZIP=0
ALLOW_DIRTY=0

usage() {
  cat <<EOF
Uso: $0 [--clean] [--skip-tests] [--no-zip] [--allow-dirty] [--help]
  --clean        limpa o alvo Windows antes do build
  --skip-tests   pula os testes no host (cargo test)
  --no-zip       não gera o .zip (gera só .exe + SHA256SUMS + README)
  --allow-dirty  permite rodar com o working tree sujo
  --help         mostra esta ajuda
EOF
}

for arg in "$@"; do
  case "$arg" in
    --clean) CLEAN=1 ;;
    --skip-tests) SKIP_TESTS=1 ;;
    --no-zip) NO_ZIP=1 ;;
    --allow-dirty) ALLOW_DIRTY=1 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Opção desconhecida: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

# 1. Ir para a raiz do repo (diretório deste script).
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Se llvm-mingw estiver instalado em /opt/llvm-mingw/bin (ex.: CachyOS/Arch),
# garante que esteja no PATH mesmo em shells que não carregam /etc/profile.d/*.sh.
if [ -d /opt/llvm-mingw/bin ] && ! command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then
  export PATH="/opt/llvm-mingw/bin:$PATH"
fi

# 2. Pré-requisitos — falha cedo, com mensagem clara.
missing=()
for cmd in cargo rustc rustup x86_64-w64-mingw32-gcc x86_64-w64-mingw32-ar x86_64-w64-mingw32-ranlib x86_64-w64-mingw32-objdump zip sha256sum file; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    missing+=("$cmd")
  fi
done
if [ "${#missing[@]}" -gt 0 ]; then
  echo "ERRO: pré-requisitos ausentes: ${missing[*]}" >&2
  if [ -f /etc/arch-release ] && command -v pacman >/dev/null 2>&1; then
    echo "No CachyOS/Arch, instale com:" >&2
    echo "  sudo pacman -S rustup mingw-w64-toolchain zip file" >&2
    echo "  rustup default stable" >&2
  elif [ -f /etc/debian_version ]; then
    echo "No Debian/Ubuntu, instale com:" >&2
    echo "  sudo apt install rustup mingw-w64 zip file" >&2
  elif command -v brew >/dev/null 2>&1; then
    echo "No macOS, instale com:" >&2
    echo "  brew install rustup mingw-w64 zip" >&2
  else
    echo "Instale Rust via rustup e o toolchain MinGW-w64 correspondente ao seu sistema." >&2
  fi
  echo "Depois instale o alvo: rustup target add $TARGET" >&2
  exit 2
fi

# Detecta se o compilador MinGW é llvm-mingw (Clang) ou GCC e escolhe o target Rust compatível.
IS_LLVM_MINGW=0
if x86_64-w64-mingw32-gcc --version 2>/dev/null | grep -qi "clang"; then
  IS_LLVM_MINGW=1
  TARGET="x86_64-pc-windows-gnullvm"
fi

echo "== Toolchain =="
rustc --version
cargo --version
x86_64-w64-mingw32-gcc --version | head -n 1
echo "Alvo Rust: $TARGET"
if ! rustup target list --installed | grep -qx "$TARGET"; then
  echo "Instalando alvo $TARGET ..."
  rustup target add "$TARGET"
fi

# 3. Sanidade do repo.
for f in Cargo.toml Cargo.lock src/main.rs; do
  if [ ! -f "$f" ]; then
    echo "ERRO: arquivo obrigatório ausente: $f (rode na raiz do repo)" >&2
    exit 2
  fi
done
if [ "$ALLOW_DIRTY" -eq 0 ] && command -v git >/dev/null 2>&1 \
   && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  if [ -n "$(git status --porcelain)" ]; then
    echo "ERRO: working tree sujo. Commite as mudanças ou use --allow-dirty." >&2
    exit 2
  fi
fi

# 4. Testes no host (não no alvo Windows): 9 testes em data.rs/storage.rs.
if [ "$SKIP_TESTS" -eq 0 ]; then
  echo "== Testes no host =="
  cargo test --locked
else
  echo "AVISO: testes pulados (--skip-tests); registrado no log."
fi

# 5. Build Windows.
if [ "$CLEAN" -eq 1 ]; then
  echo "== Limpando alvo Windows =="
  cargo clean --target "$TARGET"
fi
echo "== Build Windows ($TARGET) =="
if [ "$IS_LLVM_MINGW" -eq 1 ]; then
  export CC_x86_64_pc_windows_gnullvm="x86_64-w64-mingw32-clang"
  export AR_x86_64_pc_windows_gnullvm="x86_64-w64-mingw32-ar"
  export RANLIB_x86_64_pc_windows_gnullvm="x86_64-w64-mingw32-ranlib"
else
  export CC_x86_64_pc_windows_gnu="x86_64-w64-mingw32-gcc"
  export AR_x86_64_pc_windows_gnu="x86_64-w64-mingw32-ar"
  export RANLIB_x86_64_pc_windows_gnu="x86_64-w64-mingw32-ranlib"
fi
# Vincula o runtime estaticamente no executável, evitando dependências de DLLs
# do compilador/runtime que existem apenas na máquina usada para compilar.
export RUSTFLAGS="${RUSTFLAGS:+$RUSTFLAGS }-C target-feature=+crt-static"
cargo build --release --locked --target "$TARGET"

EXE_PATH="target/$TARGET/release/$EXE_NAME.exe"

# 6. Verificação do artefato.
if [ ! -s "$EXE_PATH" ]; then
  echo "ERRO: executável não gerado: $EXE_PATH" >&2
  exit 1
fi
echo "== Verificação do artefato =="
file "$EXE_PATH"
if ! file "$EXE_PATH" | grep -qE "PE32\+.*(x86-64.*Windows|Windows.*x86-64)"; then
  echo "ERRO: $EXE_PATH não é um PE32+ x86-64 para Windows." >&2
  exit 1
fi
# Só DLLs de sistema podem ser importadas; DLLs do MinGW quebram a portabilidade.
IMPORTS="$(x86_64-w64-mingw32-objdump -p "$EXE_PATH" | grep -i "DLL Name" || true)"
echo "$IMPORTS"
if echo "$IMPORTS" | grep -qiE "libgcc|libstdc\+\+|libwinpthread|libc\+\+|libunwind"; then
  echo "ERRO: o .exe importa DLLs do MinGW — não é portátil sozinho." >&2
  exit 1
fi
# Smoke test opcional com Wine, sem bloquear o build se não houver Wine.
if command -v wine >/dev/null 2>&1; then
  echo "== Smoke test com Wine (opcional) =="
  timeout 30 wine "$EXE_PATH" --help || echo "AVISO: smoke test com Wine falhou ou expirou; o build em si está ok."
fi

# 7. Empacotamento em dist/.
echo "== Empacotamento em $DIST_DIR/ =="
mkdir -p "$DIST_DIR"
cp "$EXE_PATH" "$DIST_DIR/mecauto-windows-x86_64.exe"
cat > "$DIST_DIR/README-Windows.txt" <<'EOF'
MecAuto — versão Windows (x86_64)
==================================

Como rodar: clique duas vezes em mecauto-windows-x86_64.exe.
Não precisa instalar nada nem levar outros arquivos junto.

Onde ficam os dados:
  O banco SQLite é criado no primeiro uso em
  %APPDATA%\MecAuto\mecauto.sqlite3
  Para usar outro caminho, defina a variável MECAUTO_DB_PATH
  antes de abrir o programa.

Backup: dentro do programa, use o backup em ZIP; ele fica na pasta
  <pasta do banco>\backups\

Console: nesta versão (fase 1) uma janela de console acompanha a GUI.
EOF
if [ "$NO_ZIP" -eq 0 ]; then
  (cd "$DIST_DIR" && zip -j mecauto-windows-x86_64.zip mecauto-windows-x86_64.exe README-Windows.txt)
fi
# Gera SHA256SUMS com exatamente os artefatos presentes.
ARTIFACTS=(mecauto-windows-x86_64.exe README-Windows.txt)
if [ "$NO_ZIP" -eq 0 ]; then
  ARTIFACTS+=(mecauto-windows-x86_64.zip)
fi
(cd "$DIST_DIR" && sha256sum "${ARTIFACTS[@]}" > SHA256SUMS)

# 8. Resumo final.
echo
echo "== Pronto =="
echo "Executável: $DIST_DIR/mecauto-windows-x86_64.exe ($(du -h "$DIST_DIR/mecauto-windows-x86_64.exe" | cut -f1))"
echo "SHA-256:"
cat "$DIST_DIR/SHA256SUMS"
CC_LABEL="GCC"
if [ "$IS_LLVM_MINGW" -eq 1 ]; then
  CC_LABEL="Clang"
fi
echo "Alvo: $TARGET | Rust: $(rustc --version) | $CC_LABEL: $(x86_64-w64-mingw32-gcc -dumpversion)"
echo "Próximo passo: testar o .exe num Windows real."
