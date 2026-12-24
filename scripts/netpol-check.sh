#!/usr/bin/env bash
# Verifies the NetworkPolicies on a running cluster: allowed paths work, everything else is blocked.
# Usage: scripts/netpol-check.sh      (needs the llm pool for the llm checks)
set -uo pipefail
pass=0; fail=0
probe() {  # $1 description, $2 expect ok|blocked, $3 namespace, $4 url
  local n="np-$RANDOM"   # probe pods comply with the Kyverno policies enforced in demo and llm
  out=$(kubectl -n "$3" run "$n" --rm -i --restart=Never --quiet --image=curlimages/curl:8.11.1 \
        --labels="$5" --override-type=strategic \
        --overrides="{\"spec\":{\"securityContext\":{\"runAsNonRoot\":true,\"runAsUser\":100},\"containers\":[{\"name\":\"$n\",\"resources\":{\"requests\":{\"cpu\":\"10m\",\"memory\":\"16Mi\"}}}]}}" \
        --command -- curl -s -o /dev/null -m 5 -w "%{http_code}\n" "$4" 2>/dev/null | grep -oE '^[0-9]{3}$' | tail -1)
  # kubectl run -i can print the pod output twice (attach + logs), so keep only the last status code
  if [ "$2" = ok ]; then [[ "$out" =~ ^[1-5][0-9][0-9]$ ]] && r=PASS || r=FAIL
  else [[ -z "$out" || "$out" == 000 ]] && r=PASS || r=FAIL; fi
  [ $r = PASS ] && pass=$((pass+1)) || fail=$((fail+1))
  printf '%-4s %-58s (got %s)\n' "$r" "$1" "${out:-timeout}"
}
probe "loadgen-labelled pod -> podinfo:9898 (allowed)"         ok      demo podinfo.demo:9898/healthz      app=loadgen
probe "unlabelled pod in demo -> podinfo:9898 (blocked)"       blocked demo podinfo.demo:9898/healthz      app=intruder
probe "pod in default -> podinfo:9898 (blocked)"               blocked default podinfo.demo:9898/healthz   app=intruder
if kubectl get ns llm >/dev/null 2>&1; then
probe "pod in default -> qdrant:6333 (blocked)"                blocked default qdrant.llm:6333/readyz      app=intruder
probe "pod in default -> llama:8080 (blocked)"                 blocked default llama.llm:8080/health       app=intruder
probe "pod in llm -> qdrant:6333 without rag-api label (blocked)" blocked llm qdrant.llm:6333/readyz       app=intruder
fi
probe "pod in default -> Prometheus:9090 (blocked)"             blocked default kps-kube-prometheus-stack-prometheus.observability:9090/-/ready app=intruder
probe "pod in default -> Grafana:80 (blocked)"                  blocked default kps-grafana.observability:80/api/health app=intruder
probe "pod in default -> Argo CD server:80 (blocked)"           blocked default argocd-server.argocd:80/healthz app=intruder
# Allowed: the API server proxy path (konnectivity) that alert-timeline.sh and the runbook use.
for t in prometheus-kps-kube-prometheus-stack-prometheus-0:9090/proxy/-/ready alertmanager-kps-kube-prometheus-stack-alertmanager-0:9093/proxy/-/ready; do
  if kubectl get --raw "/api/v1/namespaces/observability/pods/$t" >/dev/null 2>&1; then r=PASS; pass=$((pass+1)); else r=FAIL; fail=$((fail+1)); fi
  printf '%-4s %-58s\n' "$r" "API server proxy -> ${t%%-kps*} (allowed)"
done
echo "== $pass passed, $fail failed"; [ $fail -eq 0 ]
