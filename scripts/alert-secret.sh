#!/usr/bin/env bash
# Creates the Alertmanager SMTP Secret from a Gmail app password kept only in Cloud Shell
# (~/.secrets/gmail-app-password, chmod 600). Never stored in Git. Safe to rerun.
set -euo pipefail
F=~/.secrets/gmail-app-password
if [ ! -s "$F" ]; then
  mkdir -p ~/.secrets && chmod 700 ~/.secrets
  read -rsp "Gmail app password (16 characters, input hidden): " P; echo
  printf '%s' "${P// /}" > "$F" && chmod 600 "$F"
fi
kubectl create namespace observability --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n observability create secret generic alertmanager-smtp --from-file=password="$F" \
  --dry-run=client -o yaml | kubectl apply -f -
echo "Secret observability/alertmanager-smtp is ready."
