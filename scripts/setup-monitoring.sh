#!/usr/bin/env bash
# Wdraza pelny stos monitoringu (kube-prometheus-stack, Loki, Grafana Alloy,
# ServiceMonitor, PrometheusRule, dashboardy Grafany) w klastrze k3d 'demo'.
#
# Uzycie:
#   ./setup-monitoring.sh [--cluster-name NAZWA] [--skip-app-build]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$REPO_ROOT"

CLUSTER_NAME="demo"
SKIP_APP_BUILD=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --cluster-name)    CLUSTER_NAME="$2"; shift 2 ;;
        --skip-app-build)  SKIP_APP_BUILD=true; shift ;;
        -h|--help)
            sed -n '2,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *) echo "Nieznana opcja: $1" >&2; exit 1 ;;
    esac
done

CYAN=$'\033[36m'; GREEN=$'\033[32m'; RESET=$'\033[0m'

for tool in docker kubectl helm k3d; do
    command -v "$tool" >/dev/null 2>&1 || { echo "Brak wymaganego narzedzia w PATH: $tool" >&2; exit 1; }
done

echo "${CYAN}==> [1/6] Sprawdzanie klastra k3d '${CLUSTER_NAME}'...${RESET}"
if ! k3d cluster list --no-headers 2>/dev/null | awk '{print $1}' | grep -qx "$CLUSTER_NAME"; then
    echo "Tworze wielowezlowy klaster k3d '${CLUSTER_NAME}' (1 server + 2 agents)..."
    k3d cluster create "$CLUSTER_NAME" --agents 2 -p "8080:80@loadbalancer" --wait
else
    echo "Klaster '${CLUSTER_NAME}' juz istnieje."
fi

echo "${CYAN}==> [2/6] Oczekiwanie na metrics-server i wdrozenie aplikacji demo-app...${RESET}"
kubectl -n kube-system rollout status deploy/metrics-server --timeout=180s

if [[ "$SKIP_APP_BUILD" != true ]]; then
    docker build -t demo-app:1.0 app
    k3d image import demo-app:1.0 -c "$CLUSTER_NAME"
fi
kubectl apply -k k8s
kubectl -n demo rollout status deploy/demo-app --timeout=180s

echo "${CYAN}==> [3/6] Dodawanie i aktualizacja repozytoriow Helm...${RESET}"
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update >/dev/null
helm repo add grafana https://grafana.github.io/helm-charts --force-update >/dev/null
helm repo update

echo "${CYAN}==> [4/6] Instalacja stosu w namespace 'monitoring'...${RESET}"
kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -

echo " -> Instalacja/aktualizacja kube-prometheus-stack..."
helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack \
    --namespace monitoring \
    --version 94.2.0 \
    -f monitoring/values/kube-prometheus-stack-values.yaml \
    --wait --timeout 10m

echo " -> Instalacja/aktualizacja Loki..."
helm upgrade --install loki grafana/loki \
    --namespace monitoring \
    --version 7.7.0 \
    -f monitoring/values/loki-values.yaml \
    --wait --timeout 10m

echo " -> Instalacja/aktualizacja Grafana Alloy..."
helm upgrade --install alloy grafana/alloy \
    --namespace monitoring \
    --version 1.16.0 \
    -f monitoring/values/alloy-values.yaml \
    --wait --timeout 5m

echo "${CYAN}==> [5/6] Wdrazanie ServiceMonitor, PrometheusRule i dashboardow Grafany...${RESET}"
kubectl apply -f monitoring/manifests/servicemonitor-demo-app.yaml
kubectl apply -f monitoring/manifests/prometheusrule-demo-app.yaml
kubectl apply -k monitoring/dashboards

echo "${CYAN}==> [6/6] Status koncowy...${RESET}"
kubectl get nodes -o wide
kubectl -n monitoring get pods -o wide
kubectl -n demo get pods,svc,hpa,servicemonitor -o wide

echo
echo "${GREEN}Gotowe! Uruchom ./scripts/port-forward.sh aby otworzyc panele:${RESET}"
echo "  Grafana:      http://localhost:3000  (admin / admin)"
echo "  Prometheus:   http://localhost:9090"
echo "  Alertmanager: http://localhost:9093"
echo "  Demo App:     http://localhost:8080"
