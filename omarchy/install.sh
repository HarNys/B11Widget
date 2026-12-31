#!/bin/bash
# Builds b11 and installs it with its widget as an Omarchy shell plugin.
set -euo pipefail

cd "$(dirname "$0")/.."

ID=$(jq -r .id omarchy/manifest.json)
PLUGIN="$HOME/.config/omarchy/plugins/$ID"

command -v omarchy >/dev/null || { echo "The Linux widget needs Omarchy." >&2; exit 1; }

echo "Building…"
# From the repo's root, where mise.toml picks the Rust version.
if command -v mise >/dev/null; then
    mise exec -- cargo build --release --locked --manifest-path core/Cargo.toml
elif command -v cargo >/dev/null; then
    cargo build --release --locked --manifest-path core/Cargo.toml
else
    echo "Building needs Rust, from mise or rustup." >&2
    exit 1
fi

echo "Installing to $PLUGIN…"
mkdir -p "$PLUGIN"
# The shell reloads the plugin when its files change, so the command goes first. It may be running, so replace it.
install -m 755 core/target/release/b11 "$PLUGIN/b11.new"
mv "$PLUGIN/b11.new" "$PLUGIN/b11"
cp omarchy/manifest.json omarchy/*.qml "$PLUGIN/"
omarchy plugin validate "$PLUGIN"
# The running shell has to find a new plugin before it can go on the bar.
omarchy-shell shell rescanPlugins >/dev/null
omarchy bar put "$ID"

echo "Done. The next boat is in the bar. Click it for the full list."
