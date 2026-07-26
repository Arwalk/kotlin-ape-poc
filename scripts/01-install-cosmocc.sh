#!/usr/bin/env bash
# Install cosmocc (native fat-APE toolchain) and native LLVM 19 for bitcode surgery.
set -euo pipefail
source "$(dirname "$0")/env.sh"
df_check

mkdir -p "$DOWNLOADS"
curl -sSL --retry 3 -o "$DOWNLOADS/cosmocc-$COSMO_VERSION.zip" \
  "https://github.com/jart/cosmopolitan/releases/download/$COSMO_VERSION/cosmocc-$COSMO_VERSION.zip"
sudo mkdir -p "$COSMO"
(cd "$COSMO" && sudo unzip -q "$DOWNLOADS/cosmocc-$COSMO_VERSION.zip")
sudo chown -R "$(id -un):$(id -gn)" "$COSMO"
rm "$DOWNLOADS/cosmocc-$COSMO_VERSION.zip"

# Native aarch64 LLVM 19 (llvm-dis/opt/llc) + misc tools
sudo apt-get install -y -q llvm-19 clang-19 file binutils

# Smoke test: C and C++ hello as fat APEs, run natively.
t=$(mktemp -d)
printf '#include <stdio.h>\nint main(){printf("hello from cosmo C\\n");}\n' > "$t/h.c"
"$COSMO/bin/cosmocc" -o "$t/h.com" "$t/h.c" && "$t/h.com"
rm -rf "$t"
echo "cosmocc installed."
