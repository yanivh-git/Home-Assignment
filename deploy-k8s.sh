#!/usr/bin/env bash
# =============================================================================
# Deploy the Phoenix LiveView app to a LOCAL kind Kubernetes cluster.
#
# Run it from the repo root (the folder with mix.exs / Dockerfile):
#     bash deploy-k8s.sh
#
# It is safe to run more than once - it cleans up the previous release first.
# =============================================================================
set -euo pipefail

cd "$(cd "$(dirname "$0")" && pwd)"

echo "==> 1/6  Point kubectl at the kind cluster"
kind export kubeconfig --name demo
kubectl get nodes

echo
echo "==> 2/6  Load the app image into the cluster"
kind load docker-image phoenix-liveview:0.1.0 --name demo

echo
echo "==> 3/6  Remove any previous release (safe to ignore a 'not found')"
helm uninstall rel 2>/dev/null || true

echo
echo "==> 4/6  Ensure PostgreSQL is running inside the cluster"
kubectl get deploy pg >/dev/null 2>&1 || kubectl create deployment pg --image=postgres:16
kubectl set env deployment/pg POSTGRES_USER=postgres POSTGRES_PASSWORD=postgres POSTGRES_DB=demo_prod
kubectl get svc pg-postgresql >/dev/null 2>&1 || kubectl expose deployment pg --port=5432 --name=pg-postgresql
kubectl rollout status deployment/pg

echo
echo "==> 5/6  Install the Helm chart (production chart, laptop-friendly overrides)"
SECRET="$(openssl rand -base64 48)"
DB_URL="ecto://postgres:postgres@pg-postgresql:5432/demo_prod"

helm upgrade --install rel deploy/helm/phoenix-liveview \
  --set image.repository=phoenix-liveview \
  --set image.tag=0.1.0 \
  --set image.pullPolicy=Never \
  --set replicaCount=2 \
  --set autoscaling.enabled=false \
  --set podDisruptionBudget.enabled=false \
  --set topologySpread.enabled=false \
  --set podAntiAffinity.enabled=false \
  --set config.DATABASE_SSL="" \
  --set config.PHX_HOST=localhost \
  --set config.extraEnv.CHECK_ORIGIN="false" \
  --set secret.create=true \
  --set secret.data.DATABASE_URL="$DB_URL" \
  --set-string secret.data.SECRET_KEY_BASE="$SECRET" \
  --timeout 8m

echo
echo "==> 6/6  Wait for the app to roll out, then show pods"
kubectl rollout status deploy/rel-phoenix-liveview
kubectl get pods

echo
echo "============================================================"
echo "Deployed. To open the app, run this (leave it running):"
echo
echo "    kubectl port-forward --address 0.0.0.0 svc/rel-phoenix-liveview 8080:80"
echo
echo "Then browse to  http://localhost:8080  (in the VM)"
echo "or             http://<vm-ip>:8080     (from your Mac)"
echo "============================================================"
