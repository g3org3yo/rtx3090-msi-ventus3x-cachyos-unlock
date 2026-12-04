#!/usr/bin/env bash
# Phase 2: Add an isolated, reversible boot entry "CachyOS (RTX 3090 Unlocked)"
# Leaves standard CachyOS and Windows Boot Manager completely untouched.

set -euo pipefail

PCI_ADDR="0000:0a:00.0"
YES=0
ENTRY_TITLE="CachyOS (RTX 3090 Unlocked)"
BACKUP_ROOT="/var/backups/rtx3090-gpu-unlock-$(date +%Y%m%d-%H%M%S)"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib-cachyos.sh
source "${SCRIPT_DIR}/lib-cachyos.sh"

usage() {
  cat <<'EOF'
Usage: sudo ./scripts/install-boot-entry.sh [--pci 0000:0a:00.0] [--yes]

Adds a separate boot menu entry 'CachyOS (RTX 3090 Unlocked)' with
gpu_unlock.targets=<pci> while keeping standard CachyOS and Windows Boot Manager untouched.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --pci) PCI_ADDR="${2:-}"; shift 2 ;;
    --yes) YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "ERROR: install-boot-entry.sh must be run inside CachyOS Linux." >&2
  exit 1
fi

if [[ $EUID -ne 0 ]]; then
  echo "ERROR: Run as root (sudo)." >&2
  exit 1
fi

if ! modinfo -k "$(uname -r)" gpu_unlock >/dev/null 2>&1; then
  echo "ERROR: gpu_unlock kernel module not installed for $(uname -r). Install Zagitta/gpu-unlock first." >&2
  exit 1
fi

confirm() {
  if [[ "$YES" -eq 1 ]]; then
    return 0
  fi
  read -r -p "Proceed with backing up and creating '${ENTRY_TITLE}'? Type CONFIRM: " ans
  [[ "$ans" == "CONFIRM" ]]
}

ESP_PATH="$(cachyos_detect_esp)"
PKGBASE="$(cachyos_pkgbase "$(uname -r)")"

PREFER_GRUB=0
if command -v efibootmgr >/dev/null 2>&1; then
  FIRST_LINUX_BOOT="$(efibootmgr -v 2>/dev/null | grep -iE 'GRUBX64\.EFI|systemd-bootx64\.efi' | head -n1 || true)"
  if echo "$FIRST_LINUX_BOOT" | grep -qi 'GRUBX64\.EFI'; then
    PREFER_GRUB=1
  fi
fi

# 1. systemd-boot (skip if active EFI BootOrder points to GRUB first, e.g., CachyOS EAC secondary ESP)
if [[ "$PREFER_GRUB" -eq 0 ]] && command -v bootctl >/dev/null 2>&1 && bootctl is-installed >/dev/null 2>&1 && [[ -n "$ESP_PATH" && -d "${ESP_PATH}/loader/entries" ]]; then
  ENTRIES_DIR="${ESP_PATH}/loader/entries"
  SRC_ENTRY=""
  if [[ -n "$PKGBASE" ]]; then
    SRC_ENTRY="$(grep -l "$PKGBASE" "${ENTRIES_DIR}"/*.conf 2>/dev/null | grep -vE 'fallback|rtx3090-unlock' | head -n1 || true)"
  fi
  if [[ -z "$SRC_ENTRY" ]]; then
    SRC_ENTRY="$(grep -liE 'title.*CachyOS' "${ENTRIES_DIR}"/*.conf 2>/dev/null | grep -vE 'fallback|rtx3090-unlock' | head -n1 || true)"
  fi
  if [[ -z "$SRC_ENTRY" ]]; then
    SRC_ENTRY="$(ls "${ENTRIES_DIR}"/*.conf 2>/dev/null | grep -vE 'fallback|rtx3090-unlock' | head -n1 || true)"
  fi
  if [[ -z "$SRC_ENTRY" || ! -f "$SRC_ENTRY" ]]; then
    echo "ERROR: Could not locate base systemd-boot entry in $ENTRIES_DIR." >&2
    exit 1
  fi

  DEST_ENTRY="${ENTRIES_DIR}/cachyos-rtx3090-unlock.conf"
  echo "Detected bootloader : systemd-boot (ESP: $ESP_PATH)"
  echo "Source entry        : $SRC_ENTRY"
  echo "New isolated entry  : $DEST_ENTRY"
  echo "Backup directory    : $BACKUP_ROOT"
  confirm || { echo "Aborted."; exit 1; }

  mkdir -p "$BACKUP_ROOT"
  cp -a "$ENTRIES_DIR" "$BACKUP_ROOT/"
  cp -a "${ESP_PATH}/loader/loader.conf" "$BACKUP_ROOT/" 2>/dev/null || true

  awk -v title="$ENTRY_TITLE" -v pci="$PCI_ADDR" '
    /^title[[:space:]]+/ { print "title   " title; next }
    /^options[[:space:]]+/ {
      gsub(/[[:space:]]+gpu_unlock\.targets=[^[:space:]]+/, "");
      print $0 " gpu_unlock.targets=" pci;
      next;
    }
    { print }
  ' "$SRC_ENTRY" > "$DEST_ENTRY"

  echo "[ok] Installed systemd-boot entry: $DEST_ENTRY"
  cat "$DEST_ENTRY"
  exit 0
fi

# 2. GRUB (clones the active working CachyOS menuentry from grub.cfg so Btrfs subvolumes & UUIDs match verbatim)
GRUB_CFG=""
for cand in /boot/grub/grub.cfg /efi/grub/grub.cfg /boot/efi/grub/grub.cfg; do
  if [[ -f "$cand" ]]; then
    GRUB_CFG="$cand"
    break
  fi
done

if [[ -n "$GRUB_CFG" && -d /etc/grub.d ]]; then
  CUSTOM_FILE="/etc/grub.d/41_cachyos_rtx3090_unlock"
  echo "Detected bootloader : GRUB"
  echo "Source grub.cfg     : $GRUB_CFG"
  echo "Custom entry file   : $CUSTOM_FILE"
  echo "Backup directory    : $BACKUP_ROOT"
  confirm || { echo "Aborted."; exit 1; }

  mkdir -p "$BACKUP_ROOT"
  cp -a /etc/default/grub "$GRUB_CFG" /etc/grub.d "$BACKUP_ROOT/"

  python3 - "$GRUB_CFG" "$CUSTOM_FILE" "$ENTRY_TITLE" "$PCI_ADDR" <<'PY'
import pathlib, re, sys

grub_cfg = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace")
out_path = pathlib.Path(sys.argv[2])
title = sys.argv[3]
pci = sys.argv[4]

pattern = re.compile(r"(menuentry\s+'[^']*CachyOS[^']*'[^{]*\{.*?\n\})", re.DOTALL | re.IGNORECASE)
chosen = None
for m in pattern.finditer(grub_cfg):
    blk = m.group(1)
    first_line = blk.splitlines()[0].lower()
    if "fallback" in first_line or "rtx 3090 unlocked" in first_line or "snapshot" in first_line:
        continue
    chosen = blk
    break

if not chosen:
    raise SystemExit("ERROR: Could not locate a base CachyOS menuentry in " + sys.argv[1])

lines = chosen.splitlines()
lines[0] = f"menuentry '{title}' --class cachyos --class gnu-linux --class gnu --class os {{"
patched = []
for ln in lines:
    if re.match(r"^\s*linux\s+", ln):
        ln_clean = re.sub(r"\s+gpu_unlock\.targets=\S+", "", ln)
        patched.append(f"{ln_clean} gpu_unlock.targets={pci}")
    else:
        patched.append(ln)

script = "#!/bin/sh\nexec tail -n +3 $0\n" + "\n".join(patched) + "\n"
out_path.write_text(script, encoding="utf-8")
PY
  chmod 755 "$CUSTOM_FILE"
  grub-mkconfig -o "$GRUB_CFG"
  echo "[ok] Added GRUB entry and regenerated $GRUB_CFG"
  exit 0
fi

# 3. Limine
for lc in /boot/limine.conf /boot/limine/limine.conf /efi/limine/limine.conf /etc/limine-entry-tool.conf /etc/default/limine; do
  if [[ -f "$lc" ]]; then
    echo "Detected bootloader : Limine ($lc)"
    echo "To preserve your existing Limine stanzas safely:"
    echo "  1. Back up $lc to $BACKUP_ROOT"
    echo "  2. Duplicate your active CachyOS stanza as /${ENTRY_TITLE}"
    echo "     and append 'gpu_unlock.targets=${PCI_ADDR}' to its cmdline: line."
    echo "  (Or test one-off by pressing 'e' in Limine and adding gpu_unlock.targets=${PCI_ADDR}.)"
    exit 0
  fi
done

echo "ERROR: Could not detect systemd-boot, GRUB, or Limine automatically." >&2
exit 1
