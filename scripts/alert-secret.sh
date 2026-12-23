#!/usr/bin/env bash
# Creates the Alertmanager Discord webhook Secret from a URL kept only in Cloud Shell
# (~/.secrets/discord-webhook-url, chmod 600). Never stored in Git. Safe to rerun.
set -euo pipefail
F=~/.secrets/discord-webhook-url
if [ ! -s "$F" ]; then
  mkdir -p ~/.secrets && chmod 700 ~/.secrets
  read -rsp "Discord webhook URL (input hidden): " U; echo
  printf '%s' "$U" > "$F" && chmod 600 "$F"; unset U
fi
case "$(cat "$F")" in
  https://discord.com/api/webhooks/*|https://discordapp.com/api/webhooks/*) ;;
  *) echo "That does not look like a Discord webhook URL. Delete $F and run again."; exit 1 ;;
esac
kubectl create namespace observability --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n observability create secret generic alertmanager-discord --from-file=url="$F" \
  --dry-run=client -o yaml | kubectl apply -f -
echo "Secret observability/alertmanager-discord is ready."
