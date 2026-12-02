#!/bin/sh
set -e

# Install the minimal ROCm runtime for the runtime image.
#
# Same repo and version detection as setup-rocm.sh so the runtime libraries
# always match what the builder stage compiled against.
#
# amdrocm<MM>-gfx1151 is the gfx1151 runtime metapackage: HIP runtime
# (libamdhip64) plus rocblas / hipsparse / hipsolver / miopen / rccl for
# this GPU. (Old rocm-libs / hip-runtime-amd / rocblas / miopen-hip names
# no longer exist in the ROCm >= 10 repo.)

# Detect latest ROCm release from the repo's Packages index (e.g. 10.2.0)
ROCM_LATEST=$(curl -fsSL \
    "https://stable.repo.amd.com/rocm/core/packages/ubuntu2404/dists/stable/main/binary-amd64/Packages" \
    | awk '/^Package: amdrocm$/{p=1; next} p && /^Version: /{print $2; p=0}' \
    | sort -Vu | tail -1 \
    | cut -d'-' -f1)
if [ -z "$ROCM_LATEST" ]; then
    ROCM_LATEST=10.2.0
fi
# Metapackage names take only major.minor, e.g. amdrocm10.2-gfx1151
ROCM_MM=$(echo "$ROCM_LATEST" | cut -d'.' -f1-2)
echo "Using ROCm version: $ROCM_LATEST (meta: amdrocm${ROCM_MM}-gfx1151)"

# Setup new AMD ROCm repo — skip if the base stage already configured it
# (the runtime image is built on top of base, where setup-rocm.sh did this;
# gpg --batch would otherwise refuse to overwrite the existing keyring).
if [ ! -f /etc/apt/keyrings/amdrocm.gpg ]; then
    mkdir -p /etc/apt/keyrings
    curl -fsSL https://stable.repo.amd.com/rocm/gpg/packages.gpg \
        | gpg --batch --no-tty --dearmor -o /etc/apt/keyrings/amdrocm.gpg
    echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/amdrocm.gpg] https://stable.repo.amd.com/rocm/core/packages/ubuntu2404/ stable main" \
        > /etc/apt/sources.list.d/amdrocm.list
fi

# Install the gfx1151 runtime metapackage
apt-get update
apt-get install -y --no-install-recommends \
    "amdrocm${ROCM_MM}-gfx1151"

# The metapackage postinst wires /opt/rocm/{bin,lib,...} and /usr/bin/hipcc
# via update-alternatives. Make the runtime libs visible to ldconfig:
echo "/opt/rocm/lib" > /etc/ld.so.conf.d/amdrocm.conf

# Clean up
apt-get clean
rm -rf /var/lib/apt/lists/*
