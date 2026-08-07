#!/usr/bin/env bash
# =============================================================================
# Clean teardown of the Phoenix LiveView APP so you can re-run deploy-app.sh
# from a known-good state.
#
# What it removes:
#   - the permanent port-forward systemd service (frees port 80), if installed
#   - any stray manual kubectl port-forward processes
#   - the Helm release "rel" (all the app's pods/deployment/service/secret)
#   - leftover migration jobs and one-off migrate pods
#
# What it INTENTIONALLY KEEPS:
#   - PostgreSQL (the "pg" deployment + pg-postgresql service)
#   - the kind cluster itself
#   ...because deploy-app.sh expects the database to already exist; it does NOT
#   recreate Postgres. Leaving it means your data + applied migrations survive,
#   and deploy-app.sh will just reconnect. (Migrations are idempotent anyway.)
#
# Run from anywhere:   bash teardown-k8s.sh
# Safe to run repeatedly.
#
# If you ALSO want a totally fresh database or a fresh cluster, see the two
# commented commands printed at the very end.
# =============================================================================
set -uo pipefail

kind export kubeconfig --name demo >/dev/null 2>&1 || true

echo "==> 1/5  Stop the permanent port-forward service (frees port 80), if present"
if systemctl list-unit-files 2>/dev/null | grep -q '^phoenix-forward\.service'; then
  sudo systemctl stop phoenix-forward 2>/dev/null || true
  echo "    stopped phoenix-forward (left it enabled; it will come back on boot / when you start it)"
else
  echo "    (phoenix-forward service not installed - skipping)"
fi

echo
echo "==> 2/5  Kill any stray manual 'kubectl port-forward' for this app"
pkill -f "port-forward.*rel-phoenix-liveview" 2>/dev/null && echo "    killed a stray port-forward" || echo "    none running"

echo
echo "==> 3/5  Uninstall the Helm release 'rel'"
helm uninstall rel 2>/dev/null && echo "    release removed" || echo "    (no release 'rel' - already gone)"

echo
echo "==> 4/5  Remove leftover migration jobs and one-off migrate pods"
kubectl delete job  -l app.kubernetes.io/instance=rel --ignore-not-found 2>/dev/null || true
kubectl delete job  rel-phoenix-liveview-migrate-1     --ignore-not-found 2>/dev/null || true
kubectl delete pod  migrate-once migrate-test          --ignore-not-found 2>/dev/null || true

echo
echo "==> 5/5  Wait for the app pods to disappear, then show what's left"
kubectl wait --for=delete pod -l app.kubernetes.io/instance=rel --timeout=90s 2>/dev/null || true
echo
echo "--- remaining pods (you should see ONLY the pg-... pod) ---"
kubectl get pods -o wide 2>&1 || true

echo
echo "============================================================"
echo "Teardown complete. Postgres is still running, so you can now:"
echo
echo "    bash deploy-app.sh"
echo
echo "Optional deeper cleanups (only if you WANT a fresh start):"
echo "  # wipe the database too (then run deploy-k8s.sh, NOT deploy-app.sh,"
echo "  # because that one recreates Postgres):"
echo "  #   kubectl delete deploy pg ; kubectl delete svc pg-postgresql"
echo
echo "  # nuke the entire kind cluster and start from scratch:"
echo "  #   kind delete cluster --name demo"
echo "============================================================"

