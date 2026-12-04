#!/usr/bin/env bash
# Phase 1: Build a non-invasive FAT32 UEFI USB test drive for CachyOS RTX 3090 unlock.
# Does NOT modify the internal NVMe ESP, Windows Boot Manager, or internal CachyOS bootloader configs.

set -euo pipefail

MOUNT_POINT=""
STAGE_DIR=""
PCI_ADDR="0000:0a:00.0"
KVER="$(uname -r)"
KERNEL_IMG=""
INITRAMFS_IMG=""
UCODE_IMG=""

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib-cachyos.sh
source "${SCRIPT_DIR}/lib-cachyos.sh"

usage() {
  cat <<'EOF'
Usage: ./scripts/build-usb.sh (--mount <usb-mount-path> | --stage-dir <dir>) [options]

Options:
  --mount <path>      Mounted FAT32 USB drive path (e.g. /run/media/$USER/CACHYUNLOCK)
  --stage-dir <dir>   Local directory to stage USB layout without writing to a block device
  --pci <addr>        Target PCI BDF (default: 0000:0a:00.0)
  --kernel <path>     Path to vmlinuz (auto-detected under /boot if omitted)
  --initramfs <path>  Path to initramfs .img containing gpu_unlock (auto-detected if omitted)
  -h, --help          Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mount) MOUNT_POINT="${2:-}"; shift 2 ;;
    --stage-dir) STAGE_DIR="${2:-}"; shift 2 ;;
    --pci) PCI_ADDR="${2:-}"; shift 2 ;;
    --kernel) KERNEL_IMG="${2:-}"; shift 2 ;;
    --initramfs) INITRAMFS_IMG="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "ERROR: build-usb.sh must be run inside CachyOS Linux." >&2
  exit 1
fi

if [[ -z "$MOUNT_POINT" && -z "$STAGE_DIR" ]]; then
  echo "ERROR: Specify --mount <usb-mount-path> or --stage-dir <dir>." >&2
  usage
  exit 1
fi

TARGET="${MOUNT_POINT:-$STAGE_DIR}"
ESP_PATH="$(cachyos_detect_esp)"
PKGBASE="$(cachyos_pkgbase "$KVER")"

if [[ -n "$MOUNT_POINT" ]]; then
  if [[ ! -d "$MOUNT_POINT" ]]; then
    echo "ERROR: Mount path does not exist: $MOUNT_POINT" >&2
    exit 1
  fi
  FSTYPE="$(findmnt -no FSTYPE --target "$MOUNT_POINT" || true)"
  SRC_DEV="$(findmnt -no SOURCE --target "$MOUNT_POINT" || true)"
  if [[ "$FSTYPE" != "vfat" ]]; then
    echo "ERROR: $MOUNT_POINT is '$FSTYPE', expected FAT32 ('vfat') for UEFI boot." >&2
    exit 1
  fi
  if [[ "$MOUNT_POINT" == "/" || "$MOUNT_POINT" == "/boot" || "$MOUNT_POINT" == "/efi" || "$MOUNT_POINT" == "/boot/efi" ]]; then
    echo "REFUSING to write to internal system mount: $MOUNT_POINT" >&2
    exit 1
  fi
  TRAN="$(lsblk -no TRAN "$SRC_DEV" 2>/dev/null | head -n1 || true)"
  RM="$(lsblk -no RM "$SRC_DEV" 2>/dev/null | head -n1 || true)"
  if [[ "$TRAN" != "usb" && "$RM" != "1" ]]; then
    echo "REFUSING: $SRC_DEV ($MOUNT_POINT) does not appear to be a removable USB device (TRAN=$TRAN, RM=$RM)." >&2
    exit 1
  fi
  echo "[ok] Verified FAT32 USB mount: $MOUNT_POINT ($SRC_DEV)"
else
  mkdir -p "$TARGET"
  echo "[ok] Staging USB bundle into local directory: $TARGET"
fi

# 1. Verify gpu_unlock kernel module is installed for active kernel
if ! modinfo -k "$KVER" gpu_unlock >/dev/null 2>&1; then
  echo "ERROR: gpu_unlock module not found for kernel $KVER." >&2
  echo "Install Zagitta/gpu-unlock first (make install-arch), then re-run." >&2
  exit 1
fi
echo "[ok] Found gpu_unlock module for kernel $KVER (pkgbase: ${PKGBASE:-unknown})"

# 2. Resolve exact kernel & initramfs for the running kernel
if [[ -z "$KERNEL_IMG" ]]; then
  KERNEL_IMG="$(cachyos_resolve_kernel "$KVER" "$ESP_PATH" || true)"
fi
if [[ -z "$INITRAMFS_IMG" ]]; then
  INITRAMFS_IMG="$(cachyos_resolve_initramfs "$KVER" "$ESP_PATH" || true)"
fi

if [[ -z "$KERNEL_IMG" || ! -f "$KERNEL_IMG" || -z "$INITRAMFS_IMG" || ! -f "$INITRAMFS_IMG" ]]; then
  echo "ERROR: Could not locate kernel ($KERNEL_IMG) or initramfs ($INITRAMFS_IMG) for $KVER." >&2
  echo "Pass explicit --kernel <path> and --initramfs <path>." >&2
  exit 1
fi
echo "[ok] Resolved kernel   : $KERNEL_IMG"
echo "[ok] Resolved initramfs: $INITRAMFS_IMG"

# 3. Verify initramfs actually embeds gpu_unlock + firmware
MOD_CHECK_RC=0
cachyos_initramfs_has_module "$INITRAMFS_IMG" "gpu_unlock" || MOD_CHECK_RC=$?
if [[ "$MOD_CHECK_RC" -eq 1 ]]; then
  echo "ERROR: $INITRAMFS_IMG does not contain gpu_unlock.ko. Run 'sudo mkinitcpio -P' (or rebuild dracut) first." >&2
  exit 1
elif [[ "$MOD_CHECK_RC" -eq 2 ]]; then
  echo "[warn] Neither lsinitcpio, lsinitrd, nor bsdtar available to inspect $INITRAMFS_IMG; continuing."
else
  echo "[ok] Verified gpu_unlock.ko is embedded inside $INITRAMFS_IMG"
fi

# 4. Locate systemd-boot EFI binary (or standalone GRUB fallback)
SDBOOT_EFI="/usr/lib/systemd/boot/efi/systemd-bootx64.efi"
if [[ ! -f "$SDBOOT_EFI" && -n "$ESP_PATH" && -f "${ESP_PATH}/EFI/systemd/systemd-bootx64.efi" ]]; then
  SDBOOT_EFI="${ESP_PATH}/EFI/systemd/systemd-bootx64.efi"
fi

# 5. Build clean base kernel cmdline from /proc/cmdline
BASE_CMDLINE="$(tr ' ' '\n' < /proc/cmdline | grep -vE '^(BOOT_IMAGE=|initrd=|gpu_unlock\.)' | tr '\n' ' ' | xargs)"
echo "[info] Base cmdline: $BASE_CMDLINE"

# 6. Resolve microcode if external
UCODE_IMG="$(cachyos_resolve_ucode "$ESP_PATH" || true)"

# 7. Copy files cleanly onto USB / stage dir
mkdir -p "$TARGET/EFI/BOOT" "$TARGET/cachyos-unlock"

cp -v "$KERNEL_IMG" "$TARGET/cachyos-unlock/vmlinuz-cachyos"
cp -v "$INITRAMFS_IMG" "$TARGET/cachyos-unlock/initramfs-cachyos.img"

UCODE_SD_LINE=""
UCODE_GRUB_ARG=""
if [[ -n "$UCODE_IMG" && -f "$UCODE_IMG" ]]; then
  UCODE_NAME="$(basename "$UCODE_IMG")"
  cp -v "$UCODE_IMG" "$TARGET/cachyos-unlock/${UCODE_NAME}"
  UCODE_SD_LINE="initrd  /cachyos-unlock/${UCODE_NAME}"
  UCODE_GRUB_ARG="/cachyos-unlock/${UCODE_NAME} "
fi

if [[ -f "$SDBOOT_EFI" ]]; then
  mkdir -p "$TARGET/loader/entries"
  cp -v "$SDBOOT_EFI" "$TARGET/EFI/BOOT/BOOTX64.EFI"

  cat > "$TARGET/loader/loader.conf" <<'EOF'
default cachyos-rtx3090-unlock.conf
timeout 5
console-mode max
editor yes
EOF

  {
    echo "title   CachyOS (RTX 3090 Unlocked - USB Test)"
    echo "linux   /cachyos-unlock/vmlinuz-cachyos"
    [[ -n "$UCODE_SD_LINE" ]] && echo "$UCODE_SD_LINE"
    echo "initrd  /cachyos-unlock/initramfs-cachyos.img"
    echo "options ${BASE_CMDLINE} gpu_unlock.targets=${PCI_ADDR}"
  } > "$TARGET/loader/entries/cachyos-rtx3090-unlock.conf"

  {
    echo "title   CachyOS (Stock Fallback - USB)"
    echo "linux   /cachyos-unlock/vmlinuz-cachyos"
    [[ -n "$UCODE_SD_LINE" ]] && echo "$UCODE_SD_LINE"
    echo "initrd  /cachyos-unlock/initramfs-cachyos.img"
    echo "options ${BASE_CMDLINE}"
  } > "$TARGET/loader/entries/cachyos-stock-usb.conf"

  MANIFEST_BOOT_GLOBS="EFI/BOOT/BOOTX64.EFI cachyos-unlock/* loader/loader.conf loader/entries/*.conf"
elif command -v grub-mkstandalone >/dev/null 2>&1; then
  mkdir -p "$TARGET/boot/grub"
  cat > "$TARGET/boot/grub/grub.cfg" <<EOF
set timeout=5
set default=0

menuentry "CachyOS (RTX 3090 Unlocked - USB Test)" {
    linux /cachyos-unlock/vmlinuz-cachyos ${BASE_CMDLINE} gpu_unlock.targets=${PCI_ADDR}
    initrd ${UCODE_GRUB_ARG}/cachyos-unlock/initramfs-cachyos.img
}

menuentry "CachyOS (Stock Fallback - USB)" {
    linux /cachyos-unlock/vmlinuz-cachyos ${BASE_CMDLINE}
    initrd ${UCODE_GRUB_ARG}/cachyos-unlock/initramfs-cachyos.img
}
EOF
  grub-mkstandalone -O x86_64-efi -o "$TARGET/EFI/BOOT/BOOTX64.EFI" "boot/grub/grub.cfg=$TARGET/boot/grub/grub.cfg"
  MANIFEST_BOOT_GLOBS="EFI/BOOT/BOOTX64.EFI cachyos-unlock/* boot/grub/grub.cfg"
else
  echo "ERROR: Neither systemd-bootx64.efi nor grub-mkstandalone found." >&2
  exit 1
fi

# 8. Write integrity manifest
(
  cd "$TARGET"
  {
    echo "# CachyOS RTX 3090 USB Test Manifest"
    echo "# Built: $(date -Iseconds)"
    echo "# Host Kernel: $KVER (pkgbase: ${PKGBASE:-unknown})"
    echo "# Target PCI: $PCI_ADDR"
    # shellcheck disable=SC2086
    sha256sum $MANIFEST_BOOT_GLOBS
  } > USB-MANIFEST.txt
)

sync
echo
echo "=== USB Bundle Ready ==="
cat "$TARGET/USB-MANIFEST.txt"
echo
echo "Next steps:"
echo "1. Verify Secure Boot is disabled in ASUS BIOS (or module is MOK/sbctl signed)."
echo "2. Full power off: systemctl poweroff (do NOT warm reboot)."
echo "3. Power on -> F8 ASUS Boot Menu -> select UEFI USB stick."
echo "4. Select 'CachyOS (RTX 3090 Unlocked - USB Test)', then run ./scripts/verify-unlock.sh."
