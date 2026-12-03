FROM ubuntu:24.04 AS deps

ENV DEBIAN_FRONTEND=noninteractive

# Common build deps (gnupg/curl/ca-certificates needed by setup-rocm.sh)
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    cmake \
    git \
    curl \
    wget \
    pkg-config \
    libssl-dev \
    liburing-dev \
    gnupg \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# ==================== ROCm ====================

FROM deps AS base

# Detect latest ROCm (>= 10) and install the gfx1151 dev toolchain from the new AMD stable repo
COPY setup-rocm.sh /setup-rocm.sh
RUN chmod +x /setup-rocm.sh && /setup-rocm.sh

FROM base AS builder

# Clone llama.cpp (latest stable)
RUN git clone --depth 1 https://github.com/ggerganov/llama.cpp.git /opt/llama.cpp
WORKDIR /opt/llama.cpp

# Optimizations for Ryzen AI Max+ 395 (Zen 4 / RDNA 4)
# GFX1151 = RDNA 4 iGPU
ENV LLAMA_HIPBLAS=ON \
    AMDGPU_TARGETS=gfx1151 \
    HSA_ENABLE_SIWA=0 \
    CMAKE_BUILD_TYPE=Release

# GGML_HIP_NO_VMM: HIP's virtual-memory manager is buggy on gfx1151 (can corrupt
# allocations). It defaults ON upstream, but pin it explicitly so a future
# default flip can't silently break this target.
RUN cmake -B build -DCMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE} -DGGML_HIP=ON -DLLAMA_HIPBLAS=${LLAMA_HIPBLAS} -DCMAKE_HIP_ARCHITECTURES=gfx1151 -DAMDGPU_TARGETS=gfx1151 -DGGML_NATIVE=ON -DGGML_HIP_GRAPHS=ON -DGGML_HIP_NO_VMM=ON -DBLAS=ON -DLLAMA_BUILD=ON -DLLAMA_TESTS=OFF && cmake --build build --config Release -j$(nproc)

FROM base AS runtime

# Install the gfx1151 ROCm runtime metapackage (same version as the build)
COPY setup-rocm-runtime.sh /setup-rocm-runtime.sh
RUN chmod +x /setup-rocm-runtime.sh && /setup-rocm-runtime.sh

# Copy built binaries
COPY --from=builder /opt/llama.cpp/build/bin/llama-server /usr/local/bin/llama-server
COPY --from=builder /opt/llama.cpp/build/bin/llama-cli /usr/local/bin/llama-cli
COPY --from=builder /opt/llama.cpp/build/bin/llama-bench /usr/local/bin/llama-bench
COPY --from=builder /opt/llama.cpp/build/bin/llama-perplexity /usr/local/bin/llama-perplexity
COPY --from=builder /opt/llama.cpp/build/bin/lib*-impl.so /usr/local/lib/
COPY --from=builder /opt/llama.cpp/build/bin/libggml*.so* /usr/local/lib/
COPY --from=builder /opt/llama.cpp/build/bin/libllama*.so* /usr/local/lib/
COPY --from=builder /opt/llama.cpp/build/bin/libmtmd.so* /usr/local/lib/

RUN ldconfig

# Route rocBLAS matmuls through hipBLASLt (ships tuned gfx1151 kernels).
# The single biggest prompt-processing win on this hardware.
ENV ROCBLAS_USE_HIPBLASLT=1

EXPOSE 8080

ENTRYPOINT ["/usr/local/bin/llama-server"]
# Tuned defaults for the Ryzen AI Max+ 395 iGPU: full GPU offload, flash
# attention (native MMA path on current master), and batch sizes that keep
# the RDNA4 compute units fed. --no-mmap is NOT needed: upstream's iGPU-aware
# load-mode auto already avoids mmap on unified-memory APUs.
CMD ["--host", "0.0.0.0", "--port", "8080", "-ngl", "99", "-fa", "on", "-b", "2048", "-ub", "512"]

# ==================== Vulkan ====================

FROM deps AS vulkan-builder

# Install Vulkan SDK from LunarG repo (+ OpenBLAS for CPU fallback)
COPY setup-vulkan.sh /setup-vulkan.sh
RUN chmod +x /setup-vulkan.sh && /setup-vulkan.sh

# Clone llama.cpp (latest stable)
RUN git clone --depth 1 https://github.com/ggerganov/llama.cpp.git /opt/llama.cpp
WORKDIR /opt/llama.cpp

ENV CMAKE_BUILD_TYPE=Release

# Vulkan is arch-agnostic: no GPU target pinning needed
RUN cmake -B build -DCMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE} -DGGML_VULKAN=ON -DGGML_NATIVE=ON -DBLAS=ON -DLLAMA_BUILD=ON -DLLAMA_TESTS=OFF && cmake --build build --config Release -j$(nproc)

FROM deps AS vulkan-runtime

# Vulkan loader + Mesa ANV driver.
# gfx1151 (RDNA 4 / Strix Point) needs Mesa >= 25, noble ships Mesa 24 -> use kisak PPA
RUN apt-get update && apt-get install -y --no-install-recommends \
    software-properties-common \
    && add-apt-repository -y ppa:kisak/kisak-mesa \
    && apt-get update && apt-get install -y --no-install-recommends \
    libvulkan1 \
    mesa-vulkan-drivers \
    vulkan-tools \
    && rm -rf /var/lib/apt/lists/*

# Copy built binaries
COPY --from=vulkan-builder /opt/llama.cpp/build/bin/llama-server /usr/local/bin/llama-server
COPY --from=vulkan-builder /opt/llama.cpp/build/bin/llama-cli /usr/local/bin/llama-cli
COPY --from=vulkan-builder /opt/llama.cpp/build/bin/llama-bench /usr/local/bin/llama-bench
COPY --from=vulkan-builder /opt/llama.cpp/build/bin/llama-perplexity /usr/local/bin/llama-perplexity
COPY --from=vulkan-builder /opt/llama.cpp/build/bin/lib*-impl.so /usr/local/lib/
COPY --from=vulkan-builder /opt/llama.cpp/build/bin/libggml*.so* /usr/local/lib/
COPY --from=vulkan-builder /opt/llama.cpp/build/bin/libllama*.so* /usr/local/lib/
COPY --from=vulkan-builder /opt/llama.cpp/build/bin/libmtmd.so* /usr/local/lib/

RUN ldconfig

EXPOSE 8080

ENTRYPOINT ["/usr/local/bin/llama-server"]
CMD ["--host", "0.0.0.0", "--port", "8080"]
