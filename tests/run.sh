#!/usr/bin/env bash
# Run all typora.nvim tests under Neovim >= 0.13-dev (headless).
set -u
NVIM="${NVIM:-nvim}"
if ! command -v "$NVIM" >/dev/null 2>&1 || ! "$NVIM" --headless -c 'lua if not (vim.ui and vim.ui.img) then vim.cmd("cquit 1") end' -c 'qa!' 2>/dev/null; then
  NVIM="$HOME/.local/share/nvim-nightly/bin/nvim"
fi
cd "$(dirname "$0")"
fail=0
for f in test_*.lua; do
  out=$("$NVIM" --headless -u minimal_init.lua -c "luafile $f" -c "qa!" 2>&1)
  rc=$?
  if [[ $rc -ne 0 || "$out" == *ASSERT_FAIL* || "$out" == *"Error in command line"* ]]; then
    echo "FAIL $f"
    echo "$out" | sed 's/^/    /'
    fail=1
  else
    echo "pass $f (${out##*OK: })"
  fi
done
exit $fail
