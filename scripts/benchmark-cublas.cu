#include <cublas_v2.h>
#include <cuda_bf16.h>
#include <cuda_fp16.h>
#include <cuda_runtime.h>

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#define CHECK_CUDA(call)                                                     \
  do {                                                                       \
    cudaError_t err = (call);                                                \
    if (err != cudaSuccess) {                                                \
      fprintf(stderr, "CUDA error at %s:%d: %s\n", __FILE__, __LINE__,       \
              cudaGetErrorString(err));                                      \
      return 1;                                                              \
    }                                                                        \
  } while (0)

#define CHECK_CUBLAS(call)                                                   \
  do {                                                                       \
    cublasStatus_t st = (call);                                              \
    if (st != CUBLAS_STATUS_SUCCESS) {                                       \
      fprintf(stderr, "cuBLAS error at %s:%d: %d\n", __FILE__, __LINE__,     \
              static_cast<int>(st));                                         \
      return 1;                                                              \
    }                                                                        \
  } while (0)

struct CaseSpec {
  const char* label;
  cudaDataType_t a_type;
  cudaDataType_t b_type;
  cudaDataType_t c_type;
  cublasComputeType_t compute_type;
  cublasMath_t math_mode;
  bool use_fp16_alpha;
};

struct BenchResult {
  std::string label;
  double median_tflops;
  double min_tflops;
  double max_tflops;
  double median_ms;
  std::vector<double> runs;
};

static int run_case(cublasHandle_t handle, const CaseSpec& spec, int size,
                    int iters, int runs, int warmups, void* d_A, void* d_B,
                    void* d_C, BenchResult* out) {
  CHECK_CUBLAS(cublasSetMathMode(handle, spec.math_mode));

  const float alpha_f = 1.0f;
  const float beta_f = 0.0f;
  const __half alpha_h = __float2half(1.0f);
  const __half beta_h = __float2half(0.0f);
  const void* alpha = spec.use_fp16_alpha ? static_cast<const void*>(&alpha_h)
                                          : static_cast<const void*>(&alpha_f);
  const void* beta = spec.use_fp16_alpha ? static_cast<const void*>(&beta_h)
                                         : static_cast<const void*>(&beta_f);

  const double flops = 2.0 * static_cast<double>(size) *
                       static_cast<double>(size) * static_cast<double>(size);

  for (int w = 0; w < warmups; ++w) {
    for (int i = 0; i < 10; ++i) {
      CHECK_CUBLAS(cublasGemmEx(handle, CUBLAS_OP_N, CUBLAS_OP_N, size, size,
                                size, alpha, d_A, spec.a_type, size, d_B,
                                spec.b_type, size, beta, d_C, spec.c_type, size,
                                spec.compute_type, CUBLAS_GEMM_DEFAULT_TENSOR_OP));
    }
    CHECK_CUDA(cudaDeviceSynchronize());
  }

  std::vector<double> tflops_runs;
  std::vector<double> ms_runs;
  tflops_runs.reserve(runs);
  ms_runs.reserve(runs);

  for (int r = 0; r < runs; ++r) {
    CHECK_CUDA(cudaDeviceSynchronize());
    auto t0 = std::chrono::steady_clock::now();
    for (int i = 0; i < iters; ++i) {
      CHECK_CUBLAS(cublasGemmEx(handle, CUBLAS_OP_N, CUBLAS_OP_N, size, size,
                                size, alpha, d_A, spec.a_type, size, d_B,
                                spec.b_type, size, beta, d_C, spec.c_type, size,
                                spec.compute_type, CUBLAS_GEMM_DEFAULT_TENSOR_OP));
    }
    CHECK_CUDA(cudaDeviceSynchronize());
    auto t1 = std::chrono::steady_clock::now();
    double dt = std::chrono::duration<double>(t1 - t0).count();
    double per_iter_s = dt / static_cast<double>(iters);
    tflops_runs.push_back((flops / per_iter_s) / 1e12);
    ms_runs.push_back(per_iter_s * 1e3);
  }

  std::vector<double> sorted_tf = tflops_runs;
  std::vector<double> sorted_ms = ms_runs;
  std::sort(sorted_tf.begin(), sorted_tf.end());
  std::sort(sorted_ms.begin(), sorted_ms.end());

  out->label = spec.label;
  out->median_tflops = sorted_tf[sorted_tf.size() / 2];
  out->min_tflops = sorted_tf.front();
  out->max_tflops = sorted_tf.back();
  out->median_ms = sorted_ms[sorted_ms.size() / 2];
  out->runs = tflops_runs;
  return 0;
}

int main(int argc, char** argv) {
  int size = 4096;
  int iters = 50;
  int runs = 5;
  int warmups = 3;
  std::string json_out;

  for (int i = 1; i < argc; ++i) {
    if (strcmp(argv[i], "--size") == 0 && i + 1 < argc) {
      size = atoi(argv[++i]);
    } else if (strcmp(argv[i], "--iters") == 0 && i + 1 < argc) {
      iters = atoi(argv[++i]);
    } else if (strcmp(argv[i], "--runs") == 0 && i + 1 < argc) {
      runs = atoi(argv[++i]);
    } else if (strcmp(argv[i], "--warmups") == 0 && i + 1 < argc) {
      warmups = atoi(argv[++i]);
    } else if (strcmp(argv[i], "--json-out") == 0 && i + 1 < argc) {
      json_out = argv[++i];
    }
  }

  cudaDeviceProp prop{};
  CHECK_CUDA(cudaGetDeviceProperties(&prop, 0));
  int rt_ver = 0;
  CHECK_CUDA(cudaRuntimeGetVersion(&rt_ver));

  printf("GPU: %s (SM %d.%d) | CUDA Runtime: %d.%d\n", prop.name, prop.major,
         prop.minor, rt_ver / 1000, (rt_ver % 1000) / 10);
  printf("Matrix: %dx%d | %d warmups + %d runs x %d iters\n\n", size, size,
         warmups, runs, iters);

  size_t elem_count = static_cast<size_t>(size) * static_cast<size_t>(size);
  size_t buf_bytes = elem_count * sizeof(float);
  void *d_A = nullptr, *d_B = nullptr, *d_C = nullptr;
  CHECK_CUDA(cudaMalloc(&d_A, buf_bytes));
  CHECK_CUDA(cudaMalloc(&d_B, buf_bytes));
  CHECK_CUDA(cudaMalloc(&d_C, buf_bytes));
  CHECK_CUDA(cudaMemset(d_A, 0x3c, buf_bytes));
  CHECK_CUDA(cudaMemset(d_B, 0x3c, buf_bytes));
  CHECK_CUDA(cudaMemset(d_C, 0, buf_bytes));

  cublasHandle_t handle = nullptr;
  CHECK_CUBLAS(cublasCreate(&handle));

  std::vector<CaseSpec> cases = {
      {"FP16 (FP16 accum)", CUDA_R_16F, CUDA_R_16F, CUDA_R_16F,
       CUBLAS_COMPUTE_16F, CUBLAS_DEFAULT_MATH, true},
      {"FP16 (FP32 accum)", CUDA_R_16F, CUDA_R_16F, CUDA_R_16F,
       CUBLAS_COMPUTE_32F, CUBLAS_DEFAULT_MATH, false},
      {"BF16 (FP32 accum)", CUDA_R_16BF, CUDA_R_16BF, CUDA_R_16BF,
       CUBLAS_COMPUTE_32F, CUBLAS_DEFAULT_MATH, false},
      {"TF32 (TensorFloat)", CUDA_R_32F, CUDA_R_32F, CUDA_R_32F,
       CUBLAS_COMPUTE_32F_FAST_TF32, CUBLAS_TF32_TENSOR_OP_MATH, false},
      {"FP32 (Negative Control)", CUDA_R_32F, CUDA_R_32F, CUDA_R_32F,
       CUBLAS_COMPUTE_32F, CUBLAS_PEDANTIC_MATH, false},
  };

  std::vector<BenchResult> results;
  printf("%-26s | %13s | %17s | %9s\n", "Mode", "Median TFLOPS", "Range",
         "Iter (ms)");
  printf(
      "------------------------------------------------------------------------"
      "--\n");
  for (const auto& c : cases) {
    BenchResult res;
    if (run_case(handle, c, size, iters, runs, warmups, d_A, d_B, d_C, &res) !=
        0) {
      return 1;
    }
    results.push_back(res);
    char rng[64];
    snprintf(rng, sizeof(rng), "%.2f - %.2f", res.min_tflops, res.max_tflops);
    printf("%-26s | %13.2f | %17s | %9.3f\n", res.label.c_str(),
           res.median_tflops, rng, res.median_ms);
  }

  if (!json_out.empty()) {
    FILE* f = fopen(json_out.c_str(), "w");
    if (!f) {
      fprintf(stderr, "ERROR: Failed to open %s for writing\n",
              json_out.c_str());
      return 1;
    }
    fprintf(f, "{\n  \"gpu\": \"%s\",\n  \"results\": {\n", prop.name);
    for (size_t i = 0; i < results.size(); ++i) {
      const auto& r = results[i];
      fprintf(f,
              "    \"%s\": {\"median_tflops\": %.2f, \"min_tflops\": %.2f, "
              "\"max_tflops\": %.2f, \"median_ms\": %.3f}%s\n",
              r.label.c_str(), r.median_tflops, r.min_tflops, r.max_tflops,
              r.median_ms, (i + 1 < results.size()) ? "," : "");
    }
    fprintf(f, "  }\n}\n");
    fclose(f);
    printf("\nSaved JSON report to %s\n", json_out.c_str());
  }

  cublasDestroy(handle);
  cudaFree(d_A);
  cudaFree(d_B);
  cudaFree(d_C);
  return 0;
}
