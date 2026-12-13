#!/bin/bash
# Package install for BOTH Ubuntu servers (runs as root, internet still available).
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# Wait for first-boot provisioning to finish so apt isn't locked
cloud-init status --wait >/dev/null 2>&1 || true

# ---- Add your packages here ------------------------------------------------
PACKAGES=(
  # nginx
  # openssh-server
  # python3-pip
)
# -----------------------------------------------------------------------------

apt-get update -y
if [ ${#PACKAGES[@]} -gt 0 ]; then
  apt-get install -y "${PACKAGES[@]}"
fi

# Extra setup commands (users, flags, services) go below.

echo "ubuntu setup complete on $(hostname)"
