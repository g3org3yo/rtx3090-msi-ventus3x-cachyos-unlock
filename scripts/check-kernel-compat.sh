#!/usr/bin/env bash
# Pre-build kernel compatibility check & optional patch helper for Zagitta/gpu-unlock.
# Specifically guards against upstream issue #386 on Linux 7.4+ kernels
# (missing #include <linux/umh.h> when call_usermodehelper is used).

set -euo pipefail

REPO_DIR=""
APPLY=0
KVER="$(uname -r)"

usage() {
  cat <<'EOF'
Usage: ./scripts/check-kernel-compat.sh --repo <path-to-zagitta-gpu-unlock> [--apply] [--kver <uname-r>]

Checks:
  1. Matching kernel headers exist at /usr/lib/modules/<kver>/build
  2. If kernel >= 7.4 (or always on inspection), scans kernel/gpu_unlock/*.c for
     call_usermodehelper() without #include <linux/umh.h> (Zagitta/gpu-unlock#386).
  3. With --apply, injects the version-guarded <linux/umh.h> include cleanly.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo) REPO_DIR="${2:-}"; shift 2 ;;
    --apply) APPLY=1; shift ;;
    --kver) KVER="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib-cachyos.sh
source "${SCRIPT_DIR}/lib-cachyos.sh"

PKGBASE="$(cachyos_pkgbase "$KVER")"
echo "Kernel release : $KVER"
echo "Kernel pkgbase : ${PKGBASE:-unknown}"

if [[ -d "/usr/lib/modules/${KVER}/build" ]]; then
  echo "[ok] Kernel headers found: /usr/lib/modules/${KVER}/build"
else
  echo "[FAIL] Missing kernel headers for ${KVER}." >&2
  if [[ -n "$PKGBASE" ]]; then
    echo "       Install with: sudo pacman -S --needed ${PKGBASE}-headers" >&2
  fi
  exit 1
fi

if cachyos_kernel_ge_7_4 "$KVER"; then
  echo "[info] Linux >= 7.4 detected ($KVER) — checking upstream #386 (<linux/umh.h>)"
else
  echo "[info] Kernel < 7.4 ($KVER) — #386 include bug does not affect this kernel, checking source anyway."
fi

if [[ -z "$REPO_DIR" ]]; then
  echo "[info] No --repo supplied; header check complete."
  exit 0
fi

SRC_DIR="${REPO_DIR}/kernel/gpu_unlock"
if [[ ! -d "$SRC_DIR" ]]; then
  echo "ERROR: $SRC_DIR not found." >&2
  exit 1
fi

NEEDS_PATCH=0
for cfile in "${SRC_DIR}"/*.c; do
  [[ -f "$cfile" ]] || continue
  if grep -q 'call_usermodehelper' "$cfile" && ! grep -q '<linux/umh.h>' "$cfile"; then
    NEEDS_PATCH=1
    echo "[WARN] $(basename "$cfile") calls call_usermodehelper() without <linux/umh.h> (issue #386)."
    if [[ "$APPLY" -eq 1 ]]; then
      cp -a "$cfile" "${cfile}.bak-386"
      python3 - "$cfile" <<'PY'
import pathlib, re, sys

p = pathlib.Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
guard = (
    "#include <linux/version.h>\n"
    "#if LINUX_VERSION_CODE >= KERNEL_VERSION(7, 4, 0)\n"
    "#include <linux/umh.h>\n"
    "#endif\n"
)

if "#include <linux/version.h>" in txt:
    new_txt = txt.replace(
        "#include <linux/version.h>\n",
        "#include <linux/version.h>\n#if LINUX_VERSION_CODE >= KERNEL_VERSION(7, 4, 0)\n#include <linux/umh.h>\n#endif\n",
        1,
    )
else:
    m = list(re.finditer(r"^#include <linux/[^>]+>\n", txt, flags=re.MULTILINE))
    if not m:
        raise SystemExit("Could not find <linux/*.h> include anchor")
    pos = m[-1].end()
    new_txt = txt[:pos] + guard + txt[pos:]

p.write_text(new_txt, encoding="utf-8")
print(f"[ok] Applied #386 <linux/umh.h> guard to {p.name} (backup: {p.name}.bak-386)")
PY
    fi
  fi
done

if [[ "$NEEDS_PATCH" -eq 0 ]]; then
  echo "[ok] Source does not trigger issue #386 (either <linux/umh.h> is present or call_usermodehelper is unused)."
elif [[ "$APPLY" -eq 0 ]] && cachyos_kernel_ge_7_4 "$KVER"; then
  echo "Re-run with --apply before building on Linux >= 7.4." >&2
  exit 2
fi
