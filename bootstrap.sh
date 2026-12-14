#!/usr/bin/env bash
# Run this script directly on the Linux GPU host. Do not source it.
set -euo pipefail
usage() {
  cat <<'HELP'
bash bootstrap.sh [--dry-run] [system|git|proxy|conda|codex|env ...]
All modules run by default. The system module requires apt and root or passwordless sudo.
The git module sets the current user's global Git identity.
The env module creates ~/.config/llm-bootstrap/env.sh. Source it manually.
Optional variables
  CONDA_DIR          Defaults to ~/miniconda3
  MINICONDA_VERSION  Defaults to latest. Accepts the version from the installer filename.
  CODEX_VERSION      Defaults to latest. Accepts a numeric version without the leading v.
  CLASH_REF          Defaults to HEAD. Set a Git commit to pin the installer.
  CACHE_DIR          Download cache. You can prepopulate it with matching filenames.
  OFFLINE=1          Use local files only. Skip apt and online clashctl installation.
  MINICONDA_SHA256 / CODEX_SHA256 / CLASH_SHA256  Optional checksums
Version settings do not replace existing installations.
HELP
}
dry=0
modules=()
for arg in "$@"; do
  case "$arg" in
    -h|--help) usage; exit 0 ;;
    --dry-run) dry=1 ;;
    system|git|proxy|conda|codex|env) modules+=("$arg") ;;
    *) usage >&2; exit 2 ;;
  esac
done
if (( ! ${#modules[@]} )); then modules=(system git proxy conda codex env); fi
arch=$(uname -m)
case "$arch" in x86_64|aarch64) ;; arm64) arch=aarch64 ;; *) echo "Unsupported architecture $arch" >&2; exit 2 ;; esac
if (( ! dry )) && [[ $(uname -s) != Linux ]]; then echo 'Run this script on the remote Linux host Linux Run this script on the remote Linux host' >&2; exit 2; fi
prefix=${CONDA_DIR:-$HOME/miniconda3}
cache=${CACHE_DIR:-$HOME/.cache/llm-bootstrap}
cfg=$HOME/.config/llm-bootstrap
bin=$HOME/.local/bin
export PATH="$bin:$PATH"
offline=${OFFLINE:-0}
packages=(git git-lfs curl wget rsync tmux vim unzip zip zstd ca-certificates openssh-client
  build-essential cmake ninja-build ccache pkg-config htop nvtop ncdu lsof sysstat
  ripgrep jq tree fzf iproute2 iputils-ping dnsutils netcat-openbsd tar gzip bzip2)
fail() { echo "[ERROR] $*" >&2; exit 1; }
skip() { echo "[SKIP] $*" >&2; exit 3; }
fetch() {
  local url=$1 sum=$2
  file="$cache/${url##*/}"
  echo "$url -> $file"
  if (( dry )); then return; fi
  mkdir -p "$cache"
  if [[ ! -f $file ]]; then
    [[ $offline != 1 ]] || fail "Missing file $file"
    curl -q -fSL --retry 3 --connect-timeout 15 --proto '=https' --proto-redir '=https' \
      "$url" -o "$tmp/download"
    mv "$tmp/download" "$file"
  fi
  if [[ -n $sum ]]; then
    [[ $(sha256sum < "$file" | cut -d ' ' -f1) == "$sum" ]] || fail "Checksum mismatch for $file"
  fi
}
system_tools() {
  local -a admin=() missing=()
  local p
  if (( dry )); then echo "apt: ${packages[*]}"; return; fi
  [[ $offline != 1 ]] || skip 'Skipping apt in offline mode'
  command -v apt-get >/dev/null || skip 'apt-get is unavailable'
  if (( EUID != 0 )); then
    sudo -n true 2>/dev/null || skip 'Passwordless sudo is unavailable. Continuing with user-level modules.'
    admin=(sudo -n)
  fi
  for p in "${packages[@]}"; do
    if [[ $(dpkg-query -W -f='${Status}' "$p" 2>/dev/null || true) != 'install ok installed' ]]; then
      missing+=("$p")
    fi
  done
  if (( ! ${#missing[@]} )); then return; fi
  "${admin[@]}" apt-get update
  local -a available=() unavailable=()
  for p in "${missing[@]}"; do
    if LC_ALL=C apt-cache policy "$p" | grep -E 'Candidate: [0-9]' >/dev/null; then
      available+=("$p")
    else
      unavailable+=("$p")
    fi
  done
  if (( ${#available[@]} )); then
    "${admin[@]}" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends --no-remove "${available[@]}"
  fi
  if (( ${#unavailable[@]} )); then skip "Packages unavailable in configured repositories ${unavailable[*]}"; fi
}
proxy_tool() {
  if [[ -f $cfg/clash-installed ]] || command -v clashctl >/dev/null; then echo 'Keeping the existing clashctl installation'; return; fi
  [[ $offline != 1 ]] || skip 'Installing clashctl requires network access'
  fetch "https://raw.githubusercontent.com/nelvko/clashctl/${CLASH_REF:-HEAD}/install.sh" "${CLASH_SHA256:-}"
  if (( dry )); then return; fi
  mkdir -p "$cfg"
  bash -s -- < "$file"
  touch "$cfg/clash-installed"
}
conda_tool() {
  [[ $prefix == /* && $prefix != *' '* ]] || fail 'CONDA_DIR must be an absolute path without spaces'
  if [[ ! -x $prefix/bin/conda ]]; then
    [[ ! -e $prefix ]] || fail "Keeping existing directory $prefix"
    fetch "https://repo.anaconda.com/miniconda/Miniconda3-${MINICONDA_VERSION:-latest}-Linux-$arch.sh" "${MINICONDA_SHA256:-}"
    if (( dry )); then return; fi
    mkdir -p "$(dirname "$prefix")"
    bash "$file" -b -p "$prefix"
  fi
  if (( dry )); then return; fi
  "$prefix/bin/conda" --version
  "$prefix/bin/python" -m pip --version
}
codex_tool() {
  if command -v codex >/dev/null; then echo 'Keeping the existing Codex installation'; return; fi
  local release=latest/download target=codex-$arch-unknown-linux-musl
  if [[ ${CODEX_VERSION:-latest} != latest ]]; then release="download/rust-v$CODEX_VERSION"; fi
  fetch "https://github.com/openai/codex/releases/$release/$target.tar.gz" "${CODEX_SHA256:-}"
  if (( dry )); then return; fi
  mkdir -p "$bin"
  tar -xzf "$file" -C "$tmp" "$target"
  "$tmp/$target" --version
  [[ ! -e $bin/codex && ! -L $bin/codex ]] || fail 'Destination already exists'
  install -m 755 "$tmp/$target" "$bin/codex"
}
shell_env() {
  echo "source \"$cfg/env.sh\""
  if (( dry )); then return; fi
  mkdir -p "$cfg"
  {
    echo '# Generated by bootstrap.sh'
    echo 'case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac'
    printf 'if [ -r %q ]; then . %q; fi\n' "$prefix/etc/profile.d/conda.sh" "$prefix/etc/profile.d/conda.sh"
  } > "$tmp/env.sh"
  if [[ -e $cfg/env.sh ]]; then
    cmp -s "$tmp/env.sh" "$cfg/env.sh" || fail "Keeping the existing file $cfg/env.sh. Check the configured paths."
  else
    install -m 600 "$tmp/env.sh" "$cfg/env.sh"
  fi
}
# Run each module in a subshell so failures do not block later modules.
result=0
for module in "${modules[@]}"; do
  echo "== $module =="
  set +e
  (
    set -e
    if (( ! dry )); then
      tmp=$(mktemp -d)
      trap 'rm -rf -- "$tmp"' EXIT
    fi
    case "$module" in
      system) system_tools ;;
      git)
      if (( dry )); then
        echo 'Git global: why1te <youngtingwang@gmail.com>'
      else
        git config --global user.name why1te
        git config --global user.email youngtingwang@gmail.com
      fi
      ;;
    proxy) proxy_tool ;;
      conda) conda_tool ;;
      codex) codex_tool ;;
      env) shell_env ;;
    esac
  )
  rc=$?
  set -e
  if (( rc )); then
    echo "Module failed $module (exit $rc)" >&2
    result=1
  fi
done
exit "$result"
