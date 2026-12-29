#!/usr/bin/env bash
set -euo pipefail

SINGBOX_VERSION="${SINGBOX_VERSION:-1.14.12}"
HEV_VERSION="${HEV_VERSION:-2.21.0}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

SINGBOX_BASE="https://github.com/SagerNet/sing-box/releases/download/v${SINGBOX_VERSION}"
HEV_BASE="https://github.com/heiher/hev-socks5-tunnel/releases/download/${HEV_VERSION}"

# Optional: fetch Windows binary if requested (default: skip on non-Windows unless FETCH_WINDOWS=1)
if [[ "${FETCH_WINDOWS:-0}" == "1" ]]; then
  mkdir -p "$REPO_ROOT/assets/bin/windows"
  curl -fL --retry 3 --retry-delay 2 -o "$TMP_DIR/sing-box-win.zip" \
    "${SINGBOX_BASE}/sing-box-${SINGBOX_VERSION}-windows-amd64.zip"
  unzip -q -o "$TMP_DIR/sing-box-win.zip" -d "$TMP_DIR/win-extract"
  WIN_EXE="$(find "$TMP_DIR/win-extract" -name 'sing-box.exe' -type f | head -n 1)"
  cp -f "$WIN_EXE" "$REPO_ROOT/assets/bin/windows/sing-box.exe"
  echo "Installed assets/bin/windows/sing-box.exe"
fi

# Android sing-box binaries packaged as libsingbox.so
for pair in "arm64:arm64-v8a" "amd64:x86_64" "arm:armeabi-v7a" "386:x86"; do
  arch="${pair%%:*}"
  abi="${pair##*:}"
  mkdir -p "$REPO_ROOT/android/app/src/main/jniLibs/${abi}" "$TMP_DIR/android-${arch}"
  curl -fL --retry 3 --retry-delay 2 -o "$TMP_DIR/sing-box-android-${arch}.tar.gz" \
    "${SINGBOX_BASE}/sing-box-${SINGBOX_VERSION}-android-${arch}.tar.gz"
  tar -xzf "$TMP_DIR/sing-box-android-${arch}.tar.gz" -C "$TMP_DIR/android-${arch}"
  BIN="$(find "$TMP_DIR/android-${arch}" -name 'sing-box' -type f | head -n 1)"
  cp -f "$BIN" "$REPO_ROOT/android/app/src/main/jniLibs/${abi}/libsingbox.so"
  chmod +x "$REPO_ROOT/android/app/src/main/jniLibs/${abi}/libsingbox.so"
  echo "Installed android/app/src/main/jniLibs/${abi}/libsingbox.so"
done

# Android hev-socks5-tunnel.aar
mkdir -p "$REPO_ROOT/android/app/libs"
curl -fL --retry 3 --retry-delay 2 -o "$REPO_ROOT/android/app/libs/hev-socks5-tunnel.aar" \
  "${HEV_BASE}/hev-socks5-tunnel.aar"
echo "Installed android/app/libs/hev-socks5-tunnel.aar"
