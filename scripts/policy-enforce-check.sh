#!/usr/bin/env bash
# Proves Kyverno enforcement with server-side dry runs (nothing is created):
#   a non-compliant pod is REFUSED in demo, llm, observability, argocd and sre-agent and not checked in default,
#   a compliant pod is ACCEPTED in demo.
set -uo pipefail
pass=0; fail=0
GOOD='{"spec":{"securityContext":{"runAsNonRoot":true,"runAsUser":100},"containers":[{"name":"kv-test","resources":{"requests":{"cpu":"10m","memory":"16Mi"}}}]}}'
try() {  # $1 description, $2 expect refused|accepted, $3 namespace, $4 good|bad
  local extra=(); [ "$4" = good ] && extra=(--override-type=strategic --overrides="$GOOD")
  out=$(kubectl -n "$3" run kv-test --image=nginx:1.27 --restart=Never --dry-run=server "${extra[@]}" 2>&1)
  if grep -qiE "denied|blocked due to" <<<"$out"; then got=refused; else got=accepted; fi
  [ "$got" = "$2" ] && { r=PASS; pass=$((pass+1)); } || { r=FAIL; fail=$((fail+1)); }
  printf '%-4s %-55s (%s)\n' "$r" "$1" "$got"
  [ "$r" = FAIL ] && sed 's/^/     /' <<<"$out" | head -5
}
try "root pod without requests in demo"     refused  demo    bad
try "root pod without requests in llm"      refused  llm     bad
try "root pod without requests in observability" refused observability bad
try "root pod without requests in argocd"   refused  argocd  bad
try "root pod without requests in sre-agent" refused sre-agent bad
try "same pod in default (not managed)"     accepted default bad
try "compliant pod in demo"                 accepted demo    good
echo "== $pass passed, $fail failed"; [ $fail -eq 0 ]
