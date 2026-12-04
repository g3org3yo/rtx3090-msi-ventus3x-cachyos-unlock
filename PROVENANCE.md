# Software Provenance & Upstream References

## 1. Upstream Linux Reference
- **Repository:** [`Zagitta/gpu-unlock`](https://github.com/Zagitta/gpu-unlock)
- **Version / Commit Audited:** Release `2.0.0`, commit `7eb51bcc` (2026-10-28)
- **License:** `GPL-2.0-only` (kernel module & packaging)
- **Card Recipe:** `kernel/gpu_unlock/recipes.c` -> `GA102(0x2204)` -> `ga10x` family (Status: Stable, 100+ user reports)
- **Firmware Extraction Inputs:**
  - `NVIDIA-kernel-module-source-610.43.03.tar.xz` (SHA-256: `7e118923c7a23edc36114d63273a46e3e04e9af98695a42203e7ac2dfe9fc1dc`)
  - `NVIDIA-Linux-x86_64-610.43.03-no-compat32.run` (SHA-256: `e084451db730a6df29d3d74f655749c4d236e3c945f7d94b5205e84318fe2f90`)
  - Downloaded directly from `https://download.nvidia.com/XFree86/...` during `makepkg` / `make inputs` (no dependency on `archive.cachyos.org`).

## 2. Related Windows Reference & Hardware Archive
- **Windows Upstream:** [`windows-GPU-UNLOCK/Windows-GPU-UNLOCK`](https://github.com/windows-GPU-UNLOCK/Windows-GPU-UNLOCK)
- **Validated Hardware Issue:** [`#316`](https://github.com/windows-GPU-UNLOCK/Windows-GPU-UNLOCK/issues/316) (and [`issuecomment-6755376814`](https://github.com/windows-GPU-UNLOCK/Windows-GPU-UNLOCK/issues/316#issuecomment-6755376814) clarifying benchmark scope and negative controls)
- **Companion Windows Repo:** [`g3org3yo/rtx3090-msi-ventus3x-windows-unlock`](https://github.com/g3org3yo/rtx3090-msi-ventus3x-windows-unlock)

## 3. Repository Policy
- No proprietary NVIDIA firmware binaries (`.bin`), VBIOS/PROM dumps, or machine secrets are stored in this repository.
- Firmware extraction occurs locally on the target CachyOS host during `Zagitta/gpu-unlock` package compilation (`makepkg -sif` / `make install-arch`).
