# 07 — Hubble flow investigation and troubleshooting

## Goal

Use flow evidence to answer: which workload initiated traffic, which
destination it reached, what protocol/port was involved, and whether
Cilium forwarded or dropped it?

## Start Hubble UI

In a dedicated terminal:

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
cilium hubble ui --open-browser=false
```

Keep this command running. Open <http://localhost:12000>, select a
namespace, and choose Visual or the flow table. A namespace selection is
required; the welcome page with no selected namespace does not show a
service map.

To check Relay independently:

```sh
hubble status -P
```

## CLI flow filters

Generate fresh events before running these commands:

```sh
# Last events in the Star Wars namespace.
hubble observe -P --since 2m --namespace default

# L3/L4 drops.
hubble observe -P --since 2m --namespace default --verdict DROPPED

# HTTP requests and responses.
hubble observe -P --since 2m --namespace default --type l7

# FQDN DNS and egress events.
hubble observe -P --since 2m --namespace lab-fqdn

# Filter by a workload.
hubble observe -P --since 2m --from-pod default/xwing
```

`-P` asks the CLI to port-forward to Hubble Relay automatically. Do not
run multiple `-P` commands concurrently against the default local port;
run them sequentially or choose a different port if your Hubble version
supports it.

## Guided investigation

### Observe one allowed flow

```sh
kubectl exec -n default tiefighter -- \
  curl -sS --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing
hubble observe -P --since 2m --namespace default
```

Find a forwarded flow from `tiefighter` to `deathstar`.

### Observe an L3/L4 denial

```sh
kubectl exec -n default xwing -- \
  curl -sS --connect-timeout 2 --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing
hubble observe -P --since 2m --namespace default --verdict DROPPED
```

Find the dropped `xwing` to Death Star flow.

### Observe an L7 response

```sh
kubectl exec -n default tiefighter -- \
  curl -sS -o /dev/null -w 'HTTP %{http_code}\n' -X PUT \
  http://deathstar.default.svc.cluster.local/v1/exhaust-port
hubble observe -P --since 2m --namespace default --type l7
```

Expect HTTP 403.

## Troubleshooting decision tree

### `kubectl` says connection refused

```sh
k3d cluster list
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
kubectl config current-context
kubectl get nodes
```

If the node is stopped or absent, start OrbStack's Docker runtime and
inspect the k3d cluster before changing it.

### UI tab loads forever or port 12000 times out

Check the UI pod/service and the local forward:

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
kubectl get pods,service -n kube-system -l k8s-app=hubble-ui
curl -I --max-time 5 http://localhost:12000/
```

If the pod is healthy but the local request hangs, the local forward may
be stale. Stop the terminal running `cilium hubble ui` with Ctrl-C, start
it again in a dedicated terminal, then retry. Do not kill unrelated
processes or change the Kubernetes Service.

### UI says Idle or graph has no map

1. Select a namespace from the top-left selector.
2. Generate traffic in that namespace.
3. Keep Any verdict selected to display both allowed and denied traffic.
4. Set a recent time window or refresh after generating the traffic.
5. Check `hubble status -P` and the UI pod logs.

### A request result differs from expected

1. Confirm `kubectl config current-context` is `k3d-cilium-lab`.
2. Confirm pod readiness and labels.
3. Check `kubectl get ciliumnetworkpolicy,networkpolicy -A`.
4. Check CNP validity with `kubectl describe`.
5. Generate one new request and inspect the corresponding Hubble flow.
6. Check Cilium and Hubble health:

   ```sh
   cilium status --wait
   hubble status -P
   kubectl -n kube-system logs ds/cilium --tail=100
   ```

## Flow interpretation cautions

- A timeout is not automatically a Cilium policy drop; Hubble's verdict
  tells you whether policy was the cause.
- `DROPPED` is not synonymous with HTTP 403. A proxy can return an HTTP
  denial response while the flow's packet-level events include proxy
  redirection and response events.
- An empty graph is not proof of no traffic. Check namespace, time range,
  Relay and whether the test request was generated after the view opened.
