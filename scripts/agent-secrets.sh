#!/usr/bin/env bash
# Creates the sre-agent's secrets in namespace sre-agent. Values never touch Git or the terminal:
#   sre-agent-discord  <- ~/.secrets/discord-webhook-url (the same webhook Alertmanager uses)
#   sre-agent-llm      <- Secret litellm-master-key in namespace llm (Project 2; needs an llm session)
#   sre-agent-github   <- ~/.secrets/github-agent-token (optional; without it the agent only diagnoses)
# The GitHub token should be a fine-grained token for ved2278/aks-sre-platform only, with
# Contents: Read and write and Pull requests: Read and write, and an expiry date.
set -euo pipefail
NS=sre-agent
kubectl create namespace $NS --dry-run=client -o yaml | kubectl apply -f - >/dev/null
TMP=$(mktemp -d); chmod 700 "$TMP"; trap 'rm -rf "$TMP"' EXIT

put() {  # put <secret> <key> <file>
  kubectl -n $NS create secret generic "$1" --from-file="$2=$3" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  echo "  $1: set"
}

echo "sre-agent secrets:"
if [ -s ~/.secrets/discord-webhook-url ]; then put sre-agent-discord url ~/.secrets/discord-webhook-url
else echo "  sre-agent-discord: ~/.secrets/discord-webhook-url missing (run scripts/alert-secret.sh first)"; fi

if kubectl -n llm get secret litellm-master-key >/dev/null 2>&1; then
  kubectl -n llm get secret litellm-master-key -o jsonpath='{.data.key}' | base64 -d > "$TMP/key"
  put sre-agent-llm key "$TMP/key"
else echo "  sre-agent-llm: no litellm-master-key in namespace llm (start an llm session: llm-platform-k8s/scripts/session-up.sh)"; fi

if [ -s ~/.secrets/github-agent-token ]; then put sre-agent-github token ~/.secrets/github-agent-token
else echo "  sre-agent-github: ~/.secrets/github-agent-token missing: the agent will diagnose but not open PRs"; fi

kubectl -n $NS rollout restart deploy/sre-agent >/dev/null 2>&1 && kubectl -n $NS rollout status deploy/sre-agent --timeout=120s >/dev/null && echo "sre-agent restarted with the secrets" || echo "(deployment not there yet: Argo CD creates it; secrets are read on each alert)"
