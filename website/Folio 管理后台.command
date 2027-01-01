#!/bin/zsh
set -eu
cd -- "${0:A:h}"
if [[ ! -x /opt/homebrew/bin/node && ! -x /usr/local/bin/node ]] && ! command -v node >/dev/null; then
  candidates=("$HOME"/.nvm/versions/node/v*/bin/node(NnOn))
  if (( ${#candidates} )); then export PATH="${candidates[1]:h}:$PATH"; fi
fi
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
if ! command -v node >/dev/null; then
  print "需要先在这台 Mac 上安装 Node.js 22 或更高版本。"
  exit 1
fi
exec node scripts/admin-mac.mjs open
