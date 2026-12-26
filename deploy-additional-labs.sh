#!/usr/bin/env bash
set -Eeuo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-cilium-lab}"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

expect_http() {
  local namespace="$1"
  local pod="$2"
  local url="$3"
  local expected="$4"
  local actual

  actual="$(kubectl exec -n "$namespace" "$pod" -- curl -4 -sS \
    --connect-timeout 3 --max-time 10 -o /dev/null -w '%{http_code}' "$url")" \
    || die "${namespace}/${pod} could not reach ${url}."
  [[ "$actual" == "$expected" ]] \
    || die "Expected HTTP ${expected} from ${namespace}/${pod}; received ${actual}."
  printf '%s/%s -> %s: HTTP %s\n' "$namespace" "$pod" "$url" "$actual"
}

expect_timeout() {
  local namespace="$1"
  local pod="$2"
  local url="$3"
  local output
  local status

  if output="$(kubectl exec -n "$namespace" "$pod" -- curl -4 -sS \
    --connect-timeout 2 --max-time 5 -o /dev/null "$url" 2>&1)"; then
    die "${namespace}/${pod} unexpectedly reached ${url}."
  else
    status="$?"
  fi

  [[ "$status" -eq 28 ]] || {
    printf '%s\n' "$output" >&2
    die "Expected curl timeout (28) for ${namespace}/${pod} -> ${url}; got ${status}."
  }
  printf '%s/%s -> %s: denied (curl timeout 28)\n' "$namespace" "$pod" "$url"
}

expect_landing() {
  local actual

  actual="$(kubectl exec tiefighter -n default -- curl -4 -sS \
    --connect-timeout 3 --max-time 10 -X POST -o /dev/null -w '%{http_code}' \
    http://deathstar.default.svc.cluster.local/v1/request-landing)" \
    || die "The TIE fighter could not reach the Death Star landing endpoint."
  [[ "$actual" == "200" ]] \
    || die "Expected HTTP 200 from the Death Star landing endpoint; received ${actual}."
  printf 'default/tiefighter -> Death Star landing endpoint: HTTP %s\n' "$actual"
}

expect_dns_denied() {
  local output
  local status

  if output="$(kubectl exec -n lab-fqdn fqdn-client -- curl -4 -sS \
    --connect-timeout 2 --max-time 5 -o /dev/null http://example.org/ 2>&1)"; then
    die "example.org unexpectedly resolved and connected."
  else
    status="$?"
  fi

  [[ "$status" -eq 28 && "$output" == *"Resolving timed out"* ]] || {
    printf '%s\n' "$output" >&2
    die "Expected the DNS policy to deny example.org resolution; got exit ${status}."
  }
  printf 'example.org: DNS denied as expected (curl exit 28).\n'
}

[[ -x "$(command -v k3d || true)" ]] || die "Install k3d before running this script."
command -v kubectl >/dev/null 2>&1 || die "Install kubectl before running this script."
command -v cilium >/dev/null 2>&1 || die "Install cilium-cli before running this script."

k3d cluster list | awk -v name="$CLUSTER_NAME" \
  '$1 == name { found = 1 } END { exit !found }' \
  || die "k3d cluster ${CLUSTER_NAME} does not exist; run provision-cilium-lab.sh first."

export KUBECONFIG="$(k3d kubeconfig write "$CLUSTER_NAME")"
EXPECTED_CONTEXT="k3d-${CLUSTER_NAME}"
ACTUAL_CONTEXT="$(kubectl config current-context)"
[[ "$ACTUAL_CONTEXT" == "$EXPECTED_CONTEXT" ]] \
  || die "Expected context ${EXPECTED_CONTEXT}; got ${ACTUAL_CONTEXT}."
kubectl get deployment deathstar -n default >/dev/null 2>&1 \
  || die "The Star Wars demo is missing; run provision-cilium-lab.sh first."

printf 'Checking Cilium and preparing the follow-on labs...\n'
cilium status --wait
if kubectl get namespace lab-fqdn >/dev/null 2>&1; then
  kubectl delete pod fqdn-client -n lab-fqdn --ignore-not-found=true --wait=true
fi
kubectl apply -f "${SCRIPT_DIR}/additional-labs-workloads.yaml"
kubectl rollout status deployment/web -n lab-default-deny --timeout=180s
kubectl rollout status deployment/web -n lab-netpol --timeout=180s
kubectl wait --for=condition=Ready pod/trusted-client pod/untrusted-client \
  -n lab-default-deny --timeout=180s
kubectl wait --for=condition=Ready pod/trusted-client pod/untrusted-client \
  -n lab-netpol --timeout=180s
kubectl wait --for=condition=Ready pod/fqdn-client -n lab-fqdn --timeout=180s

printf '\nLab 1: Cilium least-privilege ingress policy\n'
kubectl apply -f "${SCRIPT_DIR}/lab-default-deny-policy.yaml"
expect_http lab-default-deny trusted-client \
  http://web.lab-default-deny.svc.cluster.local/ 200
expect_timeout lab-default-deny untrusted-client \
  http://web.lab-default-deny.svc.cluster.local/

printf '\nLab 2: standard Kubernetes NetworkPolicy\n'
kubectl delete ciliumnetworkpolicy allow-trusted-root-only -n lab-netpol \
  --ignore-not-found=true
kubectl delete networkpolicy allow-trusted-web -n lab-netpol \
  --ignore-not-found=true
kubectl apply -f "${SCRIPT_DIR}/lab-netpol-standard.yaml"
expect_http lab-netpol trusted-client \
  http://web.lab-netpol.svc.cluster.local/ 200
expect_timeout lab-netpol untrusted-client \
  http://web.lab-netpol.svc.cluster.local/

printf '\nLab 3: Cilium HTTP L7 policy\n'
kubectl delete networkpolicy allow-trusted-web -n lab-netpol \
  --ignore-not-found=true
kubectl apply -f "${SCRIPT_DIR}/lab-netpol-l7.yaml"
expect_http lab-netpol trusted-client \
  http://web.lab-netpol.svc.cluster.local/ 200
expect_http lab-netpol trusted-client \
  http://web.lab-netpol.svc.cluster.local/private 403
expect_timeout lab-netpol untrusted-client \
  http://web.lab-netpol.svc.cluster.local/

printf '\nLab 4: DNS-aware FQDN egress policy\n'
kubectl apply -f "${SCRIPT_DIR}/lab-fqdn-egress.yaml"
kubectl get ciliumnetworkpolicy allow-example-com-egress -n lab-fqdn \
  -o jsonpath='{.status.conditions[?(@.type=="Valid")].status}' \
  | grep -qx True || die "Cilium reports the FQDN policy as invalid."
expect_http lab-fqdn fqdn-client http://example.com/ 200
expect_dns_denied

printf '\nLab 5: Cilium eBPF Service load-balancer map\n'
kubectl scale deployment/deathstar -n default --replicas=3
kubectl rollout status deployment/deathstar -n default --timeout=180s
SERVICE_IP="$(kubectl get service deathstar -n default -o jsonpath='{.spec.clusterIP}')"
backend_count=0
for attempt in $(seq 1 15); do
  backend_count="$(kubectl -n kube-system exec ds/cilium -- cilium-dbg service list \
    | awk -v frontend="${SERVICE_IP}:80/TCP" '
      $2 == frontend { active = 1; if ($0 ~ /=>/) count++; next }
      active && /^[[:space:]]+[0-9]+ => / { count++; next }
      active && NF { active = 0 }
      END { print count + 0 }
    ')"
  [[ "$backend_count" -eq 3 ]] && break
  sleep 2
done
[[ "$backend_count" -eq 3 ]] \
  || die "Expected 3 Death Star backends in Cilium's Service map; found ${backend_count}."
kubectl get service deathstar -n default -o wide
kubectl get endpointslices -n default \
  -l kubernetes.io/service-name=deathstar -o wide
kubectl -n kube-system exec ds/cilium -- cilium-dbg service list \
  | grep -A 3 "${SERVICE_IP}:80/TCP"
kubectl -n kube-system exec ds/cilium -- cilium-dbg bpf lb list \
  | grep "${SERVICE_IP}:80/TCP"
for request in $(seq 1 3); do
  expect_landing
done

printf '\nFollow-on labs are deployed and checks passed.\n'
printf 'Hubble UI: http://localhost:12000 (start cilium hubble ui --open-browser=false if needed)\n'
printf 'Observe the lab flows: hubble observe -P --last 50 --namespace lab-fqdn\n'
printf 'The lab workloads and policies are intentionally left running.\n'
