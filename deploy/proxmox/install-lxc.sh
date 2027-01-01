#!/usr/bin/env bash
# Minimal Proxmox Debian/Ubuntu LXC installer for Waymark (waymarkd).
# Builds a static Go binary and registers a hardened systemd service.
set -euo pipefail

REPO_URL="${WAYMARK_REPO_URL:-https://github.com/YINGTONG321/waymark.git}"
BRANCH="${WAYMARK_BRANCH:-main}"
PUBLIC_URL="${WAYMARK_PUBLIC_URL:-https://waymark.example.com}"
TRUST_PROXY="${WAYMARK_TRUST_PROXY:-true}"
INSTALL_DIR="/opt/waymark"
DATA_DIR="/var/lib/waymark"

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Please run as root inside your Proxmox LXC." >&2
  exit 1
fi

apt-get update -qq
apt-get install -y -qq git golang-go ca-certificates qrencode curl

if ! id -u waymark >/dev/null 2>&1; then
  useradd --system --no-create-home --shell /usr/sbin/nologin waymark
fi

mkdir -p "$DATA_DIR"
chown waymark:waymark "$DATA_DIR"
chmod 700 "$DATA_DIR"

if [[ -d "$INSTALL_DIR/.git" ]]; then
  git -C "$INSTALL_DIR" fetch --depth=1 origin "$BRANCH"
  git -C "$INSTALL_DIR" checkout -B "$BRANCH" "origin/$BRANCH"
else
  git clone --depth=1 --branch "$BRANCH" "$REPO_URL" "$INSTALL_DIR"
fi

cd "$INSTALL_DIR/server"
go mod tidy
CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /usr/local/bin/waymarkd ./cmd/waymarkd

cat >/etc/systemd/system/waymarkd.service <<EOF
[Unit]
Description=Waymark Zero-Knowledge Family Locator Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=waymark
Group=waymark
Environment=WAYMARK_LISTEN=:8080
Environment=WAYMARK_DB_PATH=${DATA_DIR}/waymark.db
Environment=WAYMARK_PUBLIC_URL=${PUBLIC_URL}
Environment=WAYMARK_TRUST_PROXY=${TRUST_PROXY}
ExecStart=/usr/local/bin/waymarkd
Restart=on-failure
RestartSec=3
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ReadWritePaths=${DATA_DIR}

[Install]
WantedBy=multi-user.target
EOF

cat >/usr/local/bin/waymark-qr <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
URI=$(journalctl -u waymarkd --no-pager | grep -oE 'waymark://bootstrap\?[^[:space:]]+' | tail -n1 || true)
if [[ -z "$URI" ]]; then
  echo "No bootstrap URI found in waymarkd logs." >&2
  exit 1
fi
BOOTSTRAPPED=$(curl -sf http://127.0.0.1:8080/healthz | grep -oE '"bootstrapped":(true|false)' || true)
if [[ "$BOOTSTRAPPED" == '"bootstrapped":true' ]]; then
  echo "Server is already bootstrapped (setup is locked)." >&2
  echo "To start over, run: systemctl stop waymarkd && rm -f /var/lib/waymark/waymark.db* && systemctl start waymarkd" >&2
  exit 1
fi
echo "$URI"
echo ""
qrencode -t ANSIUTF8 -m 2 "$URI"
SCRIPT
chmod +x /usr/local/bin/waymark-qr

systemctl daemon-reload
systemctl enable --now waymarkd
echo "Waymark installed! Display the one-time setup QR code with:"
echo "  waymark-qr"
