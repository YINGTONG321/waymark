#!/usr/bin/env bash
# One-command Proxmox VE host script (Proxmox Helper-Scripts style).
# Run this in the Proxmox VE *host* shell to automatically download Debian 13,
# create a lean unprivileged LXC, install waymarkd, and print the Setup URI.
set -euo pipefail

if ! command -v pct >/dev/null 2>&1 || ! command -v pveam >/dev/null 2>&1; then
  echo "Error: run this script on your Proxmox VE host shell (not inside an LXC)." >&2
  exit 1
fi

PUBLIC_URL="${WAYMARK_PUBLIC_URL:-}"
if [[ -z "$PUBLIC_URL" ]]; then
  read -r -p "Public HTTPS URL for Waymark (e.g. https://waymark.example.com): " PUBLIC_URL
fi
PUBLIC_URL="${PUBLIC_URL:-https://waymark.example.com}"

TRUST_PROXY="${WAYMARK_TRUST_PROXY:-true}"
HOSTNAME="${WAYMARK_HOSTNAME:-waymark}"
BRIDGE="${WAYMARK_BRIDGE:-vmbr0}"
TEMPLATE_STORAGE="${WAYMARK_TEMPLATE_STORAGE:-local}"
ROOTFS_STORAGE="${WAYMARK_STORAGE:-local-lvm}"
REPO_URL="${WAYMARK_REPO_URL:-https://github.com/YINGTONG321/waymark.git}"
BRANCH="${WAYMARK_BRANCH:-main}"
CTID="${WAYMARK_CTID:-$(pvesh get /cluster/nextid)}"

echo "==> Updating Proxmox CT template index..."
pveam update >/dev/null

HOST_ARCH="$(dpkg --print-architecture)"
TEMPLATE="$(pveam available --section system | awk -v arch="_${HOST_ARCH}." '$2 ~ /^debian-13-standard/ && index($2, arch) {print $2}' | sort -V | tail -n1)"
if [[ -z "$TEMPLATE" ]]; then
  echo "Error: could not locate a debian-13-standard (${HOST_ARCH}) CT template." >&2
  exit 1
fi

if ! pveam list "$TEMPLATE_STORAGE" 2>/dev/null | grep -q "$TEMPLATE"; then
  echo "==> Downloading ${TEMPLATE} to ${TEMPLATE_STORAGE}..."
  pveam download "$TEMPLATE_STORAGE" "$TEMPLATE"
fi

echo "==> Creating unprivileged LXC ${CTID} (${HOSTNAME}) on ${ROOTFS_STORAGE}..."
pct create "$CTID" "${TEMPLATE_STORAGE}:vztmpl/${TEMPLATE}" \
  --hostname "$HOSTNAME" \
  --cores 1 \
  --memory 512 \
  --swap 256 \
  --rootfs "${ROOTFS_STORAGE}:4" \
  --net0 "name=eth0,bridge=${BRIDGE},ip=dhcp" \
  --unprivileged 1 \
  --features nesting=1 \
  --onboot 1 \
  --start 1

echo "==> Waiting for LXC ${CTID} network..."
for _ in $(seq 1 30); do
  if pct exec "$CTID" -- getent hosts github.com >/dev/null 2>&1; then
    break
  fi
  sleep 1
done

echo "==> Installing waymarkd inside LXC ${CTID}..."
pct exec "$CTID" -- env \
  WAYMARK_PUBLIC_URL="$PUBLIC_URL" \
  WAYMARK_TRUST_PROXY="$TRUST_PROXY" \
  WAYMARK_REPO_URL="$REPO_URL" \
  WAYMARK_BRANCH="$BRANCH" \
  bash -c 'apt-get update -qq && apt-get install -y -qq curl ca-certificates && curl -fsSL "https://raw.githubusercontent.com/YINGTONG321/waymark/${WAYMARK_BRANCH}/deploy/proxmox/install-lxc.sh" | bash'

sleep 2
LXC_IP="$(pct exec "$CTID" -- hostname -I | awk '{print $1}')"

echo ""
echo "========================================================================"
echo " WAYMARK LXC READY"
echo "========================================================================"
echo " Container ID : ${CTID} (${HOSTNAME})"
echo " Local IP     : http://${LXC_IP}:8080"
echo " Public URL   : ${PUBLIC_URL}"
echo "------------------------------------------------------------------------"
echo " Point your Cloudflare Tunnel / Caddy / Tailscale Funnel at:"
echo "   http://${LXC_IP}:8080"
echo "========================================================================"
echo ""
pct exec "$CTID" -- journalctl -u waymarkd -n 25 --no-pager
