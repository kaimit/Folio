#!/bin/zsh
set -eu
cd -- "${0:A:h}"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
if ! command -v node >/dev/null; then
  candidates=("$HOME"/.nvm/versions/node/v*/bin/node(NnOn))
  if (( ${#candidates} )); then export PATH="${candidates[1]:h}:$PATH"; fi
fi
if ! command -v node >/dev/null || [[ ! -d node_modules ]]; then
  print "请先安装 Node.js 22.13 或更高版本，在 website 目录执行 npm ci。"
  exit 1
fi
node scripts/build.mjs
exec node scripts/otp-demo.mjs --open
