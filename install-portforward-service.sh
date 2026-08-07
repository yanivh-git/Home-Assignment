#!/usr/bin/env bash
# =============================================================================
# Make the Phoenix LiveView app permanently reachable on the VM's port 80.
#
# It installs a small systemd service that runs:
#     kubectl port-forward --address 0.0.0.0 svc/rel-phoenix-liveview 80:80
# ...and keeps it running: it starts on boot, and if it ever drops (pod
# replaced, cluster still coming up after a reboot) systemd restarts it in a
# few seconds. No more manual foreground command, no sudo password each time.
#
# It binds the privileged port 80 WITHOUT running as root by granting just the
# one capability needed (CAP_NET_BIND_SERVICE). It runs as YOUR user so it uses
# your normal kube config.
#
# Run once:   sudo bash install-portforward-service.sh
# Uninstall:  sudo systemctl disable --now phoenix-forward
#             sudo rm /etc/systemd/system/phoenix-forward.service
# =============================================================================
set -euo pipefail

# --- figure out who "you" are and where your tools/config live ---------------
TARGET_USER="${SUDO_USER:-$USER}"
if [ "$TARGET_USER" = "root" ]; then
  echo "Please run with: sudo bash install-portforward-service.sh   (as your normal user)"
  exit 1
fi

USER_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
KUBECONF="$USER_HOME/.kube/config"

# kubectl path (resolve as the target user so we get their PATH)
KCTL="$(sudo -u "$TARGET_USER" bash -lc 'command -v kubectl' 2>/dev/null || true)"
[ -z "$KCTL" ] && KCTL="/usr/local/bin/kubectl"

echo "==> user:       $TARGET_USER"
echo "==> kube config: $KUBECONF"
echo "==> kubectl:    $KCTL"

if [ ! -f "$KUBECONF" ]; then
  echo "WARNING: $KUBECONF not found. Make sure the kind cluster/kube config exists for $TARGET_USER."
fi

# --- write the systemd unit --------------------------------------------------
UNIT=/etc/systemd/system/phoenix-forward.service
echo "==> writing $UNIT"
cat > "$UNIT" <<EOF
[Unit]
Description=Phoenix LiveView port-forward (K8s service -> host :80)
After=network-online.target docker.service
Wants=network-online.target

[Service]
User=$TARGET_USER
Environment=KUBECONFIG=$KUBECONF
# Bind privileged port 80 without full root:
AmbientCapabilities=CAP_NET_BIND_SERVICE
ExecStart=$KCTL port-forward --address 0.0.0.0 svc/rel-phoenix-liveview 80:80
# Keep it alive: retries while the cluster is still coming up after a reboot,
# and reconnects if the pod it was serving gets replaced.
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

# --- enable + start ----------------------------------------------------------
echo "==> enabling + starting the service"
systemctl daemon-reload
systemctl enable --now phoenix-forward

sleep 2
echo
echo "==> status:"
systemctl --no-pager --full status phoenix-forward | head -n 12 || true

echo
echo "==> local check inside the VM:"
curl -I http://localhost:80 2>&1 | head -n 1 || true

echo
echo "============================================================"
echo "Done. The app now serves on the VM's port 80 permanently."
echo "It starts on boot and restarts itself if it ever drops."
echo
echo "From your Mac (with the Fusion NAT rule 8080 = <vm-ip>:80):"
echo "    http://localhost:8080"
echo
echo "Handy commands:"
echo "    sudo systemctl status phoenix-forward     # is it running?"
echo "    sudo journalctl -u phoenix-forward -f     # live logs"
echo "    sudo systemctl restart phoenix-forward    # kick it"
echo "    sudo systemctl stop phoenix-forward       # stop (e.g. for the pod-pinned failover demo)"
echo "============================================================"

