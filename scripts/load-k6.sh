#!/usr/bin/env bash
# Uruchamia scenariusze obciazenia i testowe (k6, stress-ng, status, stop, logs).
# Nie modyfikuje load/k6-script.js ani demo.sh.
#
# Uzycie:
#   ./load-k6.sh <cpu|memory|errors5xx|stress-ng|stop|status|logs> [opcje]
#
# Opcje:
#   --rate N          liczba req/s (domyslnie zalezy od scenariusza)
#   --duration D      czas trwania, np. 3m (domyslnie 3m)
#   --mem-mb N        MB na zadanie dla errors5xx (domyslnie 120)
#   --mem-seconds N   sekundy utrzymania pamieci dla errors5xx (domyslnie 20)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$REPO_ROOT"
NS="demo"

GREEN=$'\033[32m'; YELLOW=$'\033[33m'; RESET=$'\033[0m'

usage() {
    sed -n '2,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit 1
}

[[ $# -ge 1 ]] || usage
ACTION="$1"; shift

RATE=0
DURATION="3m"
MEM_MB=120
MEM_SECONDS=20

while [[ $# -gt 0 ]]; do
    case "$1" in
        --rate)         RATE="$2"; shift 2 ;;
        --duration)     DURATION="$2"; shift 2 ;;
        --mem-mb)       MEM_MB="$2"; shift 2 ;;
        --mem-seconds)  MEM_SECONDS="$2"; shift 2 ;;
        -h|--help)      usage ;;
        *) echo "Nieznana opcja: $1" >&2; usage ;;
    esac
done

start_k6_job() {
    local job_name="$1" scenario="$2" req_rate="$3" run_duration="$4" mb="$5" seconds="$6"

    kubectl -n "$NS" create configmap k6-script --from-file=load/k6-script.js \
        --dry-run=client -o yaml | kubectl apply -f - >/dev/null

    kubectl -n "$NS" delete job "$job_name" --ignore-not-found >/dev/null

    kubectl apply -f - <<YAML
apiVersion: batch/v1
kind: Job
metadata:
  name: ${job_name}
  namespace: ${NS}
  labels:
    app: k6
spec:
  backoffLimit: 0
  ttlSecondsAfterFinished: 3600
  template:
    metadata:
      labels:
        app: k6
    spec:
      restartPolicy: Never
      containers:
        - name: k6
          image: grafana/k6:0.54.0
          args: ["run", "--quiet", "/scripts/k6-script.js"]
          env:
            - name: SCENARIO
              value: "${scenario}"
            - name: RATE
              value: "${req_rate}"
            - name: DURATION
              value: "${run_duration}"
            - name: MEM_MB
              value: "${mb}"
            - name: MEM_SECONDS
              value: "${seconds}"
          volumeMounts:
            - name: script
              mountPath: /scripts
      volumes:
        - name: script
          configMap:
            name: k6-script
YAML
    echo "${GREEN}Uruchomiono Job '${job_name}' (scenario=${scenario}, rate=${req_rate} req/s, narastanie 1m + ${run_duration}).${RESET}"
}

# Zwraca RATE jesli > 0, w przeciwnym razie wartosc domyslna
rate_or() { if (( RATE > 0 )); then echo "$RATE"; else echo "$1"; fi; }

case "$ACTION" in
    cpu)
        start_k6_job "k6-cpu" "cpu" "$(rate_or 20)" "$DURATION" 20 15
        ;;
    memory)
        start_k6_job "k6-memory" "memory" "$(rate_or 3)" "$DURATION" 25 15
        ;;
    errors5xx)
        # Przekracza MAX_HELD_MB=300 na podzie, wywolujac HTTP 503 oraz wysoka pamiec -> HPA + DemoAppHigh5xxErrorRate
        start_k6_job "k6-errors5xx" "memory" "$(rate_or 8)" "$DURATION" "$MEM_MB" "$MEM_SECONDS"
        ;;
    stress-ng)
        kubectl -n "$NS" delete job stress-ng-cpu --ignore-not-found >/dev/null
        kubectl apply -f monitoring/load-tests/stress-ng-job.yaml
        echo "${GREEN}Uruchomiono Job 'stress-ng-cpu' w namespace '${NS}'.${RESET}"
        ;;
    stop)
        kubectl -n "$NS" delete job -l app=k6 --ignore-not-found
        kubectl -n "$NS" delete job stress-ng-cpu --ignore-not-found
        echo "${YELLOW}Usunieto wszystkie Joby obciazeniowe w namespace '${NS}'.${RESET}"
        ;;
    status)
        kubectl -n "$NS" get hpa demo-app
        echo
        kubectl -n "$NS" get pods -o wide
        echo
        kubectl -n "$NS" top pods 2>/dev/null || true
        ;;
    logs)
        pod="$(kubectl -n "$NS" get pods -l app=k6 --sort-by=.metadata.creationTimestamp -o name | tail -n 1)"
        if [[ -z "$pod" ]]; then
            echo "Brak podow k6 w namespace '${NS}'." >&2
            exit 1
        fi
        kubectl -n "$NS" logs "$pod"
        ;;
    *)
        echo "Nieznana akcja: $ACTION" >&2
        usage
        ;;
esac
