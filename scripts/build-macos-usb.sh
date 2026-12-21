#!/usr/bin/env bash
# Build a macOS 12 offline installer USB on Linux using SlickStick.
#
# Usage:
#   ./build-macos-usb.sh <usb-device> <BaseSystem.dmg> <InstallAssistant.pkg> [volume-label]
#
# Example:
#   ./build-macos-usb.sh /dev/sdX ~/macos12/recovery/BaseSystem.dmg \
#       ~/macos12/InstallAssistant.pkg "macOS 12 Installer"
#
# WARNING: erases the target USB device. The script refuses non-USB block devices.
#
# Environment:
#   SLICKSTICK_REPO=/path/to/slickstick   (checkout of https://github.com/mjevange/slickstick)
#   SLICKSTICK_WORKDIR=/path/to/work       (scratch/work directory for unpacked files)
#   SLICKSTICK_EXTRA_PATH=/path/to/bin     (optional PATH prefix, e.g. a bsdtar xar wrapper)
set -euo pipefail

if [ "$#" -lt 3 ]; then
  echo "usage: $0 <usb-device> <BaseSystem.dmg> <InstallAssistant.pkg> [label]" >&2
  exit 2
fi

TARGET="$1"
DMG="$2"
PKG="$3"
LABEL="${4:-macOS 12 Installer}"

REPO="${SLICKSTICK_REPO:-$PWD/slickstick}"
WORKDIR="${SLICKSTICK_WORKDIR:-$PWD/macos12-work}"
EXTRA_PATH="${SLICKSTICK_EXTRA_PATH:-}"

[ -b "$TARGET" ] || { echo "ERROR: $TARGET is not a block device" >&2; exit 1; }
[ -f "$DMG" ] || { echo "ERROR: missing BaseSystem.dmg: $DMG" >&2; exit 1; }
[ -f "$PKG" ] || { echo "ERROR: missing InstallAssistant.pkg: $PKG" >&2; exit 1; }
[ -f "$REPO/slickstick.py" ] || { echo "ERROR: SlickStick repo not found at $REPO" >&2; exit 1; }

echo "Target disk: $TARGET"
lsblk -o NAME,SIZE,MODEL,TRAN "$TARGET" || exit 1
if ! lsblk -no TRAN "$TARGET" | grep -q '^usb$'; then
  echo "ERROR: $TARGET is not a USB disk. Aborting." >&2
  exit 1
fi

echo "Writing the USB will erase $TARGET. Starting build..."
mkdir -p "$WORKDIR"
cd "$REPO"

exec nix shell \
  nixpkgs#python3 nixpkgs#gptfdisk nixpkgs#hfsprogs nixpkgs#libarchive \
  nixpkgs#dosfstools nixpkgs#util-linux nixpkgs#curl nixpkgs#git \
  nixpkgs#p7zip nixpkgs#parted nixpkgs#xar \
  -c bash -c '
    export REAL_BSDTAR="$(command -v bsdtar)"
    if [ -n "$SLICKSTICK_EXTRA_PATH" ]; then export PATH="$SLICKSTICK_EXTRA_PATH:$PATH"; fi
    exec python3 slickstick.py build \
      --device "$0" --arch intel --strategy stream \
      --recovery "$1" --local "$2" \
      --label "$3" --workdir "$4" -y
  ' "$TARGET" "$DMG" "$PKG" "$LABEL" "$WORKDIR"
