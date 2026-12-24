#!/bin/sh
set -eu

export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
export CARGO_TARGET_DIR="$PROJECT_TEMP_DIR/cargo"
cd "$SRCROOT/core"

if ! command -v cargo >/dev/null; then
    echo "error: Install Rust with Cargo to build DockerUICore." >&2
    exit 1
fi

case "$CONFIGURATION" in
    Debug) profile=dev; artifacts=debug ;;
    Release)
        profile=release
        artifacts=release
        # Keep local Cargo and toolchain paths out of distributed binaries.
        export CARGO_ENCODED_RUSTFLAGS="${CARGO_ENCODED_RUSTFLAGS:+$CARGO_ENCODED_RUSTFLAGS$(printf '\037')}--remap-path-prefix=$HOME=/home/build"
        ;;
    *) echo "error: Unknown build configuration $CONFIGURATION" >&2; exit 1 ;;
esac

cargo build --locked --bin DockerUICore --profile "$profile" --target aarch64-apple-darwin
binary="$CARGO_TARGET_DIR/aarch64-apple-darwin/$artifacts/DockerUICore"
# Feed Cargo's complete Rust module dependency list back to Xcode.
cp "$binary.d" "$DERIVED_FILE_DIR/DockerUICore.d"
destination="$SCRIPT_OUTPUT_FILE_0"
mkdir -p "$(dirname "$destination")"
install -m 755 "$binary" "$destination"

if [ "$CODE_SIGNING_ALLOWED" = YES ]; then
    codesign --force --identifier "$PRODUCT_BUNDLE_IDENTIFIER.core" --options runtime --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$destination"
fi
