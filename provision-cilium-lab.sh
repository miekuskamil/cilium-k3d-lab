#!/usr/bin/env bash
set -Eeuo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-cilium-lab}"
K3S_IMAGE="${K3S_IMAGE:-rancher/k3s:v1.35.5-k3s1}"
CILIUM_VERSION="${CILIUM_VERSION:-1.20.6}"
APP_BASE="https://raw.githubusercontent.com/cilium/cilium/${CILIUM_VERSION}/examples/minikube"
LANDING_URL="http://deathstar.default.svc.cluster.local/v1/request-landing"
EXHAUST_URL="http://deathstar.default.svc.cluster.local/v1/exhaust-port"

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

ensure_tool() {
  local binary="$1"
  local formula="$2"

  if command -v "$binary" >/dev/null 2>&1; then
    return
  fi

  command -v brew >/dev/null 2>&1 || die "Homebrew is required to install ${binary}."
  printf 'Installing %s with Homebrew...\n' "$formula"
  brew install "$formula"
  command -v "$binary" >/dev/null 2>&1 || die "Homebrew installed ${formula}, but ${binary} is not on PATH."
}

expect_landing() {
  local caller="$1"
  local response

  response="$(kubectl exec "$caller" -- curl -fsS --max-time 10 -X POST "$LANDING_URL")" \
    || die "${caller} could not reach the landing endpoint."
  [[ "$response" == *"Ship landed"* ]] \
    || die "Unexpected landing response from ${caller}: ${response}"
  printf '%s: %s\n' "$caller", "$response"
}

expect_xwing_denied() {
  local output
  local status

  if output="$(kubectl exec xwing -- curl -sS --connect-timeout 2 --max-time 5 -X POST "$LANDING_URL" 2>&1)"; then
    die "X-wing unexpectedly reached Death Star: ${output}"
  else
    status="$?"
  fi

  if [[ "$status" -ne 28 ]]; then
    printf '%s\n' "$output" >&2
    die "Expected the X-wing request to time out with curl exit 28; got ${status}."
  fi

  printf 'X-wing denied as expected (curl exit %s).\n' "$status"
}

command -v brew >/dev/null 2>&1 || die "Install Homebrew first: https://brew.sh/"
ensure_tool docker docker
ensure_tool kubectl kubectl
ensure_tool k3d k3d
ensure_tool cilium cilium-cli
ensure_tool hubble hubble

docker info --format '{{.ServerVersion}}' >/dev/null 2>&1 \
  || die "Docker is unavailable. Start OrbStack and enable its Docker runtime."

if k3d cluster list | awk -v name="$CLUSTER_NAME" '$1 == name { found = 1 } END { exit !found }'; then
  die "A k3d cluster named ${CLUSTER_NAME} already exists. Inspect it; this script will not overwrite or delete it."
fi

printf 'Creating isolated k3d cluster %s...\n' "$CLUSTER_NAME"
k3d cluster create "$CLUSTER_NAME" \
  --servers 1 \
  --agents 0 \
  --image "$K3S_IMAGE" \
  --k3s-arg '--flannel-backend=none@server:0' \
  --k3s-arg '--disable-network-policy@server:0' \
  --kubeconfig-update-default=false \
  --kubeconfig-switch-context=false \
  --timeout 5m

LAB_KUBECONFIG="$(k3d kubeconfig write "$CLUSTER_NAME")"
[[ -f "$LAB_KUBECONFIG" ]] || die "k3d did not create the lab kubeconfig."
export KUBECONFIG="$LAB_KUBECONFIG"

EXPECTED_CONTEXT="k3d-${CLUSTER_NAME}"
ACTUAL_CONTEXT="$(kubectl config current-context)"
[[ "$ACTUAL_CONTEXT" == "$EXPECTED_CONTEXT" ]] \
  || die "Expected context ${EXPECTED_CONTEXT}, got ${ACTUAL_CONTEXT}."

NODE_IP="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')"
[[ -n "$NODE_IP" ]] || die "Could not determine the k3d node's internal IP."

# Keep Cilium's Helm state separate from unrelated repositories in the user's Helm cache.
HELM_TEMP="$(mktemp -d "${TMPDIR:-/tmp}/cilium-lab-helm.XXXXXX")"
trap 'rm -rf "$HELM_TEMP"' EXIT
mkdir -p "$HELM_TEMP/config" "$HELM_TEMP/cache" "$HELM_TEMP/data"
export HELM_CONFIG_HOME="$HELM_TEMP/config"
export HELM_CACHE_HOME="$HELM_TEMP/cache"
export HELM_DATA_HOME="$HELM_TEMP/data"

printf 'Installing Cilium %s on node API endpoint %s:6443...\n' "$CILIUM_VERSION" "$NODE_IP"
cilium install \
  --version "$CILIUM_VERSION" \
  --set ipam.operator.clusterPoolIPv4PodCIDRList=10.42.0.0/16 \
  --set "k8sServiceHost=${NODE_IP}" \
  --set k8sServicePort=6443 \
  --wait \
  --wait-duration 10m
cilium status --wait --wait-duration 5m

printf 'Enabling Hubble Relay and UI...\n'
cilium hubble enable --ui
cilium status --wait --wait-duration 5m
kubectl rollout status deployment/hubble-ui -n kube-system --timeout=180s

printf 'Deploying the upstream Star Wars demo...\n'
kubectl apply -f "${APP_BASE}/http-sw-app.yaml"
kubectl rollout status deployment/deathstar --timeout=180s
kubectl wait --for=condition=Ready pod/tiefighter pod/xwing --timeout=180s

printf '\nBaseline: both callers should be allowed.\n'
expect_landing tiefighter
expect_landing xwing

printf '\nApplying L3/L4 identity policy...\n'
kubectl apply -f "${APP_BASE}/sw_l3_l4_policy.yaml"
expect_landing tiefighter
expect_xwing_denied
printf '\nHubble dropped-flow evidence:\n'
hubble observe -P --last 30 --verdict DROPPED --namespace default

printf '\nApplying HTTP-aware L7 policy...\n'
kubectl apply -f "${APP_BASE}/sw_l3_l4_l7_policy.yaml"
expect_landing tiefighter

PUT_RESPONSE="$(kubectl exec tiefighter -- curl -sS --max-time 5 -X PUT "$EXHAUST_URL")" \
  || die "The HTTP policy test request failed unexpectedly."
[[ "$PUT_RESPONSE" == *"Access denied"* ]] \
  || die "Expected HTTP policy response 'Access denied'; got: ${PUT_RESPONSE}"
printf 'TIE fighter PUT denied as expected: %s\n' "$PUT_RESPONSE"
expect_xwing_denied

printf '\nCilium service and BPF load-balancer maps:\n'
kubectl -n kube-system exec ds/cilium -- cilium-dbg service list
kubectl -n kube-system exec ds/cilium -- cilium-dbg bpf lb list | sed -n '1,15p'

printf '\nHubble L7 evidence:\n'
hubble observe -P --last 50 --type l7 --namespace default
hubble status -P

printf '\nCilium lab is ready.\n'
printf 'Cluster context: %s\n' "$EXPECTED_CONTEXT"
printf 'Hubble UI components are installed. In a second terminal, run:\n'
printf '  export KUBECONFIG="$(k3d kubeconfig write %s)"\n' "$CLUSTER_NAME"
printf '  cilium hubble ui --open-browser=false\n'
printf 'Then open http://localhost:12000 and leave the port-forward command running.\n'
printf 'To inspect the lab from this shell, KUBECONFIG is %s\n' "$LAB_KUBECONFIG"
printf 'To delete only this disposable cluster later: k3d cluster delete %s\n' "$CLUSTER_NAME"
