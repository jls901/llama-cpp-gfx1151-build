#!/bin/sh
# Print the latest ROCm release version from AMD's "stable" repo (Packages
# index). The old https://repo.radeon.com/rocm/ listing is frozen at 7.2.4.
ROCM_LATEST=$(curl -fsSL \
    "https://stable.repo.amd.com/rocm/core/packages/ubuntu2404/dists/stable/main/binary-amd64/Packages" \
    | awk '/^Package: amdrocm$/{p=1; next} p && /^Version: /{print $2; p=0}' \
    | sort -Vu | tail -1 \
    | cut -d'-' -f1)
if [ -z "$ROCM_LATEST" ]; then
    ROCM_LATEST=10.2.0
fi
echo "$ROCM_LATEST"
