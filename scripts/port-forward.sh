#!/usr/bin/env bash
# Uruchamia port-forwarding do Grafany, Prometheusa, Alertmanagera, Loki i Alloy.
# Zatrzymanie przez Ctrl+C zamyka wszystkie procesy w tle.
set -euo pipefail

GREEN=$'\033[32m'; YELLOW=$'\033[33m'; CYAN=$'\033[36m'; RESET=$'\033[0m'

# Nazwa|Namespace|Target|Porty|URL
FORWARDS=(
    "Grafana|monitoring|svc/kube-prometheus-stack-grafana|3000:80|http://localhost:3000  (admin / admin)"
    "Prometheus|monitoring|svc/kube-prometheus-stack-prometheus|9090:9090|http://localhost:9090"
    "Alertmanager|monitoring|svc/kube-prometheus-stack-alertmanager|9093:9093|http://localhost:9093"
    "Loki|monitoring|svc/loki|3100:3100|http://localhost:3100/ready"
    "Alloy|monitoring|svc/alloy|12345:12345|http://localhost:12345"
)

PIDS=()

cleanup() {
    trap - EXIT INT TERM
    echo
    echo "${CYAN}Zatrzymywanie port-forward...${RESET}"
    for pid in "${PIDS[@]:-}"; do
        [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
    done
    wait 2>/dev/null || true
}
trap cleanup EXIT INT TERM

for entry in "${FORWARDS[@]}"; do
    IFS='|' read -r name ns target ports url <<<"$entry"
    kubectl -n "$ns" port-forward "$target" "$ports" >/dev/null 2>&1 &
    PIDS+=("$!")
    printf "${GREEN}%-14s -> %s${RESET}\n" "$name" "$url"
done

echo
echo "${YELLOW}Port-forward aktywny. Nacisnij Ctrl+C, aby zatrzymac...${RESET}"

declare -A WARNED=()
while true; do
    sleep 2
    for pid in "${PIDS[@]}"; do
        if ! kill -0 "$pid" 2>/dev/null && [[ -z "${WARNED[$pid]:-}" ]]; then
            echo "UWAGA: proces port-forward PID $pid zakonczyl sie nieoczekiwanie." >&2
            WARNED[$pid]=1
        fi
    done
done
