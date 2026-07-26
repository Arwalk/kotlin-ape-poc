#!/usr/bin/env bash
# Install the Kotlin/Native x86_64 prebuilt compiler and pre-seed its
# dependencies so the emulated JVM never has to download anything.
set -euo pipefail
source "$(dirname "$0")/env.sh"
df_check

mkdir -p "$DOWNLOADS"
curl -sSL --retry 3 -o "$DOWNLOADS/kn.tar.gz" \
  "https://github.com/JetBrains/kotlin/releases/download/v$KOTLIN_VERSION/kotlin-native-prebuilt-linux-x86_64-$KOTLIN_VERSION.tar.gz"
sudo mkdir -p "$KN_DIST"
(cd "$KN_DIST" && sudo tar xzf "$DOWNLOADS/kn.tar.gz" --strip-components=1)
sudo chown -R "$(id -un):$(id -gn)" "$KN_DIST"
rm "$DOWNLOADS/kn.tar.gz"

# Dependency names come from konan/konan.properties (host linux_x64, target linux_x64).
# NB: the LLVM archive lives under resources/llvm/<ver>-<arch>-<os>/ on the CDN.
mkdir -p "$KONAN_DATA_DIR/cache" "$KONAN_DATA_DIR/dependencies"
cd "$KONAN_DATA_DIR/cache"
base="https://download.jetbrains.com/kotlin/native"
curl -sSL --retry 3 -O "$base/x86_64-unknown-linux-gnu-gcc-8.3.0-glibc-2.19-kernel-4.9-2.tar.gz"
curl -sSL --retry 3 -O "$base/resources/llvm/19-x86_64-linux/llvm-19-x86_64-linux-essentials-109.tar.gz"
curl -sSL --retry 3 -O "$base/libffi-3.2.1-2-linux-x86-64.tar.gz"
curl -sSL --retry 3 -O "$base/lldb-4-linux.tar.gz"

cd "$KONAN_DATA_DIR/dependencies"
for f in "$KONAN_DATA_DIR"/cache/*.tar.gz; do tar xzf "$f"; done
ls -d */ | sed 's#/##' > .extracted

echo "Kotlin/Native $KOTLIN_VERSION ready. Test: docker exec $KNC_CONTAINER /opt/kn/bin/konanc /work/src/kotlin/hello.kt -o /tmp/hello"
