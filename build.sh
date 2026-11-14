#!/bin/zsh
# Build drivespace and install it into ~/.local/bin.
set -e
cd "${0:A:h}"
mkdir -p "$HOME/.local/bin"
swiftc -O -o "$HOME/.local/bin/drivespace" drivespace.swift
# fp-evict was a separate helper before 2.0; drivespace does its job now.
rm -f "$HOME/.local/libexec/fp-evict"
# Before 3.0 the command was called drivecache.
rm -f "$HOME/.local/bin/drivecache"
echo "installed: ~/.local/bin/drivespace   (run \`drivespace\` to start)"
