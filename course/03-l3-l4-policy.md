# 03 — Lab 1: identity-based L3/L4 policy

## Goal

Observe how an endpoint identity policy lets the TIE fighter reach Death
Star while denying the X-wing.

## Before policy: establish the baseline

Select the lab cluster:

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
kubectl get pods -n default -o wide
kubectl get service deathstar -n default -o wide
```

Both clients can request a landing before policy:

```sh
kubectl exec -n default tiefighter -- \
  curl -sS --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing

kubectl exec -n default xwing -- \
  curl -sS --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing
```

### Expected output

Both requests return `Ship landed`. This is the baseline: the two callers
can reach the Service before the policy restricts ingress.

## Apply the L3/L4 identity policy

The base provisioning script already applies the policy. Inspect it:

```sh
kubectl get ciliumnetworkpolicy -n default
kubectl describe ciliumnetworkpolicy rule1 -n default
kubectl get ciliumnetworkpolicy rule1 -n default \
  -o jsonpath='{.status.conditions[*].type}{"="}{.status.conditions[*].status}{"\n"}'
```

For a manual recreation only if `rule1` is absent:

```sh
kubectl apply -f \
  https://raw.githubusercontent.com/cilium/cilium/1.20.6/examples/minikube/sw_l3_l4_policy.yaml
```

The policy selects Death Star and permits traffic from the Empire identity.
Inspect actual labels instead of assuming:

```sh
kubectl get pods -n default --show-labels
kubectl -n kube-system exec ds/cilium -- cilium-dbg endpoint list
```

## Generate allowed and denied traffic

```sh
# Allowed from the Empire; expect "Ship landed".
kubectl exec -n default tiefighter -- \
  curl -sS --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing

# Denied from the Alliance; expected curl exit 28 (timeout).
kubectl exec -n default xwing -- \
  curl -sS --connect-timeout 2 --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing
```

## Inspect Hubble

```sh
hubble observe -P --since 2m --namespace default --verdict DROPPED
```

Expect a dropped ingress flow from `xwing` to a Death Star backend.
In Hubble UI, choose `default`, select Visual, and keep Any verdict to
compare allowed and denied edges.

## Why it works

Cilium evaluates the source endpoint identity and destination endpoint
against the policy. The X-wing is not allowed to open this connection, so
the L3/L4 connection is dropped. No HTTP response is necessary; curl
reports a timeout. Hubble records the datapath verdict.

## Troubleshooting

- **Both clients succeed:** confirm `rule1` exists in namespace `default`,
  is valid, and selects the current Death Star labels.
- **Both callers time out:** check whether Death Star is Ready, the CNP is
  valid, and the TIE fighter has the expected Empire labels.
- **No Hubble event:** generate a new request, use `--since 2m`, and check
  `hubble status -P`.
- **Unexpected context:** run `kubectl config current-context` and reset
  `KUBECONFIG` to the lab cluster.

Next: [04 — L7 and Kubernetes policy](04-l7-and-kubernetes-policy.md).
