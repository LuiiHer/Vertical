#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="$ROOT/Core/VerticalShieldEngine/Cargo.toml"

if [ -d "$HOME/.cargo/bin" ] && [[ ":$PATH:" != *":$HOME/.cargo/bin:"* ]]; then
    export PATH="$HOME/.cargo/bin:$PATH"
fi

if ! command -v cargo >/dev/null 2>&1 || ! command -v rustc >/dev/null 2>&1; then
    echo "Error: Rust toolchain (cargo/rustc) is required to build Core/VerticalShieldEngine." >&2
    echo "Install rustup (https://rustup.rs) and add target aarch64-apple-darwin." >&2
    exit 1
fi

if command -v rustup >/dev/null 2>&1; then
    if ! rustup target list --installed | grep -qx "aarch64-apple-darwin"; then
        echo "Error: Rust target aarch64-apple-darwin is not installed. Run: rustup target add aarch64-apple-darwin" >&2
        exit 1
    fi
fi

echo "[SHIELD_ENGINE] Building arm64 static library via Cargo..."
cargo build --release --locked --target aarch64-apple-darwin --manifest-path "$MANIFEST"
ls -lh "$ROOT/Core/VerticalShieldEngine/target/aarch64-apple-darwin/release/libvertical_shield_engine.a"
