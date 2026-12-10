#!/usr/bin/env bash
# Instala o Neovim e as dependências desta config (macOS, Fedora ou Ubuntu) e
# copia ela para ~/.config/nvim. Os plugins são baixados ao abrir o nvim.
#
# Uso, de dentro do repositório clonado:
#   ./install.sh
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
NVIM_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/nvim"
LOCAL_BIN="$HOME/.local/bin"
LOCAL_OPT="$HOME/.local/opt"
# Caminho fixo usado em lua/plugins/wallcolors.lua
IMG2ITERM_DIR="$HOME/Programs/img2iterm"
IMG2ITERM_REPO="https://github.com/VictorHumberto01/img2iterm.git"

# Versões mínimas
NVIM_MIN="0.11.2"       # LazyVim
TREE_SITTER_MIN="0.26.1" # nvim-treesitter (branch main)
NODE_MIN="20.0.0"       # LSPs instalados pelo Mason
GO_MIN="1.24.0"         # gopls e img2iterm

ORIGINAL_PATH="$PATH"
SUDO=""
TMP_DIR=""

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m==>\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31m==>\033[0m %s\n' "$*" >&2; exit 1; }
has() { command -v "$1" >/dev/null 2>&1; }

cleanup() { [ -z "$TMP_DIR" ] || rm -rf "$TMP_DIR"; }
trap cleanup EXIT

# version_ge ATUAL MINIMA
version_ge() {
  [ -n "$1" ] && [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]
}

# Primeiro número de versão impresso pelo comando (vazio se não existir/não rodar)
version_of() {
  { "$@" 2>/dev/null || true; } | grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 || true
}

detect_os() {
  case "$(uname -s)" in
    Darwin) echo macos ;;
    Linux)
      [ -r /etc/os-release ] || die "Não achei /etc/os-release para identificar a distro."
      # shellcheck disable=SC1091
      . /etc/os-release
      case "${ID:-}" in
        fedora) echo fedora ;;
        ubuntu) echo ubuntu ;;
        *) die "Distro não suportada: ${ID:-desconhecida} (suportadas: Fedora e Ubuntu)." ;;
      esac
      ;;
    *) die "Sistema não suportado: $(uname -s)" ;;
  esac
}

# ---------------------------------------------------------------- macOS

install_macos() {
  if ! has brew && [ ! -x /opt/homebrew/bin/brew ] && [ ! -x /usr/local/bin/brew ]; then
    info "Instalando Homebrew..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  fi
  if [ -x /opt/homebrew/bin/brew ]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [ -x /usr/local/bin/brew ]; then
    eval "$(/usr/local/bin/brew shellenv)"
  fi

  # O compilador C (para os parsers do treesitter) vem das Command Line Tools
  if ! xcode-select -p >/dev/null 2>&1; then
    xcode-select --install || true
    die "Termine a instalação das Command Line Tools e rode o script de novo."
  fi

  local packages=(git neovim node python@3.12 go ripgrep fd fzf lazygit tree-sitter-cli chafa imagemagick)
  info "Instalando com Homebrew: ${packages[*]}"
  brew install "${packages[@]}"

  info "Instalando Nerd Font (ícones)..."
  brew install --cask font-jetbrains-mono-nerd-font ||
    warn "Não consegui instalar a Nerd Font."
}

# ---------------------------------------------------------------- Linux

install_fedora() {
  local packages=(git neovim nodejs npm python3 python3-pip golang ripgrep fd-find fzf
    gcc gcc-c++ make unzip curl tar gzip xz chafa ImageMagick wl-clipboard xclip fontconfig)
  info "Instalando com dnf: ${packages[*]}"
  $SUDO dnf install -y "${packages[@]}"

  # Opcionais: se faltarem ou forem antigos, ensure_linux_tools resolve
  $SUDO dnf install -y tree-sitter-cli || true
  $SUDO dnf install -y lazygit || true
}

install_ubuntu() {
  local packages=(git ripgrep fd-find fzf build-essential unzip curl ca-certificates tar gzip
    xz-utils python3 python3-pip python3-venv chafa imagemagick wl-clipboard xclip fontconfig)
  info "Instalando com apt: ${packages[*]}"
  $SUDO apt-get update
  $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y "${packages[@]}"

  # No Ubuntu o binário do fd se chama fdfind
  if ! has fd && has fdfind; then
    ln -sf "$(command -v fdfind)" "$LOCAL_BIN/fd"
  fi
  # neovim, node, go e lazygit do apt são antigos ou não existem:
  # ensure_linux_tools baixa as versões oficiais.
}

download() { curl -fsSL --retry 3 "$1" -o "$2"; }

ensure_neovim() {
  version_ge "$(version_of nvim --version)" "$NVIM_MIN" && return 0

  local arch
  case "$(uname -m)" in
    x86_64) arch=x86_64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) die "Arquitetura não suportada: $(uname -m)" ;;
  esac
  info "Baixando Neovim oficial..."
  download "https://github.com/neovim/neovim/releases/latest/download/nvim-linux-$arch.tar.gz" "$TMP_DIR/nvim.tar.gz"
  rm -rf "$LOCAL_OPT/nvim"
  mkdir -p "$LOCAL_OPT/nvim"
  tar -xzf "$TMP_DIR/nvim.tar.gz" -C "$LOCAL_OPT/nvim" --strip-components=1
  ln -sf "$LOCAL_OPT/nvim/bin/nvim" "$LOCAL_BIN/nvim"
}

ensure_node() {
  if has npm && version_ge "$(version_of node --version)" "$NODE_MIN"; then
    return 0
  fi

  local arch file base="https://nodejs.org/dist/latest-v22.x"
  case "$(uname -m)" in
    x86_64) arch=x64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) die "Arquitetura não suportada: $(uname -m)" ;;
  esac
  info "Baixando Node.js 22..."
  download "$base/SHASUMS256.txt" "$TMP_DIR/node.sums"
  file="$(grep -Eo "node-v[0-9.]+-linux-$arch\.tar\.xz" "$TMP_DIR/node.sums" | head -n1)"
  download "$base/$file" "$TMP_DIR/$file"
  (cd "$TMP_DIR" && grep " $file\$" node.sums | sha256sum -c --quiet -)
  rm -rf "$LOCAL_OPT/node"
  mkdir -p "$LOCAL_OPT/node"
  tar -xJf "$TMP_DIR/$file" -C "$LOCAL_OPT/node" --strip-components=1
  local bin
  for bin in node npm npx; do
    ln -sf "$LOCAL_OPT/node/bin/$bin" "$LOCAL_BIN/$bin"
  done
}

ensure_go() {
  version_ge "$(version_of go version)" "$GO_MIN" && return 0

  local arch version
  case "$(uname -m)" in
    x86_64) arch=amd64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) die "Arquitetura não suportada: $(uname -m)" ;;
  esac
  info "Baixando Go oficial..."
  download "https://go.dev/VERSION?m=text" "$TMP_DIR/go.version"
  version="$(head -n1 "$TMP_DIR/go.version")"
  download "https://go.dev/dl/$version.linux-$arch.tar.gz" "$TMP_DIR/go.tar.gz"
  rm -rf "$LOCAL_OPT/go"
  mkdir -p "$LOCAL_OPT/go"
  tar -xzf "$TMP_DIR/go.tar.gz" -C "$LOCAL_OPT/go" --strip-components=1
  ln -sf "$LOCAL_OPT/go/bin/go" "$LOCAL_BIN/go"
  ln -sf "$LOCAL_OPT/go/bin/gofmt" "$LOCAL_BIN/gofmt"
}

ensure_lazygit() {
  has lazygit && return 0

  local arch url
  case "$(uname -m)" in
    x86_64) arch=x86_64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) return 1 ;;
  esac
  info "Baixando lazygit..."
  download "https://api.github.com/repos/jesseduffield/lazygit/releases/latest" "$TMP_DIR/lazygit.json" || return 1
  url="$(grep -Eio "https://[^\"]+_linux_$arch\.tar\.gz" "$TMP_DIR/lazygit.json" | head -n1)" || return 1
  download "$url" "$TMP_DIR/lazygit.tar.gz" || return 1
  tar -xzf "$TMP_DIR/lazygit.tar.gz" -C "$LOCAL_BIN" lazygit
}

ensure_tree_sitter() {
  version_ge "$(version_of tree-sitter --version)" "$TREE_SITTER_MIN" && return 0

  info "Instalando tree-sitter-cli com npm..."
  npm install -g --prefix "$HOME/.local" tree-sitter-cli || return 1
  hash -r
  # O binário pronto exige uma glibc recente; confirma que ele roda
  version_ge "$(version_of tree-sitter --version)" "$TREE_SITTER_MIN"
}

ensure_nerd_font() {
  local dir="$HOME/.local/share/fonts/JetBrainsMonoNerd"
  [ -d "$dir" ] && return 0

  info "Instalando Nerd Font (ícones)..."
  download "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip" "$TMP_DIR/font.zip" || return 1
  mkdir -p "$dir"
  unzip -oq "$TMP_DIR/font.zip" -d "$dir"
  fc-cache -f "$dir"
}

ensure_linux_tools() {
  ensure_neovim
  ensure_node
  ensure_go
  hash -r
  ensure_lazygit || warn "Não consegui instalar o lazygit."
  ensure_tree_sitter || warn "tree-sitter-cli >= $TREE_SITTER_MIN não funcionou; os parsers podem falhar."
  ensure_nerd_font || warn "Não consegui instalar a Nerd Font."
}

# ---------------------------------------------------------------- comum

install_img2iterm() {
  [ -x "$IMG2ITERM_DIR/img2iterm" ] && return 0

  info "Compilando img2iterm (cores a partir do wallpaper)..."
  if [ ! -d "$IMG2ITERM_DIR" ]; then
    mkdir -p "$(dirname "$IMG2ITERM_DIR")"
    GIT_TERMINAL_PROMPT=0 git clone --depth 1 "$IMG2ITERM_REPO" "$IMG2ITERM_DIR" || return 1
  fi
  (cd "$IMG2ITERM_DIR" && go build -o img2iterm .)
}

copy_config() {
  if [ -d "$NVIM_DIR" ] && [ "$(cd "$NVIM_DIR" && pwd -P)" = "$SRC_DIR" ]; then
    info "A config já está em $NVIM_DIR, nada para copiar."
    return
  fi

  if [ -e "$NVIM_DIR" ] || [ -L "$NVIM_DIR" ]; then
    local backup
    backup="$NVIM_DIR.bak.$(date +%Y%m%d%H%M%S)"
    warn "Movendo config existente para $backup"
    mv "$NVIM_DIR" "$backup"
  fi

  info "Copiando config para $NVIM_DIR"
  mkdir -p "$NVIM_DIR"
  (cd "$SRC_DIR" && tar --exclude='./.git' -cf - .) | tar -xf - -C "$NVIM_DIR"
}

main() {
  [ -f "$SRC_DIR/init.lua" ] || die "Rode o script de dentro do repositório da config (init.lua não encontrado)."

  local os
  os="$(detect_os)"
  info "Sistema detectado: $os"

  TMP_DIR="$(mktemp -d)"

  if [ "$os" = macos ]; then
    install_macos
  else
    if [ "$(id -u)" -ne 0 ]; then SUDO="sudo"; fi
    mkdir -p "$LOCAL_BIN" "$LOCAL_OPT"
    export PATH="$LOCAL_BIN:$PATH"
    "install_$os"
    ensure_linux_tools
  fi

  install_img2iterm || warn "img2iterm não instalado; o tema por wallpaper não vai funcionar."

  copy_config

  if [ "$os" != macos ] && [[ ":$ORIGINAL_PATH:" != *":$LOCAL_BIN:"* ]]; then
    warn "Adicione ao seu ~/.bashrc ou ~/.zshrc:  export PATH=\"\$HOME/.local/bin:\$PATH\""
  fi
  has claude || warn "CLI 'claude' não encontrado (necessário só para o plugin claudecode)."
  info "Pronto! Escolha a fonte 'JetBrainsMono Nerd Font' no terminal e rode: nvim (os plugins são instalados na primeira abertura)"
}

main "$@"
