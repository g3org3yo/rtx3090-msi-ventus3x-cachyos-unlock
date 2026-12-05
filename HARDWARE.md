# Hardware Specification & Dual-Boot Environment

This document records the physically verified hardware, storage layout, and CachyOS Linux software stack for the dual-boot **CachyOS Linux** + **Windows 11 Pro** workstation.

---

## 1. Verified GPU Hardware (Confirmed via `nvidia-smi -q` & `gpu_unlock` `dmesg`)

| Parameter | Verified Value |
|---|---|
| **GPU Model** | MSI GeForce RTX 3090 Ventus 3X OC 24GB |
| **Architecture / Silicon** | NVIDIA Ampere GA102 rev A1 (Chip ID `0xb72000a1`) |
| **PCI Vendor / Device ID** | `10DE:2204` |
| **PCI Subsystem ID** | `1462:3881` (MSI) |
| **PCI Bus Address (BDF)** | `0000:0a:00.0` (`0:10:0.0`) |
| **VBIOS Version** | `94.02.42.00.2F` (factory stock; unmodified) |
| **VRAM** | 24 GB GDDR6X (384-bit, Micron) |
| **Resizable BAR / BAR1** | Enabled (`32768 MiB` total BAR1) |
| **Board Power Limit** | 350 W default |
| **Display Topology** | Single discrete GPU (no iGPU present; DisplayPort attached directly to RTX 3090) |

---

## 2. Verified Host Platform

| Component | Verified Value |
|---|---|
| **Motherboard** | ASUSTeK COMPUTER INC. `TUF GAMING X570-PLUS (WI-FI)` |
| **UEFI / BIOS Version** | `5021` (2024-09-29, AGESA ComboV2PI 1.2.0.B) |
| **CPU** | AMD Ryzen 7 5800X 8-Core Processor (Socket AM4) |
| **RAM** | 32 GB DDR4 |
| **BIOS Settings for Unlock** | Above 4G Decoding: Enabled · Resizable BAR: Enabled · Secure Boot: `Other OS` (disabled for unsigned Phase 1 USB / unsigned DKMS module; optional `sbctl`/MOK signing for Secure Boot Enabled) |
| **Windows Fast Startup** | Disabled (`HiberbootEnabled = 0`) |

---

## 3. Verified Dual-Boot Storage Layout (`Samsung SSD 970 EVO Plus 500GB`, GPT)

| Partition | Filesystem / Role | Approximate Size | Notes |
|---|---|---:|---|
| Partition 1 (`nvme0n1p1`) | FAT32 EFI System Partition | 954 MiB / 1.00 GiB | Shared UEFI ESP (`/boot/efi` in CachyOS) |
| Partition 2 (`nvme0n1p2`) | Btrfs Linux Root | ~120.00 GiB | CachyOS subvolumes (`@`, `@home`, `@root`, `@srv`, `@cache`, `@log`, `@tmp`) |
| Partition 3 (`nvme0n1p3`) | NTFS Basic Data | 100 MiB | Secondary/legacy partition |
| Partition 4 (`nvme0n1p4`) | NTFS Basic Data | 100 MiB | Secondary/legacy partition |
| Partition 5 (`nvme0n1p5`) | Microsoft Reserved | 16 MiB | Windows MSR |
| Partition 6 (`nvme0n1p6`) | NTFS Windows System | ~343.67 GiB | Windows 11 Pro |
| Partition 7 (`nvme0n1p7`) | NTFS Windows Recovery | ~895 MiB | WinRE |

---

## 4. Verified CachyOS Linux Software Stack

| Component | Verified Value |
|---|---|
| **Distribution** | CachyOS Linux (`ID=cachyos`, `ID_LIKE=arch`) |
| **Primary Kernel** | `7.3.7-2-cachyos` (`pkgbase: linux-cachyos`, built with Clang 23.1.5 / LLVM) |
| **LTS Fallback Kernel** | `6.18.66-2-cachyos-lts` (built with GCC) |
| **NVIDIA Driver** | `linux-cachyos-nvidia-open 7.3.7-2` -> NVIDIA `620.85.02` (`nvidia-open` GSP) |
| **CUDA Toolkit** | CUDA 13.5 (`/opt/cuda/bin/nvcc`) |
| **DKMS & Unlock Packages** | `dkms 3.4.5-1`, `gpu-unlock-dkms 2.0.0-1`, `gpu-unlock-firmware 2.0.0-1` (`610.43.03`) |
| **Initramfs** | `mkinitcpio` (`systemd` hook) with `/etc/mkinitcpio.conf.d/zz-gpu-unlock.conf` (`MODULES=(gpu_unlock)`) |
| **Primary Internal Bootloader** | `GRUB 2.16` (`/boot/efi/EFI/CACHYOS/GRUBX64.EFI`) + `/etc/grub.d/09_cachyos_rtx3090_unlock` |
| **Dual-Boot Order & Fallbacks** | 1st: `Windows Boot Manager` (`08_os-prober`, `GRUB_DEFAULT=0`, `Boot0000*`) · 2nd: `CachyOS (RTX 3090 Unlocked)` (`09_cachyos_rtx3090_unlock`) · 3rd: Stock `CachyOS Linux` (`10_linux`) |
