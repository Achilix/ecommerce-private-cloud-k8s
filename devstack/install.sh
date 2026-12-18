#!/usr/bin/env bash
# DevStack installer — run on the Azure VM as the 'stack' user.
# Usage:  bash ~/devstack/install.sh
# Prereq: ~/devstack/local.conf must exist (copy devstack/local.conf.example).
set -euo pipefail

# Pinned stable branch — change deliberately, never track 'master'.
DEVSTACK_BRANCH="${DEVSTACK_BRANCH:-stable/2024.1}"
DEVSTACK_DIR="${DEVSTACK_DIR:-$HOME/devstack}"

if [ ! -d "$DEVSTACK_DIR/.git" ]; then
  echo ">> Cloning DevStack ($DEVSTACK_BRANCH) into $DEVSTACK_DIR"
  git clone -b "$DEVSTACK_BRANCH" https://opendev.org/openstack/devstack "$DEVSTACK_DIR"
else
  echo ">> DevStack already cloned at $DEVSTACK_DIR"
fi

cd "$DEVSTACK_DIR"

if [ ! -f local.conf ]; then
  echo "ERROR: $DEVSTACK_DIR/local.conf not found." >&2
  echo "Copy devstack/local.conf.example to $DEVSTACK_DIR/local.conf and edit it first." >&2
  exit 1
fi

# Warn if HOST_IP is still a placeholder.
if grep -q '<private IP' local.conf; then
  echo "ERROR: local.conf still contains the HOST_IP placeholder." >&2
  echo "Set HOST_IP to this VM's private IP: hostname -I | awk '{print \$1}'" >&2
  exit 1
fi

echo ">> Starting ./stack.sh — this takes 30-60 minutes. Watch for errors."
./stack.sh

echo ">> DevStack install finished. Next: bash ~/devstack/post-install.sh"
