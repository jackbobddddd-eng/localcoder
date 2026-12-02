#!/bin/sh
# localcoder installer — Apple Silicon, macOS.
#
# Installs Ollama if it is missing, pulls one coding model, and puts the
# localcoder command on your PATH. Nothing else, and nothing that phones home.
set -eu

MODEL="${LOCALCODER_MODEL:-qwen2.5-coder:7b}"
BIN_DIR="${LOCALCODER_BIN:-$HOME/.local/bin}"
REPO_RAW="https://raw.githubusercontent.com/jackbobddddd-eng/localcoder/main"

say()  { printf '  %s\n' "$*"; }
die()  { printf '\n  error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

printf '\nlocalcoder installer\n\n'

# --- 1. is this the right machine? ---------------------------------------
[ "$(uname -s)" = "Darwin" ] || die "this installer is for macOS only"
[ "$(uname -m)" = "arm64" ] || die "needs Apple Silicon (M1 or later); Intel Macs are too slow for this model"

RAM_BYTES=$(sysctl -n hw.memsize)
RAM_GB=$((RAM_BYTES / 1073741824))
say "Mac: $(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo 'Apple Silicon'), ${RAM_GB} GB RAM"
[ "$RAM_GB" -ge 8 ] || die "needs at least 8 GB RAM; found ${RAM_GB} GB"

# pick a model that fits the machine rather than failing later
if [ "$RAM_GB" -lt 12 ]; then
  MODEL="qwen2.5-coder:1.5b"
  say "under 12 GB RAM, so using the smaller model: $MODEL"
elif [ "$RAM_GB" -ge 24 ] && [ -z "${LOCALCODER_MODEL:-}" ]; then
  MODEL="qwen2.5-coder:14b"
  say "24 GB or more, so using the larger model: $MODEL"
fi

# --- 2. Ollama ------------------------------------------------------------
if have ollama; then
  say "Ollama already installed"
else
  say "installing Ollama…"
  if have brew; then
    brew install ollama
  else
    # the official installer; needs no Homebrew
    curl -fsSL https://ollama.com/install.sh | sh
  fi
  have ollama || die "Ollama did not install; try 'brew install ollama'"
fi

# start the server if it is not running
if ! curl -fsS http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
  say "starting the Ollama server…"
  if have brew && brew services list 2>/dev/null | grep -q '^ollama'; then
    brew services start ollama >/dev/null 2>&1 || true
  else
    nohup ollama serve >/dev/null 2>&1 &
  fi
  i=0
  while [ "$i" -lt 30 ]; do
    curl -fsS http://127.0.0.1:11434/api/tags >/dev/null 2>&1 && break
    i=$((i + 1)); sleep 1
  done
fi
curl -fsS http://127.0.0.1:11434/api/tags >/dev/null 2>&1 \
  || die "Ollama is installed but not answering on 127.0.0.1:11434"

# --- 3. the model ---------------------------------------------------------
if ollama list 2>/dev/null | awk '{print $1}' | grep -qx "$MODEL"; then
  say "model already pulled: $MODEL"
else
  say "pulling $MODEL (this is the slow part, once)…"
  ollama pull "$MODEL" || die "could not pull $MODEL"
fi

# --- 4. the localcoder command -------------------------------------------
mkdir -p "$BIN_DIR"
say "installing localcoder to $BIN_DIR"
curl -fsSL "$REPO_RAW/localcoder" -o "$BIN_DIR/localcoder" \
  || die "could not download localcoder"
chmod +x "$BIN_DIR/localcoder"
printf '%s\n' "$MODEL" > "$BIN_DIR/.localcoder-model"

# --- 5. PATH --------------------------------------------------------------
case ":$PATH:" in
  *":$BIN_DIR:"*) say "$BIN_DIR is already on your PATH" ;;
  *)
    SHELL_RC="$HOME/.zshrc"
    [ -n "${BASH_VERSION:-}" ] && [ -f "$HOME/.bash_profile" ] && SHELL_RC="$HOME/.bash_profile"
    if ! grep -q 'localcoder bin' "$SHELL_RC" 2>/dev/null; then
      {
        printf '\n# localcoder bin\n'
        printf 'export PATH="%s:$PATH"\n' "$BIN_DIR"
      } >> "$SHELL_RC"
      say "added $BIN_DIR to PATH in $SHELL_RC"
    fi
    ;;
esac

printf '\ndone.\n\n'
say "open a new terminal, or run:  export PATH=\"$BIN_DIR:\$PATH\""
say "then:                          localcoder"
printf '\n  model: %s\n' "$MODEL"
printf '  everything runs on this Mac; nothing is sent anywhere\n\n'
