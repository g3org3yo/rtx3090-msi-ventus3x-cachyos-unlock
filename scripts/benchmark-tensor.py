#!/usr/bin/env python3
"""
4096x4096 PyTorch GEMM Tensor Benchmark (with pure FP32 negative control).
Matches the methodology used in g3org3yo/rtx3090-msi-ventus3x-windows-unlock:
  - 3 warmup sweeps + 5 measured runs x 50 iterations
  - Reports median TFLOPS across FP16, BF16, TF32, and pure FP32 (allow_tf32=False).
"""

import argparse
import json
import statistics
import time

import torch


def bench_dtype(dtype, allow_tf32: bool, size: int, iters: int, runs: int, warmups: int):
    torch.backends.cuda.matmul.allow_tf32 = allow_tf32
    a = torch.randn(size, size, device="cuda", dtype=dtype)
    b = torch.randn(size, size, device="cuda", dtype=dtype)
    flops = 2 * (size ** 3)

    for _ in range(warmups):
        for _ in range(10):
            _ = torch.matmul(a, b)
        torch.cuda.synchronize()

    tflops_runs = []
    ms_runs = []
    for _ in range(runs):
        torch.cuda.synchronize()
        t0 = time.perf_counter()
        for _ in range(iters):
            _ = torch.matmul(a, b)
        torch.cuda.synchronize()
        dt = time.perf_counter() - t0
        per_iter_s = dt / iters
        tflops_runs.append((flops / per_iter_s) / 1e12)
        ms_runs.append(per_iter_s * 1e3)

    return {
        "median_tflops": round(statistics.median(tflops_runs), 2),
        "min_tflops": round(min(tflops_runs), 2),
        "max_tflops": round(max(tflops_runs), 2),
        "median_ms": round(statistics.median(ms_runs), 3),
        "runs": [round(x, 2) for x in tflops_runs],
    }


def main():
    parser = argparse.ArgumentParser(description="RTX 3090 Tensor Unlock GEMM Benchmark")
    parser.add_argument("--size", type=int, default=4096)
    parser.add_argument("--iters", type=int, default=50)
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--warmups", type=int, default=3)
    parser.add_argument("--json-out", type=str, default="")
    args = parser.parse_args()

    if not torch.cuda.is_available():
        raise SystemExit("ERROR: CUDA is not available in this Python environment.")

    name = torch.cuda.get_device_name(0)
    print(f"GPU: {name} | PyTorch: {torch.__version__} | CUDA: {torch.version.cuda}")
    print(f"Matrix: {args.size}x{args.size} | {args.warmups} warmups + {args.runs} runs x {args.iters} iters\n")

    cases = [
        ("FP16 (Half)", torch.float16, False),
        ("BF16 (Bfloat16)", torch.bfloat16, False),
        ("TF32 (TensorFloat)", torch.float32, True),
        ("FP32 (Negative Control)", torch.float32, False),
    ]

    results = {}
    print(f"{'Mode':<26} | {'Median TFLOPS':>13} | {'Range':>17} | {'Iter (ms)':>9}")
    print("-" * 74)
    for label, dt, tf32 in cases:
        res = bench_dtype(dt, tf32, args.size, args.iters, args.runs, args.warmups)
        results[label] = res
        rng = f"{res['min_tflops']:.2f} - {res['max_tflops']:.2f}"
        print(f"{label:<26} | {res['median_tflops']:>13.2f} | {rng:>17} | {res['median_ms']:>9.3f}")

    if args.json_out:
        with open(args.json_out, "w", encoding="utf-8") as fh:
            json.dump({"gpu": name, "torch": torch.__version__, "results": results}, fh, indent=2)
        print(f"\nSaved JSON report to {args.json_out}")


if __name__ == "__main__":
    main()
