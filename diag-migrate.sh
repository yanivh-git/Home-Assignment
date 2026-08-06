#!/usr/bin/env bash
# =============================================================================
# Diagnose why the DB migration step is failing.
# Runs the migration manually as a standalone pod so we see the REAL error,
# and dumps the cluster state (jobs, pods, events, DB service).
#
# Run from anywhere:   bash diag-migrate.sh
# =============================================================================
set -uo pipefail

kind export kubeconfig --name demo >/dev/null 2>&1 || true

echo "===== JOBS ====="
kubectl get jobs -o wide 2>&1 || true

echo
echo "===== PODS ====="
kubectl get pods -o wide 2>&1 || true

echo
echo "===== RECENT EVENTS (last 30) ====="
kubectl get events --sort-by=.lastTimestamp 2>&1 | tail -30 || true

echo
echo "===== POSTGRES SERVICE + ENDPOINTS ====="
kubectl get svc pg-postgresql -o wide 2>&1 || true
kubectl get endpoints pg-postgresql 2>&1 || true

echo
echo "===== MANUAL MIGRATION TEST (this captures the real error) ====="
kubectl delete pod migrate-test --ignore-not-found >/dev/null 2>&1 || true

SECRET="$(openssl rand -base64 48)"
DB_URL="ecto://postgres:postgres@pg-postgresql:5432/demo_prod"

kubectl run migrate-test \
  --restart=Never \
  --image=phoenix-liveview:0.1.0 \
  --image-pull-policy=Never \
  --env="DATABASE_URL=$DB_URL" \
  --env="SECRET_KEY_BASE=$SECRET" \
  --env="DATABASE_SSL=" \
  --env="POOL_SIZE=2" \
  --command -- /app/bin/migrate 2>&1 || true

echo "(waiting up to ~90s for it to finish...)"
for i in $(seq 1 30); do
  phase="$(kubectl get pod migrate-test -o jsonpath='{.status.phase}' 2>/dev/null || true)"
  if [ "$phase" = "Succeeded" ] || [ "$phase" = "Failed" ]; then
    break
  fi
  sleep 3
done

echo
echo "===== migrate-test STATUS ====="
kubectl get pod migrate-test -o wide 2>&1 || true

echo
echo "===== migrate-test LOGS  <<< THIS IS THE REAL ERROR >>> ====="
kubectl logs migrate-test 2>&1 || true

echo
echo "===== migrate-test DESCRIBE (tail) ====="
kubectl describe pod migrate-test 2>&1 | tail -25 || true

echo
kubectl delete pod migrate-test --ignore-not-found >/dev/null 2>&1 || true
echo "done."
