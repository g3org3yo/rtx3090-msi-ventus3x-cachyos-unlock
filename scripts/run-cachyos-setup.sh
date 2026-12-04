#!/usr/bin/env bash
# Single-command Phase 1 bootstrap for CachyOS Linux:
#   1. Read-only system audit + bootloader/mkinitcpio backup
#   2. Preflight checks (kernel headers + Secure Boot status)
#   3. Clone/update Zagitta/gpu-unlock + Linux >= 7.4 (#386) compatibility check/patch
#   4. Build & install gpu-unlock-dkms + gpu-unlock-firmware (make install-arch)
#   5. Build standalone FAT32 test USB via build-usb.sh (zero writes to internal NVMe ESP)

set -euo pipefail

UPSTREAM_DIR="${HOME}/Projects/zagitta-gpu-unlock"
USB_MOUNT=""
STAGE_DIR=""
PCI_ADDR="0000:0a:00.0"
SKIP_INSTALL=0
YES=0

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib-cachyos.sh
source "${SCRIPT_DIR}/lib-cachyos.sh"

usage() {
  cat <<'EOF'
Usage: ./scripts/run-cachyos-setup.sh [options]

Options:
  --upstream-dir <dir>  Where to clone/update Zagitta/gpu-unlock (default: ~/Projects/zagitta-gpu-unlock)
  --usb-mount <path>    Mounted FAT32 USB test drive (skip interactive selection)
  --stage-dir <path>    Local directory to stage USB bundle if no USB is plugged in
  --pci <addr>          Target PCI BDF (default: 0000:0a:00.0)
  --skip-install        Skip cloning/building Zagitta/gpu-unlock (only audit + USB build)
  --yes                 Non-interactive defaults where safe
  -h, --help            Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --upstream-dir) UPSTREAM_DIR="${2:-}"; shift 2 ;;
    --usb-mount) USB_MOUNT="${2:-}"; shift 2 ;;
    --stage-dir) STAGE_DIR="${2:-}"; shift 2 ;;
    --pci) PCI_ADDR="${2:-}"; shift 2 ;;
    --skip-install) SKIP_INSTALL=1; shift ;;
    --yes) YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "ERROR: run-cachyos-setup.sh must run inside CachyOS Linux (current OS: $(uname -s))." >&2
  exit 1
fi

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="${HOME}/cachyos-boot-backup-${STAMP}"

echo "=== Step 1/5: Read-Only System Audit & Config Backup ==="
"${SCRIPT_DIR}/audit-cachyos.sh" --backup "$BACKUP_DIR" --pci "$PCI_ADDR"

echo
echo "=== Step 2/5: Preflight Checks (Headers & Secure Boot) ==="
KVER="$(uname -r)"
PKGBASE="$(cachyos_pkgbase "$KVER")"
if [[ ! -d "/usr/lib/modules/${KVER}/build" ]]; then
  echo "ERROR: Kernel headers missing for ${KVER}." >&2
  echo "Run: sudo pacman -S --needed ${PKGBASE:-linux-cachyos}-headers base-devel dkms" >&2
  exit 1
fi
echo "[ok] Kernel headers present for $KVER"

if command -v mokutil >/dev/null 2>&1 && mokutil --sb-state 2>/dev/null | grep -qi 'SecureBoot enabled'; then
  if [[ ! -f /var/lib/dkms/mok.pub ]] && ! (command -v sbctl >/dev/null 2>&1 && sbctl status 2>/dev/null | grep -qiE 'Secure Boot.*Enabled'); then
    echo "WARNING: Secure Boot is ENABLED and no MOK/sbctl signing was detected." >&2
    echo "         Unsigned gpu_unlock.ko will NOT load until Secure Boot is disabled in ASUS BIOS." >&2
    if [[ "$YES" -eq 0 ]]; then
      read -r -p "Continue building packages anyway? [y/N]: " cont
      [[ "${cont,,}" == "y" ]] || exit 1
    fi
  fi
fi

if [[ "$SKIP_INSTALL" -eq 0 ]]; then
  echo
  echo "=== Step 3/5: Clone / Update Zagitta/gpu-unlock & Apply Compat Check ==="
  mkdir -p "$(dirname "$UPSTREAM_DIR")"
  if [[ -d "${UPSTREAM_DIR}/.git" ]]; then
    echo "[info] Updating existing repo at $UPSTREAM_DIR"
    git -C "$UPSTREAM_DIR" fetch --tags origin
    git -C "$UPSTREAM_DIR" pull --ff-only
  else
    git clone https://github.com/Zagitta/gpu-unlock.git "$UPSTREAM_DIR"
  fi

  "${SCRIPT_DIR}/check-kernel-compat.sh" --repo "$UPSTREAM_DIR" --apply --kver "$KVER"

  echo
  echo "=== Step 4/5: Build & Install gpu-unlock (make install-arch) ==="
  if [[ "$YES" -eq 0 ]]; then
    read -r -p "Run 'make install-arch' in ${UPSTREAM_DIR} (uses sudo pacman -U)? [Y/n]: " build_ok
    [[ "${build_ok,,}" != "n" ]] || exit 0
  fi
  (
    cd "$UPSTREAM_DIR"
    make install-arch
  )
fi

echo
echo "=== Step 5/5: Build Standalone Phase 1 Test USB ==="
if [[ -z "$USB_MOUNT" && -z "$STAGE_DIR" ]]; then
  echo "Available removable FAT32 mounts:"
  lsblk -o NAME,LABEL,FSTYPE,TRAN,RM,SIZE,MOUNTPOINT | grep -E 'NAME|vfat|usb' || true
  echo
  if [[ "$YES" -eq 0 ]]; then
    read -r -p "Enter mounted FAT32 USB path (or leave blank to stage in ./usb-stage): " chosen
    if [[ -n "$chosen" ]]; then
      USB_MOUNT="$chosen"
    else
      STAGE_DIR="${SCRIPT_DIR}/../usb-stage"
    fi
  else
    STAGE_DIR="${SCRIPT_DIR}/../usb-stage"
  fi
fi

if [[ -n "$USB_MOUNT" ]]; then
  "${SCRIPT_DIR}/build-usb.sh" --mount "$USB_MOUNT" --pci "$PCI_ADDR"
else
  "${SCRIPT_DIR}/build-usb.sh" --stage-dir "$STAGE_DIR" --pci "$PCI_ADDR"
fi

echo
echo "=== Phase 1 Setup Complete ==="
echo "1. Confirm Secure Boot is disabled in ASUS BIOS (if not signed)."
echo "2. Full cold shutdown: systemctl poweroff (wait ~10s, do NOT warm reboot)."
echo "3. Boot via F8 ASUS Boot Menu -> UEFI USB stick -> 'CachyOS (RTX 3090 Unlocked - USB Test)'."
echo "4. Verify with: ./scripts/verify-unlock.sh --bench"
