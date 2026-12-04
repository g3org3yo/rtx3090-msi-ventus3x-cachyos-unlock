#!/usr/bin/env bash
# Read-only CachyOS Linux workstation audit for RTX 3090 GPU unlock.
# Never modifies partitions, ESP files, or bootloader configs unless --backup is passed (copy-only).

set -euo pipefail

BACKUP_DIR=""
LOG_DIR="./audit-logs"
PCI_ADDR="0000:0a:00.0"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib-cachyos.sh
source "${SCRIPT_DIR}/lib-cachyos.sh"

usage() {
  cat <<'EOF'
Usage: ./scripts/audit-cachyos.sh [--backup <dir>] [--pci <0000:bb:dd.f>]

Options:
  --backup <dir>   Create a read-only backup copy of bootloader & mkinitcpio configs
  --pci <addr>     Target NVIDIA PCI BDF (default: 0000:0a:00.0)
  -h, --help       Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --backup)
      BACKUP_DIR="${2:-}"
      shift 2
      ;;
    --pci)
      PCI_ADDR="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage
      exit 1
      ;;
  esac
done

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "ERROR: audit-cachyos.sh must be run inside CachyOS Linux (current OS: $(uname -s))." >&2
  exit 1
fi

mkdir -p "$LOG_DIR"
STAMP="$(date +%Y%m%d-%H%M%S)"
LOG_FILE="${LOG_DIR}/cachyos-audit-${STAMP}.log"

run_cmd() {
  local label="$1"
  shift
  echo
  echo "=== ${label} ==="
  if "$@" 2>&1; then
    true
  else
    echo "[warn] command exited non-zero ($?): $*"
  fi
}

KVER="$(uname -r)"
ESP_PATH="$(cachyos_detect_esp)"
PKGBASE="$(cachyos_pkgbase "$KVER")"
RESOLVED_VMLINUZ="$(cachyos_resolve_kernel "$KVER" "$ESP_PATH" || true)"
RESOLVED_INITRD="$(cachyos_resolve_initramfs "$KVER" "$ESP_PATH" || true)"
RESOLVED_UCODE="$(cachyos_resolve_ucode "$ESP_PATH" || true)"

{
  echo "CachyOS Read-Only GPU-Unlock Audit"
  echo "Timestamp : $(date -Iseconds)"
  echo "Hostname  : $(hostname)"
  echo "Target PCI: ${PCI_ADDR}"
  echo "Kernel    : ${KVER} (pkgbase: ${PKGBASE:-unknown})"
  echo "ESP Path  : ${ESP_PATH:-not-detected}"
  echo "vmlinuz   : ${RESOLVED_VMLINUZ:-not-found}"
  echo "initramfs : ${RESOLVED_INITRD:-not-found}"
  echo "ucode     : ${RESOLVED_UCODE:-none-external}"

  run_cmd "OS Release" cat /etc/os-release
  run_cmd "Kernel & Cmdline" bash -c 'uname -a && echo "--- /proc/cmdline ---" && cat /proc/cmdline'
  run_cmd "Mounts (/ /boot /efi /boot/efi)" findmnt -no SOURCE,TARGET,FSTYPE,OPTIONS / /boot /efi /boot/efi
  run_cmd "Block Devices (lsblk -f)" lsblk -f
  run_cmd "EFI Boot Entries (efibootmgr -v)" efibootmgr -v
  run_cmd "systemd-boot Status (bootctl status)" bootctl status
  run_cmd "Secure Boot State (mokutil)" mokutil --sb-state
  run_cmd "sbctl Status" sbctl status
  run_cmd "DKMS MOK Key Check" ls -la /var/lib/dkms/mok.pub /etc/dkms/framework.conf
  run_cmd "PCIe NVIDIA Device & Resizable BAR (lspci)" lspci -nnvvv -d 10de:
  run_cmd "Target Slot Driver Binding" lspci -nnk -s "$PCI_ADDR"
  run_cmd "Installed Kernel / NVIDIA / Boot Packages" pacman -Qs '^(linux|nvidia|dkms|mkinitcpio|dracut|limine|grub|systemd|sbctl)'
  run_cmd "nvidia-smi Summary" nvidia-smi -q
  run_cmd "mkinitcpio Config & Drop-ins" bash -c 'grep -vE "^(#|$)" /etc/mkinitcpio.conf || true; ls -la /etc/mkinitcpio.conf.d/ 2>/dev/null || true'

  echo
  echo "=== Bootloader Detection ==="
  if [[ -n "$ESP_PATH" && -d "${ESP_PATH}/loader/entries" ]]; then
    echo "Detected: systemd-boot (${ESP_PATH}/loader/entries)"
    ls -la "${ESP_PATH}/loader/entries" || true
  elif [[ -d /boot/loader/entries ]] || [[ -d /efi/loader/entries ]]; then
    echo "Detected: systemd-boot"
    ls -la /boot/loader/entries /efi/loader/entries 2>/dev/null || true
  fi
  if [[ -f /boot/grub/grub.cfg ]] || [[ -f /efi/grub/grub.cfg ]] || [[ -f /etc/default/grub ]]; then
    echo "Detected: GRUB"
    ls -la /etc/default/grub /boot/grub/grub.cfg /efi/grub/grub.cfg 2>/dev/null || true
  fi
  for lc in /boot/limine.conf /boot/limine/limine.conf /efi/limine/limine.conf /etc/default/limine /etc/limine-entry-tool.conf; do
    if [[ -f "$lc" ]]; then
      echo "Detected Limine file: $lc"
    fi
  done

  echo
  echo "=== Readiness Warnings ==="
  SB_ACTIVE=0
  if command -v mokutil >/dev/null 2>&1 && mokutil --sb-state 2>/dev/null | grep -qi 'SecureBoot enabled'; then
    SB_ACTIVE=1
  elif compgen -G '/sys/firmware/efi/efivars/SecureBoot-*' >/dev/null 2>&1; then
    SB_BYTE="$(od -An -tu1 -j4 -N1 /sys/firmware/efi/efivars/SecureBoot-* 2>/dev/null | tr -d '[:space:]' || true)"
    [[ "$SB_BYTE" == "1" ]] && SB_ACTIVE=1
  fi

  if [[ "$SB_ACTIVE" -eq 1 ]]; then
    SIGNING_READY=0
    if command -v sbctl >/dev/null 2>&1 && sbctl status 2>/dev/null | grep -qiE 'Setup Mode.*Disabled' && sbctl status 2>/dev/null | grep -qiE 'Secure Boot.*Enabled'; then
      SIGNING_READY=1
      echo "[WARN] Secure Boot is ENABLED, sbctl appears enrolled — ensure DKMS / gpu_unlock.ko is signed or disable Secure Boot in BIOS."
    fi
    if [[ -f /var/lib/dkms/mok.pub ]]; then
      SIGNING_READY=1
      echo "[WARN] Secure Boot is ENABLED, /var/lib/dkms/mok.pub exists — ensure the MOK is enrolled via mokutil."
    fi
    if [[ "$SIGNING_READY" -eq 0 ]]; then
      echo "[ACTION REQUIRED] Secure Boot is ENABLED and no sbctl/DKMS MOK signing setup was detected!"
      echo "                  Unsigned gpu_unlock.ko WILL fail to load. Disable Secure Boot in ASUS BIOS before testing."
    fi
  else
    echo "[ok] Secure Boot appears disabled (or unreadable without EFI vars)."
  fi

  if [[ -d "/usr/lib/modules/${KVER}/build" ]]; then
    echo "[ok] Kernel headers present: /usr/lib/modules/${KVER}/build"
  else
    echo "[ACTION REQUIRED] Missing headers for ${KVER}. Install: sudo pacman -S --needed ${PKGBASE:-linux-cachyos}-headers"
  fi

  if cachyos_kernel_ge_7_4 "$KVER"; then
    echo "[NOTE] Linux >= 7.4 detected ($KVER). Run ./scripts/check-kernel-compat.sh --repo <dir> --apply before building."
  fi

  if [[ -n "$BACKUP_DIR" ]]; then
    echo
    echo "=== Read-Only Config Backup -> ${BACKUP_DIR} ==="
    mkdir -p "$BACKUP_DIR"
    for p in /etc/mkinitcpio.conf /etc/mkinitcpio.conf.d /etc/default/grub /etc/grub.d /boot/grub/grub.cfg /efi/grub/grub.cfg \
             /boot/loader /efi/loader /etc/default/limine /etc/limine-entry-tool.conf /boot/limine.conf /boot/limine/limine.conf /efi/limine/limine.conf; do
      if [[ -e "$p" ]]; then
        cp -a --parents "$p" "$BACKUP_DIR/" 2>/dev/null || echo "[note] skipped $p (run with sudo for root-owned files)"
      fi
    done
    echo "Backup completed at: $BACKUP_DIR"
  fi
} 2>&1 | tee "$LOG_FILE"

echo
echo "Audit saved to: $LOG_FILE"
