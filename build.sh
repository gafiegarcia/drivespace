#!/bin/zsh
# Build drivespace and install it into ~/.local/bin.
set -e
cd "${0:A:h}"

if ! xcode-select -p >/dev/null 2>&1; then
  echo "drivespace needs Apple's Command Line Tools. Install them with:"
  echo "  xcode-select --install"
  echo "then run ./build.sh again."
  exit 1
fi

mkdir -p "$HOME/.local/bin"
swiftc -O -o "$HOME/.local/bin/drivespace" drivespace.swift
# fp-evict was a separate helper before 2.0; drivespace does its job now.
rm -f "$HOME/.local/libexec/fp-evict"
# Before 3.0 the command was called drivecache.
rm -f "$HOME/.local/bin/drivecache"
echo "installed: ~/.local/bin/drivespace"

case ":$PATH:" in
  *":$HOME/.local/bin:"*)
    echo "run \`drivespace\` to start" ;;
  *)
    echo
    echo "~/.local/bin is not on your PATH yet. Run this once, then open a new Terminal window:"
    echo "  echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.zshrc"
    ;;
esac
