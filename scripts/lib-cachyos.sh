#!/usr/bin/env bash
# Shared helper library for CachyOS kernel, initramfs, microcode, and ESP detection.
# Safe to source from multiple scripts; does not mutate system state.

cachyos_detect_esp() {
  local esp=""
  if command -v bootctl >/dev/null 2>&1; then
    esp="$(bootctl --print-esp-path 2>/dev/null || true)"
  fi
  if [[ -n "$esp" && -d "$esp" ]]; then
    echo "$esp"
    return 0
  fi
  for cand in /efi /boot/efi /boot; do
    if [[ -d "$cand" ]] && [[ "$(findmnt -no FSTYPE --target "$cand" 2>/dev/null || true)" == "vfat" ]]; then
      echo "$cand"
      return 0
    fi
  done
  echo ""
}

cachyos_pkgbase() {
  local kver="${1:-$(uname -r)}"
  local pb=""
  for f in "/usr/lib/modules/${kver}/pkgbase" "/lib/modules/${kver}/pkgbase"; do
    if [[ -f "$f" ]]; then
      pb="$(tr -d '[:space:]' < "$f")"
      break
    fi
  done
  echo "$pb"
}

cachyos_resolve_kernel() {
  local kver="${1:-$(uname -r)}"
  local esp="${2:-$(cachyos_detect_esp)}"
  local pkgbase
  pkgbase="$(cachyos_pkgbase "$kver")"

  # 1. Check BOOT_IMAGE from /proc/cmdline if present
  local boot_img=""
  boot_img="$(tr ' ' '\n' < /proc/cmdline 2>/dev/null | awk -F= '/^BOOT_IMAGE=/{print $2; exit}' || true)"
  if [[ -n "$boot_img" ]]; then
    # Strip GRUB device prefix or Btrfs subvolume prefix if present
    boot_img="${boot_img#(*)}"
    for cand in "$boot_img" "/boot/${boot_img#/}" "${esp}/${boot_img#/}"; do
      if [[ -n "$cand" && -f "$cand" ]]; then
        echo "$cand"
        return 0
      fi
    done
  fi

  # 2. Match exact pkgbase (handles linux-cachyos, linux-cachyos-bore, linux-cachyos-lto, etc.)
  local cands=()
  if [[ -n "$pkgbase" ]]; then
    cands+=(
      "/boot/vmlinuz-${pkgbase}"
      "${esp}/vmlinuz-${pkgbase}"
      "${esp}/EFI/cachyos/vmlinuz-${pkgbase}"
      "${esp}/${pkgbase}/vmlinuz"
    )
  fi
  cands+=(
    "/boot/vmlinuz-${kver}"
    "${esp}/vmlinuz-${kver}"
  )

  for cand in "${cands[@]}"; do
    if [[ -n "$cand" && -f "$cand" ]]; then
      echo "$cand"
      return 0
    fi
  done

  # 3. Last resort: only auto-pick if exactly one vmlinuz-* exists in /boot
  local found=()
  while IFS= read -r -d '' f; do
    found+=("$f")
  done < <(find /boot -maxdepth 1 -type f -name 'vmlinuz-*' -print0 2>/dev/null)
  if [[ ${#found[@]} -eq 1 ]]; then
    echo "${found[0]}"
    return 0
  fi

  return 1
}

cachyos_resolve_initramfs() {
  local kver="${1:-$(uname -r)}"
  local esp="${2:-$(cachyos_detect_esp)}"
  local pkgbase
  pkgbase="$(cachyos_pkgbase "$kver")"

  local cands=()
  if [[ -n "$pkgbase" ]]; then
    cands+=(
      "/boot/initramfs-${pkgbase}.img"
      "${esp}/initramfs-${pkgbase}.img"
      "${esp}/EFI/cachyos/initramfs-${pkgbase}.img"
      "${esp}/${pkgbase}/initramfs"
      "/boot/booster-${pkgbase}.img"
    )
  fi
  cands+=(
    "/boot/initramfs-${kver}.img"
    "${esp}/initramfs-${kver}.img"
  )

  for cand in "${cands[@]}"; do
    if [[ -n "$cand" && -f "$cand" ]]; then
      echo "$cand"
      return 0
    fi
  done

  local found=()
  while IFS= read -r -d '' f; do
    [[ "$f" == *-fallback.img ]] && continue
    found+=("$f")
  done < <(find /boot -maxdepth 1 -type f -name 'initramfs-*.img' -print0 2>/dev/null)
  if [[ ${#found[@]} -eq 1 ]]; then
    echo "${found[0]}"
    return 0
  fi

  return 1
}

cachyos_resolve_ucode() {
  local esp="${1:-$(cachyos_detect_esp)}"
  for cand in /boot/amd-ucode.img "${esp}/amd-ucode.img" /boot/intel-ucode.img "${esp}/intel-ucode.img"; do
    if [[ -n "$cand" && -f "$cand" ]]; then
      echo "$cand"
      return 0
    fi
  done
  return 1
}

cachyos_initramfs_has_module() {
  local img="$1"
  local mod="$2"
  if command -v lsinitcpio >/dev/null 2>&1; then
    lsinitcpio "$img" 2>/dev/null | grep -qE "(^|/)${mod}\.ko(\.zst|\.xz|\.gz)?$"
    return $?
  elif command -v lsinitrd >/dev/null 2>&1; then
    lsinitrd "$img" 2>/dev/null | grep -qE "(^|/)${mod}\.ko(\.zst|\.xz|\.gz)?$"
    return $?
  elif command -v bsdtar >/dev/null 2>&1; then
    bsdtar -tf "$img" 2>/dev/null | grep -qE "(^|/)${mod}\.ko(\.zst|\.xz|\.gz)?$"
    return $?
  fi
  return 2
}

cachyos_kernel_ge_7_4() {
  local kver="${1:-$(uname -r)}"
  local maj min
  maj="$(echo "$kver" | cut -d. -f1 | tr -cd '0-9')"
  min="$(echo "$kver" | cut -d. -f2 | tr -cd '0-9')"
  [[ -z "$maj" || -z "$min" ]] && return 1
  (( maj > 7 || (maj == 7 && min >= 4) ))
}
