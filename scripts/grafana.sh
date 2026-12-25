#!/usr/bin/env bash
# Usage: scripts/grafana.sh <your-public-ip>    (find it at https://ifconfig.me on your Mac)
#        scripts/grafana.sh off                 (remove the public address)
# Gives Grafana a temporary public IP that only <your-public-ip> can reach. Plain HTTP:
# demo use only. Argo CD does not manage this Service; down.sh removes it with the cluster.
set -euo pipefail
if [ "${1:-}" = "off" ]; then kubectl -n observability delete svc grafana-temp --ignore-not-found; exit 0; fi
MYIP="${1:?give your public IP, e.g. scripts/grafana.sh 49.36.12.34}"
[[ "$MYIP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Not an IPv4 address: $MYIP"; exit 1; }
cat <<YAML | kubectl apply -f -
apiVersion: v1
kind: Service
metadata:
  name: grafana-temp
  namespace: observability
spec:
  type: LoadBalancer
  externalTrafficPolicy: Local   # keeps your IP as the source, so the Grafana NetworkPolicy matches it
  loadBalancerSourceRanges: ["${MYIP}/32"]
  selector:
    app.kubernetes.io/name: grafana
    app.kubernetes.io/instance: kps
  ports:
    - port: 80
      targetPort: 3000
YAML
echo "Waiting for the public IP..."
for _ in $(seq 1 30); do
  IP=$(kubectl -n observability get svc grafana-temp -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)
  [ -n "$IP" ] && break; sleep 5
done
echo "Grafana: http://${IP:-<still pending, rerun in a minute>}   user: admin"
echo "Password: kubectl -n observability get secret kps-grafana -o jsonpath='{.data.admin-password}' | base64 -d; echo"
