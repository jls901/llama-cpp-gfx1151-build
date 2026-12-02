#!/bin/sh
set -e

# Detect and install the ROCm dev toolchain for gfx1151 (RDNA4 / Strix Point)
# from AMD's new "stable" repository.
#
# The old repo (https://repo.radeon.com/rocm/apt/) is frozen at 7.2.4, so
# "auto-detect latest" builds silently stuck on ROCm 7.2 — whose hipcc has a
# gfx1151 codegen bug in the fattn-mma-f16 template instances.
#
# ROCm >= 10 ships from:
#   repo : https://stable.repo.amd.com/rocm/core/packages/ubuntu2404/
#   suite: stable (component: main, arch: amd64)
#   key  : https://stable.repo.amd.com/rocm/gpg/packages.gpg (ASCII armored)
#
# Package names changed to amdrocm* metapackages — the old rocm-dev /
# rocm-libs / hip-runtime-amd / rocblas / hipsparse / hipsolver / miopen-hip /
# rccl / rocm-cmake names no longer exist. The gfx1151 dev metapackage
# amdrocm-core-dev<MM>-gfx1151 provides everything the llama.cpp HIP build
# needs: clang/hipcc toolchain, HIP runtime dev (find_package(hip)), and the
# hipblas/rocblas/hipsparse/hipsolver/miopen/rccl dev libraries.

# Detect latest ROCm release from the repo's Packages index (e.g. 10.2.0)
ROCM_LATEST=$(curl -fsSL \
    "https://stable.repo.amd.com/rocm/core/packages/ubuntu2404/dists/stable/main/binary-amd64/Packages" \
    | awk '/^Package: amdrocm$/{p=1; next} p && /^Version: /{print $2; p=0}' \
    | sort -Vu | tail -1 \
    | cut -d'-' -f1)
if [ -z "$ROCM_LATEST" ]; then
    ROCM_LATEST=10.2.0
fi
# Metapackage names take only major.minor, e.g. amdrocm-core-dev10.2-gfx1151
ROCM_MM=$(echo "$ROCM_LATEST" | cut -d'.' -f1-2)
echo "Using ROCm version: $ROCM_LATEST (meta: amdrocm-core-dev${ROCM_MM}-gfx1151)"

# Setup new AMD ROCm repo
mkdir -p /etc/apt/keyrings
rm -f /etc/apt/keyrings/amdrocm.gpg
curl -fsSL https://stable.repo.amd.com/rocm/gpg/packages.gpg \
    | gpg --batch --no-tty --dearmor -o /etc/apt/keyrings/amdrocm.gpg
echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/amdrocm.gpg] https://stable.repo.amd.com/rocm/core/packages/ubuntu2404/ stable main" \
    > /etc/apt/sources.list.d/amdrocm.list

# Install the gfx1151 dev metapackage (replaces the old rocm-dev + libs set).
# No pinning needed: amdrocm* names only exist in the new repo.
apt-get update
apt-get install -y --no-install-recommends \
    "amdrocm-core-dev${ROCM_MM}-gfx1151"

# Clean up
apt-get clean
rm -rf /var/lib/apt/lists/*
