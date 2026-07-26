#!/usr/bin/env bash
# Shared environment for the Kotlin/Native -> Cosmopolitan APE PoC.
# All heavy state lives OUTSIDE the (virtiofs, Mac-shared) workspace.

export WORKSPACE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export BUILD_DIR="$HOME/kncosmo-build"
export DOWNLOADS="$BUILD_DIR/downloads"
export COSMO="/opt/cosmocc"
export KN_DIST="/opt/kotlin-native"
export KONAN_DATA_DIR="$HOME/.konan"
export KNC_CONTAINER="knc"
export KOTLIN_VERSION="2.3.21"
export COSMO_VERSION="4.0.2"

# Abort if free disk on / drops below 3GB.
df_check() {
  local avail_kb
  avail_kb=$(df --output=avail / | tail -1 | tr -d ' ')
  if [ "$avail_kb" -lt 3000000 ]; then
    echo "FATAL: less than 3GB free on / ($((avail_kb / 1024))MB). Clean up before continuing." >&2
    return 1
  fi
}

# Run a command inside the persistent amd64 build container.
knc() {
  docker exec "$KNC_CONTAINER" bash -lc "$*"
}
