# MSI RTX 3090 Ventus 3X OC — CachyOS Linux GPU Unlock

[![release](https://img.shields.io/github/v/release/g3org3yo/rtx3090-msi-ventus3x-cachyos-unlock?label=download)](https://github.com/g3org3yo/rtx3090-msi-ventus3x-cachyos-unlock/releases/latest)

[![Target GPU](https://img.shields.io/badge/GPU-RTX%203090%2010DE%3A2204-76B900.svg)](HARDWARE.md)
[![Subsystem](https://img.shields.io/badge/Subsys-MSI%201462%3A3881-blue.svg)](HARDWARE.md)
[![OS](https://img.shields.io/badge/OS-CachyOS%20Linux%207.3.7--2-00AA88.svg)](#1-architecture-cachyos-linux-vs-windows-11-usb)
[![Upstream](https://img.shields.io/badge/Upstream-Zagitta%2Fgpu--unlock%20v2.0.0-orange.svg)](https://github.com/Zagitta/gpu-unlock)
[![Status](https://img.shields.io/badge/Status-Hardware%20Verified-brightgreen.svg)](#3-verified-benchmark-results-cuda-135-cublas-gemm)
[![License: MIT](https://img.shields.io/badge/License-MIT%20%2F%20GPL--2.0--only-yellow.svg)](LICENSE)

Physically validated CachyOS Linux GPU Tensor Core unlock setup, standalone FAT32 USB test builder, native CUDA cuBLAS GEMM benchmark, and reversible dual-boot GRUB integration for the **MSI GeForce RTX 3090 Ventus 3X OC 24GB** (`10DE:2204 / 1462:3881` at PCI `0000:0a:00.0`) on an **ASUS TUF GAMING X570-PLUS (WI-FI)** workstation dual-booting **CachyOS Linux** and **Windows 11 Pro**.

> **IMPORTANT SCOPE NOTICE:**
> This repository documents and automates a **physically validated configuration** on one exact hardware/OS stack (using upstream [`Zagitta/gpu-unlock`](https://github.com/Zagitta/gpu-unlock) `v2.0.0`).
> Companion Windows 11 validation archive: [`g3org3yo/rtx3090-msi-ventus3x-windows-unlock`](https://github.com/g3org3yo/rtx3090-msi-ventus3x-windows-unlock).

---

## Verified End-to-End Execution Chain

`COLD POWER-OFF -> UEFI Boot (Test USB or GRUB "CachyOS (RTX 3090 Unlocked)") -> Early initramfs loads gpu_unlock.ko (before nvidia) -> Opt-in match on 0000:0a:00.0 (GA102 10DE:2204) -> FWSEC unlock pass 1/2 & 2/2 (ret=0) -> SS0=0x88888888, SS1=0x8 + PCIe FLR -> nvidia-open 620.85.02 binds cleanly -> Resizable BAR 32 GiB active -> Verified Tensor throughput uplift (+87% BF16 / +84% TF32 / +80% FP16 FP32-accum) while FP32 control stays flat (0.99x)`

---

## 1. Architecture: CachyOS Linux vs. Windows 11 USB

Unlike the Windows 11 unlock (`Windows-GPU-UNLOCK`), which runs a pre-boot UEFI application (`UNLOCK-HEADLESS.EFI`) before `bootmgfw.efi`, **`Zagitta/gpu-unlock` v2.0.0 on Linux is NOT a UEFI executable**.

| Aspect | Windows 11 Repo (`Windows-GPU-UNLOCK`) | CachyOS Linux (`Zagitta/gpu-unlock` v2.0.0) |
|---|---|---|
| **Unlock Mechanism** | Pre-boot UEFI runtime (`UNLOCK-HEADLESS.EFI`) chainloading `bootmgfw.efi` | Out-of-tree Linux DKMS kernel module (`gpu_unlock.ko`) loaded in `initramfs` |
| **Timing** | Before Windows EFI handoff (`StartImage`) | Early `initramfs`, strictly **before** `nvidia` / `nvidia-open` binds `0000:0a:00.0` |
| **Opt-in Gate** | Booting from dedicated USB or F8 EFI entry | Kernel command line: `gpu_unlock.targets=0000:0a:00.0` (inactive if omitted) |
| **Speed Selectors** | `SS0=0x88888888`, `SS1=0x00000008` + FLR | `SS0=0x88888888`, `SS1=0x8` + FLR (via `recipes.c` `GA102(0x2204)`) |
| **Firmware Source** | Private local 5-file asset extraction | Downloaded & SHA-256 verified from NVIDIA `610.43.03` during local package build |
| **Driver Compatibility** | Unmodified NVIDIA Windows WDDM driver (`621.14`) | Unmodified Linux `nvidia-open` (`620.85.02`) or proprietary `nvidia` |
| **Suspend / Resume** | Not supported across power-off | Built-in PM notifier (`gpu_unlock.resume=1` default) re-unlocks after S3 resume |
| **Secure Boot** | Must be **Disabled** (`Other OS`) | Must be **Disabled** (`Other OS`) OR `gpu_unlock.ko` signed (MOK / `sbctl`) |
| **Dual-Boot Impact** | Separate USB or Windows boot flow | **Zero impact** on `Windows Boot Manager` or stock `CachyOS Linux` entry |

---

## 2. Verified Target Hardware & Software Profile

| Component | Verified Value |
|---|---|
| **GPU Model** | MSI GeForce RTX 3090 Ventus 3X OC 24GB |
| **Silicon & PCI ID** | GA102 rev A1 (`0xb72000a1`), `10DE:2204`, Subsystem `1462:3881` |
| **PCI Bus Address** | `0000:0a:00.0` |
| **VBIOS** | `94.02.42.00.2F` (stock factory; never cross-flashed) |
| **Resizable BAR** | Enabled (`BAR1 Memory Usage: Total 32768 MiB`) |
| **Motherboard / BIOS** | ASUS TUF GAMING X570-PLUS (WI-FI), BIOS `5021` (AGESA ComboV2PI 1.2.0.B) |
| **CPU / RAM** | AMD Ryzen 7 5800X / 32 GB DDR4 |
| **OS & Kernel** | CachyOS Linux, `7.3.7-2-cachyos` (`pkgbase: linux-cachyos`, Clang 23.1.5) |
| **NVIDIA Driver & CUDA** | `linux-cachyos-nvidia-open 620.85.02` (`nvidia-open` GSP) + CUDA 13.5 |
| **Unlock Module** | `Zagitta/gpu-unlock v2.0.0` (`gpu-unlock-dkms 2.0.0-1` + `gpu-unlock-firmware 2.0.0-1`) |
| **Internal Bootloader** | `GRUB 2.16` (`/boot/efi/EFI/CACHYOS/GRUBX64.EFI`), Btrfs root (`subvol=@`) |
| **NVMe Partitioning** | `nvme0n1p1` = 954 MiB ESP, `nvme0n1p2` = ~120 GiB CachyOS Btrfs, `nvme0n1p6` = ~343 GiB Windows 11 Pro |

---

## 3. Verified Benchmark Results (CUDA 13.5 cuBLAS GEMM)

Measured on the exact CachyOS host (`7.3.7-2-cachyos`, `nvidia-open 620.85.02`, 350 W stock power limit) using [`scripts/benchmark-cublas.cu`](scripts/benchmark-cublas.cu) (`nvcc -O3 -arch=sm_86 -lcublas`).

*Methodology: `4096x4096` square GEMM, 3 warmup sweeps + 5 measured runs × 50 iterations. Primary metric: median TFLOPS.*

| Precision / Compute Mode | Pre-Unlock (Stock) | Post-Unlock (`gpu_unlock`) | Speedup | Notes |
|---|---:|---:|---:|---|
| **BF16 (`CUBLAS_COMPUTE_32F`)** | 66.60 TFLOPS | **124.79 TFLOPS** | **1.87×** | Uncapped from 1:2 consumer rate (+87.4%) |
| **TF32 (`CUBLAS_COMPUTE_32F_FAST_TF32`)** | 33.02 TFLOPS | **60.82 TFLOPS** | **1.84×** | Uncapped from 1:2 consumer rate (+84.2%) |
| **FP16 (`CUBLAS_COMPUTE_32F` accum)** | 66.62 TFLOPS | **119.94 TFLOPS** | **1.80×** | Uncapped from 1:2 consumer rate (+80.0%) |
| **FP16 (`CUBLAS_COMPUTE_16F` accum)** | 124.59 TFLOPS | 110.31 TFLOPS | 0.89× | Already unthrottled on GA102 GeForce (350 W power-limited) |
| **FP32 (`CUBLAS_PEDANTIC_MATH` control)** | 23.48 TFLOPS | 23.21 TFLOPS | **0.99×** | Non-Tensor CUDA cores — unchanged as expected |

### Architectural Notes
1. **Why FP16 (FP32 accum), BF16, and TF32 scale ~1.80×–1.87× while FP16 (FP16 accum) does not:** On Ampere GA102 consumer cards, NVIDIA leaves `FP16` with `FP16` accumulation unthrottled (~125 TFLOPS inside the 350 W board power limit) while halving `FP16 (FP32 accum)`, `BF16`, and `TF32` Tensor throughput to 1:2. Unlocking restores those three Tensor paths to full 1:1 hardware speed, bringing them right up to the same 350 W power ceiling (~120–125 TFLOPS). Meanwhile, pure non-Tensor `FP32` remains flat (`0.99×`), proving this is a genuine Tensor Core rate unlock rather than a clock artifact.
2. **`nvidia-open` Clock Telemetry (`nvidia-smi`):** As documented in upstream [`Zagitta/gpu-unlock#258`](https://github.com/Zagitta/gpu-unlock/issues/258), `nvidia-open` drivers (`595.99+`, including `620.85.02`) can report static idle clock telemetry (`210 MHz`) in `nvidia-smi` under load even while delivering full unlocked ~125 TFLOPS GEMM throughput. Always verify with actual GEMM compute rather than clock readouts alone.

### Verified Kernel Log (`journalctl -k -b | grep gpu_unlock`)

```text
pci 0000:0a:00.0: gpu_unlock: stage=claim device=0x2204 family=GA102/GA103/GA104/GA106 cmd=0x3 original=0x3 bar_len=0x1000000 region=1 enabled=0 master=0
pci 0000:0a:00.0: gpu_unlock: stage=gfw plm=0xffffff8f ss0=0x71240112 ss1=0x0 wpr2_hi=0x0
pci 0000:0a:00.0: gpu_unlock: pass=1/2 attempt=1 target=0x1fa7cc value=0xfffff0ff before=0x4cb8f after=0xfffff0ff wpr2=0x5f54000:0x5ffee00 reset_plm=0xffffffff mbox=0x0:0xfffdf000 ret=0
pci 0000:0a:00.0: gpu_unlock: pass=2/2 attempt=1 target=0x823804 value=0xffffffff before=0x4cb8f after=0xffffffff wpr2=0x5f54000:0x5ffee00 reset_plm=0xffffffff mbox=0x0:0xfffdf000 ret=0
pci 0000:0a:00.0: gpu_unlock: stage=host ss0=0x88888888 ss1=0x8 plm_feat=0xffffffff plm_wpr_cfg=0xfffff0ff
pci 0000:0a:00.0: gpu_unlock: stage=flr post_wpr2=0x1ffffe00:0x0 ss0=0x88888888 ss1=0x8 plm=0xffffffff cmd=0x3 devsta=0x0 chip=0xb72000a1
pci 0000:0a:00.0: gpu_unlock: stage=handoff ret=0 state=4 retained=0 pages=0/20606 cleanup=0
pci 0000:0a:00.0: gpu_unlock: unlocked
```

---

## 4. Prerequisites & BIOS Settings

1. **ASUS UEFI BIOS Settings (`TUF GAMING X570-PLUS (WI-FI)`):**
   - `Advanced -> PCI Subsystem Settings -> Above 4G Decoding`: **Enabled**
   - `Advanced -> PCI Subsystem Settings -> Re-Size BAR Support`: **Auto / Enabled**
   - `Boot -> Secure Boot -> OS Type`: **Other OS** (required to boot the unsigned `systemd-boot` test USB and load unsigned `gpu_unlock.ko`; alternatively configure `sbctl` / DKMS MOK signing if you want Secure Boot Enabled).
2. **CachyOS Packages:**
   - Matching kernel headers (`linux-cachyos-headers`), `base-devel`, `dkms` (`dkms` on CachyOS also handles Clang/LLVM builds automatically — `7.3.7-2-cachyos` is built with `clang` rather than `gcc`), and CUDA toolkit (`cuda` if compiling `benchmark-cublas.cu`) or Python `torch` (for `benchmark-tensor.py`).
3. **CachyOS Initramfs & Naming Gotchas Already Handled by These Scripts:**
   - **Kernel `pkgbase` filenames:** CachyOS names `/boot/vmlinuz-linux-cachyos` and `/boot/initramfs-linux-cachyos.img` from `/usr/lib/modules/$(uname -r)/pkgbase` (`linux-cachyos`), not from `$(uname -r)`.
   - **`systemd` initramfs hook (`#29`):** `/etc/mkinitcpio.conf.d/zz-gpu-unlock.conf` must list `gpu_unlock` (without `?`) because `systemd`'s `modules-load.d` fails to parse `gpu_unlock?`.
   - **Dual bootloaders (`CachyOS EAC`):** If a secondary `CachyOS EAC` `systemd-boot` entry exists alongside GRUB, `install-boot-entry.sh` checks `efibootmgr` `BootOrder` first so it targets the active GRUB configuration instead of the secondary `systemd-boot` directory.
   - **Linux >= 7.4 (`#386`):** `check-kernel-compat.sh` auto-detects kernels `>= 7.4` and injects `#include <linux/umh.h>` if `call_usermodehelper` lacks it.

---

## 5. Step-by-Step Guide

### Phase 1: Audit, Build `Zagitta/gpu-unlock`, and Test via Standalone FAT32 USB

The `gpu_unlock` module **does nothing at boot** unless `gpu_unlock.targets=0000:0a:00.0` is passed on the kernel command line. Your internal CachyOS and Windows entries remain untouched throughout Phase 1.

#### Option A — Single-Command Guided Bootstrap
```bash
chmod +x scripts/*.sh
./scripts/run-cachyos-setup.sh
```

#### Option B — Manual Step-by-Step

1. **System Audit & Backup (read-only):**
   ```bash
   chmod +x scripts/*.sh
   sudo ./scripts/audit-cachyos.sh --backup "$HOME/cachyos-boot-backup"
   ```

2. **Optional Pre-Unlock Baseline Benchmark:**
   ```bash
   nvcc -O3 -arch=sm_86 -lcublas -o scripts/benchmark-cublas scripts/benchmark-cublas.cu
   ./scripts/benchmark-cublas --json-out audit-logs/baseline-pre-unlock.json
   ```

3. **Clone, Compatibility-Check, Build, and Install `Zagitta/gpu-unlock` (`v2.0.0`):**
   ```bash
   sudo pacman -S --needed base-devel dkms linux-cachyos-headers
   git clone https://github.com/Zagitta/gpu-unlock.git ~/Projects/zagitta-gpu-unlock
   ./scripts/check-kernel-compat.sh --repo ~/Projects/zagitta-gpu-unlock --apply
   cd ~/Projects/zagitta-gpu-unlock/packaging/arch
   makepkg -f --noconfirm
   sudo pacman -U --needed \
     gpu-unlock-firmware-2.0.0-1-x86_64.pkg.tar.zst \
     gpu-unlock-dkms-2.0.0-1-any.pkg.tar.zst
   ```
   Verify the module is built and embedded in the initramfs:
   ```bash
   modinfo gpu_unlock
   sudo lsinitcpio "/boot/initramfs-$(cat /usr/lib/modules/$(uname -r)/pkgbase).img" | grep -E 'gpu_unlock\.ko|610\.43\.03'
   ```

4. **Build the Standalone FAT32 Test USB (Zero Writes to Internal NVMe ESP):**
   ```bash
   cd ~/Projects/rtx3090-msi-ventus3x-cachyos-unlock
   sudo ./scripts/build-usb.sh --mount /run/media/$USER/<USB_LABEL>
   (cd /run/media/$USER/<USB_LABEL> && sha256sum -c USB-MANIFEST.txt)
   ```

5. **Cold Power-Off & USB Boot Test:**
   - Run `systemctl poweroff` and wait ~10 seconds (a warm reboot does **not** clear GPU firmware/WPR2 state).
   - Ensure ASUS BIOS has `Secure Boot -> OS Type: Other OS`.
   - Power on, press **F8** (ASUS Boot Menu), select the **UEFI USB drive**, and pick **`CachyOS (RTX 3090 Unlocked - USB Test)`**.

6. **Post-Boot Verification & Benchmark Comparison:**
   ```bash
   cd ~/Projects/rtx3090-msi-ventus3x-cachyos-unlock
   ./scripts/verify-unlock.sh --bench
   ```
   `verify-unlock.sh --bench` verifies cmdline, `gpu_unlock` module status, `dmesg` unlock confirmation, `nvidia` driver binding, runs `benchmark-cublas` (and `benchmark-tensor.py` if PyTorch is installed), and prints a side-by-side comparison table against `audit-logs/baseline-pre-unlock.json`.

---

### Phase 2: Permanent Dual-Boot Bootloader Integration (GRUB / `systemd-boot` / Limine)

Only after the Phase 1 USB test passes cleanly (`PASS=5, WARN=0, FAIL=0`):

1. **Install the Isolated Boot Entry:**
   ```bash
   cd ~/Projects/rtx3090-msi-ventus3x-cachyos-unlock
   sudo ./scripts/install-boot-entry.sh
   ```
   Type `CONFIRM` when prompted. For GRUB, this:
   - Backs up `/etc/default/grub`, `/boot/grub/grub.cfg`, and `/etc/grub.d` to `/var/backups/rtx3090-gpu-unlock-<timestamp>/`.
   - Clones your active stock `CachyOS Linux` `menuentry` into `/etc/grub.d/09_cachyos_rtx3090_unlock` (directly above `10_linux`) with title **`CachyOS (RTX 3090 Unlocked)`** and appends `gpu_unlock.targets=0000:0a:00.0`.
   - Leaves the stock **`CachyOS Linux`** (`10_linux`) and **`Windows Boot Manager`** entry definitions **100% untouched**.
   - Regenerates `/boot/grub/grub.cfg` via `grub-mkconfig -o /boot/grub/grub.cfg`.

2. **Optional Dual-Boot GRUB Menu Ordering (`Windows` 1st, `Unlocked CachyOS` 2nd, `Stock CachyOS` 3rd):**
   By default (`GRUB_DEFAULT=0` in `/etc/default/grub`), placing `09_cachyos_rtx3090_unlock` before `10_linux` makes `CachyOS (RTX 3090 Unlocked)` the top entry while `30_os-prober` puts `Windows Boot Manager` further down. To place **`Windows Boot Manager`** first (`GRUB_DEFAULT=0`), **`CachyOS (RTX 3090 Unlocked)`** second, and stock **`CachyOS Linux`** third:
   ```bash
   sudo cp -a /boot/grub/grub.cfg /boot/grub/grub.cfg.bak-reorder && \
   sudo mv -v /etc/grub.d/30_os-prober /etc/grub.d/08_os-prober && \
   sudo grub-mkconfig -o /boot/grub/grub.cfg
   ```
   To prevent future `grub` package upgrades via `pacman` from recreating `/etc/grub.d/30_os-prober` alongside `/etc/grub.d/08_os-prober` (which would cause duplicate Windows entries), add this line to `/etc/pacman.conf` under `[options]`:
   ```ini
   NoExtract = etc/grub.d/30_os-prober
   ```
   *(If a future `grub` release updates `os-prober` logic, inspect the upstream script or temporarily re-extract it into `08_os-prober`.)*

3. **Test Cold Boot from Internal Drive:**
   - Unplug the test USB, run `systemctl poweroff`, power back on, and select **`CachyOS (RTX 3090 Unlocked)`** from the internal GRUB menu.
   - Re-run `./scripts/verify-unlock.sh --bench`.

4. **Clean Rollback (at any time):**
   ```bash
   sudo ./scripts/remove-boot-entry.sh
   ```
   To uninstall the module completely:
   ```bash
   sudo pacman -Rns gpu-unlock-dkms gpu-unlock-firmware
   sudo mkinitcpio -P
   ```

---

## 6. Kernel Update Maintenance Notes

- **DKMS rebuilds automatically** when `linux-cachyos` / `linux-cachyos-headers` update (`gpu_unlock.ko.zst` is rebuilt for the new kernel and included by `mkinitcpio`).
- **On CachyOS**, `/boot/vmlinuz-linux-cachyos` and `/boot/initramfs-linux-cachyos.img` keep stable `pkgbase` filenames across kernel upgrades, so `/etc/grub.d/09_cachyos_rtx3090_unlock` continues pointing to the updated kernel/initramfs automatically.
- **If you switch kernel flavors** (e.g., to `linux-cachyos-bore` or `linux-cachyos-lts`), or change root flags/initramfs paths, re-run:
  ```bash
  sudo ./scripts/remove-boot-entry.sh
  sudo ./scripts/install-boot-entry.sh
  ```
- **Cold Power-Off Rule:** Whenever switching between an unlocked CachyOS session and a stock session (or Windows without unlock), perform a full `systemctl poweroff` (cold boot) rather than a warm restart so GPU SRAM/WPR2 state resets cleanly.

---

## 7. Repository Layout & Publishing Policy

```text
rtx3090-msi-ventus3x-cachyos-unlock/
├── README.md                    # Architecture, verified benchmarks, and Phase 1/2 guide
├── HARDWARE.md                  # Verified hardware, NVMe layout, BIOS, and CachyOS stack
├── PROVENANCE.md                # Upstream commits, firmware SHA-256 inputs, and references
├── LICENSE                      # MIT (docs/scripts) + GPL-2.0-only upstream attribution
├── .gitignore                   # Excludes compiled binaries, logs, backups, firmware blobs
├── .gitattributes               # Enforces clean LF line endings for Linux scripts/sources
└── scripts/
    ├── lib-cachyos.sh           # Shared pkgbase, kernel/initramfs, microcode, and ESP helpers
    ├── check-kernel-compat.sh   # Kernel headers & Linux >= 7.4 (#386 <linux/umh.h>) check/patch
    ├── run-cachyos-setup.sh     # Single-command Phase 1 guided bootstrap
    ├── audit-cachyos.sh         # Read-only CachyOS system audit + config backup + SB checks
    ├── build-usb.sh             # Phase 1: Non-invasive FAT32 USB test builder + manifest
    ├── verify-unlock.sh         # Post-boot kernel/PCI/driver check + cuBLAS/PyTorch bench
    ├── benchmark-cublas.cu      # Zero-dependency 4096x4096 CUDA cuBLAS GEMM microbenchmark
    ├── benchmark-tensor.py      # 4096x4096 PyTorch GEMM (FP16/BF16/TF32/FP32 control)
    ├── install-boot-entry.sh    # Phase 2: Add isolated unlocked entry (GRUB/systemd-boot/Limine)
    └── remove-boot-entry.sh     # Phase 2: Cleanly revert unlocked boot entry
```

### Responsible Publishing Policy
- **No Proprietary Firmware:** No NVIDIA `.bin` blobs, GSP images, or VBIOS/PROM dumps are stored in this repository.
- **No Secrets or Machine Logs:** Local audit logs, raw JSON dumps, backups, and compiled binaries are excluded via `.gitignore`.
- **Upstream Attribution:** Built around [`Zagitta/gpu-unlock`](https://github.com/Zagitta/gpu-unlock) (`GPL-2.0-only`).
