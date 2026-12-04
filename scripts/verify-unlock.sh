#!/usr/bin/env bash
# Post-boot verification script for CachyOS gpu_unlock + NVIDIA driver state.

set -euo pipefail

PCI_ADDR="0000:0a:00.0"
RUN_BENCH=0
PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0

pass() { echo "[PASS] $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
warn() { echo "[WARN] $*"; WARN_COUNT=$((WARN_COUNT + 1)); }
fail() { echo "[FAIL] $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --pci) PCI_ADDR="${2:-}"; shift 2 ;;
    --bench) RUN_BENCH=1; shift ;;
    -h|--help)
      echo "Usage: ./scripts/verify-unlock.sh [--pci 0000:0a:00.0] [--bench]"
      exit 0
      ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "ERROR: verify-unlock.sh must be run inside CachyOS Linux." >&2
  exit 1
fi

echo "=== 1. Kernel & Opt-In Cmdline ==="
uname -a
CMDLINE="$(cat /proc/cmdline)"
echo "$CMDLINE"
if echo "$CMDLINE" | grep -qE "gpu_unlock\.targets=(all|${PCI_ADDR})"; then
  pass "Kernel cmdline contains gpu_unlock.targets opt-in"
else
  fail "Kernel cmdline missing gpu_unlock.targets=${PCI_ADDR} (or all)"
fi

echo
echo "=== 2. Module State & Parameters ==="
lsmod | grep -E 'gpu_unlock|nvidia' || true
if lsmod | grep -q '^gpu_unlock\b'; then
  pass "gpu_unlock kernel module is loaded"
else
  fail "gpu_unlock kernel module is NOT loaded (check Secure Boot / initramfs)"
fi

if [[ -d /sys/module/gpu_unlock/parameters ]]; then
  for p in /sys/module/gpu_unlock/parameters/*; do
    echo "  $(basename "$p") = $(cat "$p" 2>/dev/null || echo unreadable)"
  done
fi

echo
echo "=== 3. Kernel Log (gpu_unlock) ==="
KLOG="$(journalctl -k -b --no-pager 2>/dev/null | grep -i 'gpu_unlock' || dmesg 2>/dev/null | grep -i 'gpu_unlock' || true)"
if [[ -n "$KLOG" ]]; then
  echo "$KLOG"
  if echo "$KLOG" | grep -qiE 'unlocked|applied|enabled'; then
    pass "Kernel log confirms gpu_unlock ran"
  else
    warn "gpu_unlock log entries present — inspect lines above"
  fi
else
  warn "No gpu_unlock lines found in journalctl -k -b / dmesg"
fi

echo
echo "=== 4. PCIe Driver Binding & BAR1 ==="
if lspci -nnk -s "$PCI_ADDR"; then
  if lspci -nnk -s "$PCI_ADDR" | grep -q 'Kernel driver in use: nvidia'; then
    pass "PCI device $PCI_ADDR bound to nvidia driver"
  else
    fail "PCI device $PCI_ADDR is NOT bound to nvidia driver"
  fi
else
  fail "PCI device $PCI_ADDR not found"
fi
lspci -nnvvv -s "$PCI_ADDR" 2>/dev/null | grep -E 'Region|Resizable BAR|Kernel driver' || true

echo
echo "=== 5. NVIDIA SMI Telemetry ==="
if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi --query-gpu=name,pci.bus_id,vbios_version,driver_version,pstate,power.draw,power.limit,temperature.gpu --format=csv; then
  pass "nvidia-smi responding normally"
  nvidia-smi -q | grep -A 3 'BAR1 Memory Usage' || true
else
  fail "nvidia-smi failed or unavailable"
fi

if [[ "$RUN_BENCH" -eq 1 ]]; then
  echo
  echo "=== 6. CUDA cuBLAS GEMM Tensor Benchmark ==="
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  REPO_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
  CUBLAS_BIN="${SCRIPT_DIR}/benchmark-cublas"
  CUBLAS_SRC="${SCRIPT_DIR}/benchmark-cublas.cu"
  if [[ ! -x "$CUBLAS_BIN" && -f "$CUBLAS_SRC" ]] && command -v nvcc >/dev/null 2>&1; then
    nvcc -O3 -arch=sm_86 -lcublas -o "$CUBLAS_BIN" "$CUBLAS_SRC"
  fi
  if [[ -x "$CUBLAS_BIN" ]]; then
    mkdir -p "${REPO_DIR}/audit-logs"
    "$CUBLAS_BIN" --json-out "${REPO_DIR}/audit-logs/post-unlock-bench.json"
    if [[ -f "${REPO_DIR}/audit-logs/baseline-pre-unlock.json" ]]; then
      echo
      echo "--- Comparison vs baseline-pre-unlock.json ---"
      python3 - "${REPO_DIR}/audit-logs/baseline-pre-unlock.json" "${REPO_DIR}/audit-logs/post-unlock-bench.json" <<'PY'
import json, sys
pre = json.load(open(sys.argv[1]))["results"]
post = json.load(open(sys.argv[2]))["results"]
print(f"{'Mode':<26} | {'Before':>10} | {'After':>10} | {'Gain':>8}")
print("-" * 64)
for k, v in post.items():
    b = pre.get(k, {}).get("median_tflops")
    a = v["median_tflops"]
    gain = f"{a / b:.2f}x" if b else "n/a"
    b_str = f"{b:.2f}" if b else "n/a"
    print(f"{k:<26} | {b_str:>10} | {a:>10.2f} | {gain:>8}")
PY
    fi
  else
    warn "benchmark-cublas binary missing and nvcc unavailable"
  fi

  if python3 -c "import torch" >/dev/null 2>&1; then
    echo
    echo "=== 7. PyTorch GEMM Tensor Benchmark ==="
    python3 "${SCRIPT_DIR}/benchmark-tensor.py"
  else
    echo "[info] PyTorch not installed in python3; skipped benchmark-tensor.py (cuBLAS benchmark above already tests Tensor Cores directly)."
  fi
fi

echo
echo "=== Summary: PASS=${PASS_COUNT} WARN=${WARN_COUNT} FAIL=${FAIL_COUNT} ==="
[[ "$FAIL_COUNT" -eq 0 ]]
