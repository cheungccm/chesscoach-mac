#!/bin/zsh
set -eu
cd "${0:A:h}"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export XDG_CONFIG_HOME="$HOME/Library/Application Support/Chess Analyser"
profile="$XDG_CONFIG_HOME/chesscoach"
mkdir -p "$profile"
if [[ ! -e "$profile/config.toml" ]]; then
  cp -n mac-defaults.toml "$profile/config.toml"
fi
if ! ollama list >/dev/null 2>&1; then
  open -gj -a Ollama
fi
export PYTHONPATH="$PWD/src"
exec .venv/bin/python -m chesscoach gui
