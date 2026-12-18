#!/usr/bin/env bash
# Part 1 of restore, run as root inside a fresh WSL Ubuntu: system packages and the Linux user.
# The user name must be "machenike": Claude's memory is stored under /home/machenike.
set -euo pipefail
U=machenike
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q git gh gpg rsync python3 python3-venv curl unzip ca-certificates jq
id "$U" >/dev/null 2>&1 || useradd -m -s /bin/bash -G sudo "$U"
echo "$U ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/90-$U && chmod 440 /etc/sudoers.d/90-$U
grep -q "default=$U" /etc/wsl.conf 2>/dev/null || printf '[user]\ndefault=%s\n' "$U" >> /etc/wsl.conf
echo "root part done"
