#!/usr/bin/env bash
# Proves the "workloads" Argo CD project is enforced, without deploying anything:
#   1. the three workload apps use it and are Synced,
#   2. a probe Application in that project aimed at kube-system is rejected by Argo CD.
# The probe has no sync policy, so Argo CD never applies it; it is deleted at the end.
set -euo pipefail
PASS=0; FAIL=0
ok()  { echo "PASS  $*"; PASS=$((PASS+1)); }
bad() { echo "FAIL  $*"; FAIL=$((FAIL+1)); }

kubectl -n argocd get appproject workloads -o name >/dev/null 2>&1 && ok "AppProject workloads exists" || bad "AppProject workloads missing"
for app in podinfo traffic llm-platform; do
  read -r proj sync <<<"$(kubectl -n argocd get application "$app" -o jsonpath='{.spec.project} {.status.sync.status}' 2>/dev/null || echo "- -")"
  [ "$proj" = workloads ] && [ "$sync" = Synced ] && ok "$app: project=$proj, $sync" || bad "$app: project=$proj, sync=$sync"
done

cleanup() { kubectl -n argocd delete application appproject-probe --ignore-not-found >/dev/null 2>&1 || true; }
trap cleanup EXIT
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata: { name: appproject-probe, namespace: argocd }
spec:
  project: workloads
  source: { repoURL: https://github.com/ved2278/aks-sre-platform.git, targetRevision: main, path: gitops/manifests/traffic }
  destination: { server: https://kubernetes.default.svc, namespace: kube-system }
YAML
MSG=""
for _ in $(seq 1 20); do
  MSG=$(kubectl -n argocd get application appproject-probe -o jsonpath='{range .status.conditions[*]}{.type}: {.message} {end}' 2>/dev/null || true)
  [ -n "$MSG" ] && break; sleep 3
done
# Argo CD words this as "...is not permitted in project" or "...do not match any of the allowed destinations".
if grep -q "InvalidSpecError" <<<"$MSG" && grep -qiE "not permitted|allowed destinations" <<<"$MSG"; then ok "probe to kube-system rejected: ${MSG:0:120}"; else bad "probe to kube-system NOT rejected (conditions: ${MSG:-none})"; fi

echo "== $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
