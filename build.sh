#!/bin/zsh
# Build drivecache and install it into ~/.local/bin.
set -e
cd "${0:A:h}"
mkdir -p "$HOME/.local/bin"
swiftc -O -o "$HOME/.local/bin/drivecache" drivecache.swift
# fp-evict was a separate helper before 2.0; drivecache does its job now.
rm -f "$HOME/.local/libexec/fp-evict"
echo "installed: ~/.local/bin/drivecache   (run \`drivecache\` to start)"
