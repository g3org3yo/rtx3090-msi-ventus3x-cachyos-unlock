#!/usr/bin/env bash
# Phase 2 Rollback: Cleanly remove the 'CachyOS (RTX 3090 Unlocked)' boot entry.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib-cachyos.sh
source "${SCRIPT_DIR}/lib-cachyos.sh"

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "ERROR: remove-boot-entry.sh must be run inside CachyOS Linux." >&2
  exit 1
fi

if [[ $EUID -ne 0 ]]; then
  echo "ERROR: Run as root (sudo)." >&2
  exit 1
fi

REMOVED=0
ESP_PATH="$(cachyos_detect_esp)"

for dir in "${ESP_PATH}/loader/entries" /boot/loader/entries /efi/loader/entries; do
  ENTRY="${dir}/cachyos-rtx3090-unlock.conf"
  if [[ -n "$dir" && -f "$ENTRY" ]]; then
    rm -v "$ENTRY"
    REMOVED=1
  fi
done

GRUB_REMOVED=0
for grub_script in /etc/grub.d/09_cachyos_rtx3090_unlock /etc/grub.d/41_cachyos_rtx3090_unlock; do
  if [[ -f "$grub_script" ]]; then
    rm -v "$grub_script"
    GRUB_REMOVED=1
    REMOVED=1
  fi
done

if [[ "$GRUB_REMOVED" -eq 1 ]]; then
  for cfg in /boot/grub/grub.cfg /efi/grub/grub.cfg /boot/efi/grub/grub.cfg; do
    if [[ -f "$cfg" ]]; then
      grub-mkconfig -o "$cfg"
      break
    fi
  done
fi

if [[ "$REMOVED" -eq 1 ]]; then
  echo "[ok] Unlocked boot entry removed. Standard CachyOS and Windows Boot Manager remain intact."
else
  echo "[info] No unlocked boot entry found to remove."
fi
