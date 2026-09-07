#!/bin/zsh
# Build fp-evict and install both tools into ~/.local/{bin,libexec}.
set -e
cd "${0:A:h}"
mkdir -p "$HOME/.local/bin" "$HOME/.local/libexec"
swiftc -O -o "$HOME/.local/libexec/fp-evict" fp-evict.swift
install -m 755 drivecache "$HOME/.local/bin/drivecache"
echo "installed: ~/.local/bin/drivecache  ~/.local/libexec/fp-evict"
