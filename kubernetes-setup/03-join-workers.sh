#!/usr/bin/env bash
# 03-join-workers.sh — run on EACH worker node as user 'ubuntu' with sudo.
# Requires ~/join.sh copied from the master (see 02-kubeadm-init.sh).
# The join token expires after 24h — regenerate with 'kubeadm token create
# --print-join-command' on the master if it fails.
set -euo pipefail

if [ ! -f "$HOME/join.sh" ]; then
  echo "ERROR: $HOME/join.sh not found. Copy it from the master first:" >&2
  echo "  scp ubuntu@<master-ip>:~/join.sh ~/$USER/join.sh" >&2
  exit 1
fi

bash "$HOME/join.sh"

echo ">> Worker $(hostname) joined. Verify on master: kubectl get nodes"
