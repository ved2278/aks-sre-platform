#!/usr/bin/env bash
# Live check of supply-chain enforcement (gitops/manifests/kyverno-policies/require-signed-images.yaml).
# Asks the API server to admit test pods with --dry-run=server: Kyverno runs, nothing is created.
#   1. the rag-api image Argo CD deployed (signed by CI)            -> must be ADMITTED
#   2. ghcr.io/ved2278/rag-api:unsigned-test, by digest (no signature) -> must be DENIED
#   3. our image by tag instead of digest                            -> must be DENIED
#   4. a third-party image (podinfo), not matched by the policy      -> must be ADMITTED
# Needs an llm session (llm-platform-k8s/scripts/session-up.sh) and the unsigned-test image
# (llm-platform-k8s Actions: "unsigned-test-image", run once).
set -euo pipefail
NS=llm
PASS=0; FAIL=0
ok()  { echo "PASS  $1"; PASS=$((PASS + 1)); }
bad() { echo "FAIL  $1"; FAIL=$((FAIL + 1)); }

pod() {  # pod <name> <image>: a pod that satisfies every other policy, so only the signature decides
  cat <<YAML
apiVersion: v1
kind: Pod
metadata: { name: $1, namespace: $NS }
spec:
  securityContext: { runAsNonRoot: true, runAsUser: 65534 }
  containers:
    - name: c
      image: "$2"
      resources: { requests: { cpu: 10m, memory: 16Mi } }
      securityContext: { allowPrivilegeEscalation: false }
YAML
}
try() {  # try <name> <image>: prints the API server's answer, returns 0 if admitted
  pod "$1" "$2" | kubectl create --dry-run=server -f - 2>&1
}
ghcr_digest() {  # ghcr_digest <repo> <tag>
  local token
  token=$(curl -s "https://ghcr.io/token?scope=repository:$1:pull&service=ghcr.io" | jq -r .token)
  curl -sI -H "Authorization: Bearer $token" \
    -H 'Accept: application/vnd.oci.image.index.v1+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.v2+json,application/vnd.docker.distribution.manifest.list.v2+json' \
    "https://ghcr.io/v2/$1/manifests/$2" | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}' | tr -d '\r'
}

kubectl get imagevalidatingpolicy require-signed-images >/dev/null 2>&1 \
  && ok "policy require-signed-images is installed" || bad "policy require-signed-images missing (kyverno-policies app synced?)"

IMG=$(kubectl -n $NS get deploy rag-api -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || true)
READY=$(kubectl -n $NS get deploy rag-api -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)
if [ -n "$IMG" ] && [ "${READY:-0}" -ge 1 ]; then ok "rag-api is running with the policy on: $IMG"
else bad "rag-api not running (image '${IMG:-?}', ready ${READY:-0})"; fi

if [ -n "$IMG" ]; then
  OUT=$(try signed-check "$IMG") && ok "signed image admitted" || bad "signed image refused: $(tail -1 <<<"$OUT")"
fi

UD=$(ghcr_digest ved2278/rag-api unsigned-test || true)
if [ -z "$UD" ]; then
  bad "ghcr.io/ved2278/rag-api:unsigned-test not found: run the 'unsigned-test-image' workflow in llm-platform-k8s first"
else
  OUT=$(try unsigned-check "ghcr.io/ved2278/rag-api@$UD") && bad "UNSIGNED image was admitted" \
    || { grep -q "must be signed" <<<"$OUT" && ok "unsigned image denied: $(grep -o 'must be signed[^"]*' <<<"$OUT" | head -1)" \
         || bad "unsigned image refused for another reason: $(tail -1 <<<"$OUT")"; }
fi

OUT=$(try tag-check "ghcr.io/ved2278/rag-api:latest") && bad "image by tag was admitted" \
  || { grep -q "digest" <<<"$OUT" && ok "our image by tag denied (digest required)" || bad "tag refused for another reason: $(tail -1 <<<"$OUT")"; }

THIRD=$(kubectl -n demo get rollout podinfo -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || true)
[ -n "$THIRD" ] || THIRD=$(kubectl -n demo get deploy podinfo -o jsonpath='{.spec.template.spec.containers[0].image}')
OUT=$(try third-party-check "$THIRD") && ok "third-party image admitted (not ours, pinned in Git): $THIRD" || bad "third-party image refused: $(tail -1 <<<"$OUT")"

echo "== $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
