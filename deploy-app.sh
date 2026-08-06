#!/usr/bin/env bash
# =============================================================================
# Bring the Phoenix LiveView app up on the local kind cluster - reliably.
#
# We run the DB migration OURSELVES (it's proven to work), then install the
# Helm chart with the built-in migration HOOK turned off, so there is no
# flaky pre-install step to time out. The app then just boots against the
# already-migrated database.
#
# ALSO: the container runs with a read-only root filesystem, so the Elixir
# release cannot write its default temp dir (/app/tmp). We point RELEASE_TMP and
# TMPDIR at the writable /tmp volume via the chart's extraEnv.
#
# AND: the default 512Mi memory limit was too low for the BEAM's boot spike, so
# the pods were OOMKilled (exit 137). We raise the limit to 1Gi and run a single
# replica so it fits comfortably in the VM's RAM.
#
# Run from the repo root:   bash deploy-app.sh
# Safe to run repeatedly.
# =============================================================================
set -uo pipefail

cd "$(cd "$(dirname "$0")" && pwd)"
kind export kubeconfig --name demo >/dev/null 2>&1 || true

DB_URL="ecto://postgres:postgres@pg-postgresql:5432/demo_prod"

echo "==> (info) exit code/reason of the currently-crashing app pods, if any:"
kubectl get pods -l app.kubernetes.io/instance=rel \
  -o jsonpath='{range .items[*]}{.metadata.name}{"  exitCode="}{.status.containerStatuses[0].lastState.terminated.exitCode}{"  reason="}{.status.containerStatuses[0].lastState.terminated.reason}{"\n"}{end}' 2>/dev/null || true
echo

echo "==> 1/5  Make sure the app image is in the cluster"
kind load docker-image phoenix-liveview:0.1.0 --name demo

echo
echo "==> 2/5  Run the DB migration ourselves (safe to repeat; Ecto skips applied ones)"
kubectl delete pod migrate-once --ignore-not-found >/dev/null 2>&1 || true
kubectl run migrate-once --restart=Never \
  --image=phoenix-liveview:0.1.0 --image-pull-policy=Never \
  --env="DATABASE_URL=$DB_URL" \
  --env="SECRET_KEY_BASE=$(openssl rand -base64 48)" \
  --env="DATABASE_SSL=" \
  --env="POOL_SIZE=2" \
  --command -- /app/bin/migrate
kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/migrate-once --timeout=150s || true
echo "--- migration output ---"
kubectl logs migrate-once 2>&1 || true
kubectl delete pod migrate-once --ignore-not-found >/dev/null 2>&1 || true

echo
echo "==> 3/5  Remove any previous release"
helm uninstall rel 2>/dev/null || true

echo
echo "==> 4/5  Install the chart (migration hook OFF - we already migrated above)"
helm upgrade --install rel deploy/helm/phoenix-liveview \
  --set image.repository=phoenix-liveview \
  --set image.tag=0.1.0 \
  --set image.pullPolicy=Never \
  --set migrations.enabled=false \
  --set replicaCount=1 \
  --set resources.requests.memory=512Mi \
  --set resources.limits.memory=2Gi \
  --set autoscaling.enabled=false \
  --set podDisruptionBudget.enabled=false \
  --set topologySpread.enabled=false \
  --set podAntiAffinity.enabled=false \
  --set config.DATABASE_SSL="" \
  --set config.PHX_HOST=localhost \
  --set config.extraEnv.CHECK_ORIGIN="false" \
  --set config.extraEnv.RELEASE_TMP="/tmp" \
  --set config.extraEnv.TMPDIR="/tmp" \
  --set secret.create=true \
  --set-string secret.data.DATABASE_URL="$DB_URL" \
  --set-string secret.data.SECRET_KEY_BASE="$(openssl rand -base64 48)" \
  --timeout 5m

echo
echo "==> 5/5  Wait for the app to roll out, then show pods"
kubectl rollout status deploy/rel-phoenix-liveview --timeout=180s || true
echo
kubectl get pods -o wide

echo
echo "===== if it is NOT Running, this is the diagnosis ====="
echo "--- exit code / reason ---"
kubectl get pods -l app.kubernetes.io/instance=rel \
  -o jsonpath='{range .items[*]}{.metadata.name}{"  exit="}{.status.containerStatuses[0].lastState.terminated.exitCode}{"  reason="}{.status.containerStatuses[0].lastState.terminated.reason}{"\n"}{end}' 2>/dev/null || true
echo
echo "--- effective env (confirm RELEASE_TMP + memory) ---"
kubectl get pod -l app.kubernetes.io/instance=rel -o jsonpath='{.items[0].spec.containers[0].resources}{"\n"}' 2>/dev/null || true
kubectl get pod -l app.kubernetes.io/instance=rel -o jsonpath='{range .items[0].spec.containers[0].env[*]}{.name}={.value}{"\n"}{end}' 2>/dev/null || true
echo
echo "--- application log (current) ---"
kubectl logs -l app.kubernetes.io/instance=rel --tail=80 2>&1 || true
echo "--- application log (previous crash) ---"
kubectl logs -l app.kubernetes.io/instance=rel --tail=80 --previous 2>&1 || true

echo
echo "============================================================"
echo "If the rel-phoenix-liveview-... pods show 1/1 Running, open the app:"
echo
echo "    kubectl port-forward --address 0.0.0.0 svc/rel-phoenix-liveview 8080:80"
echo
echo "then browse to  http://localhost:8080"
echo "============================================================"
