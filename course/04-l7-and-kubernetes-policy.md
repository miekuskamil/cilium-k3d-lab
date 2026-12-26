# 04 — Labs 2–4: HTTP L7 and Kubernetes policy

## Lab 2 — HTTP-aware L7 policy

### Goal

Allow a particular HTTP request from an otherwise trusted caller, and
observe Envoy's L7 denial for a different method/path.

### Inspect and apply

The base provisioner applies the upstream L7 version of `rule1`. Check
that it is valid:

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
kubectl describe ciliumnetworkpolicy rule1 -n default
```

If absent, apply the version pinned to this lab:

```sh
kubectl apply -f \
  https://raw.githubusercontent.com/cilium/cilium/1.20.6/examples/minikube/sw_l3_l4_l7_policy.yaml
```

### Generate traffic

```sh
# Allowed HTTP method/path; expect "Ship landed".
kubectl exec -n default tiefighter -- \
  curl -sS --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing

# Denied HTTP method/path; expect HTTP 403 and "Access denied".
kubectl exec -n default tiefighter -- \
  curl -i --max-time 5 -X PUT \
  http://deathstar.default.svc.cluster.local/v1/exhaust-port
```

### Expected output

The POST succeeds. The PUT returns HTTP 403 with `Access denied`. The
X-wing remains denied at L3/L4.

Inspect HTTP events:

```sh
hubble observe -P --since 2m --namespace default --type l7
```

Expect the landing request as HTTP 200 and the exhaust-port request as
HTTP 403. L7 policy requires proxy processing; Envoy parses HTTP and
enforces the method/path rule.

## Lab 3 — least privilege with Cilium policy

### Goal

Allow only a labeled trusted client to reach the `web` service in
`lab-default-deny`.

### Deploy or restore the exercise

```sh
kubectl apply -f ./additional-labs-workloads.yaml
kubectl rollout status deployment/web -n lab-default-deny --timeout=180s
kubectl apply -f ./lab-default-deny-policy.yaml
kubectl get ciliumnetworkpolicy allow-trusted-web -n lab-default-deny
```

### Generate and compare requests

```sh
# Expect HTTP 200.
kubectl exec -n lab-default-deny trusted-client -- \
  curl -sS -o /dev/null -w 'HTTP %{http_code}\n' \
  http://web.lab-default-deny.svc.cluster.local/

# Expect timeout (curl exit 28).
kubectl exec -n lab-default-deny untrusted-client -- \
  curl -sS --connect-timeout 2 --max-time 5 \
  http://web.lab-default-deny.svc.cluster.local/
```

Expected: trusted HTTP 200; untrusted timeout/exit 28. Hubble:

```sh
hubble observe -P --since 2m --namespace lab-default-deny
```

This policy is an allow rule for a selected endpoint; unallowed ingress
to the policy-selected endpoint is denied. Cilium policy status should
show `Valid=True`.

## Lab 4 — standard NetworkPolicy versus Cilium L7 policy

### Standard NetworkPolicy phase

```sh
kubectl apply -f ./lab-netpol-standard.yaml
kubectl get networkpolicy -n lab-netpol
```

Run trusted and untrusted root requests:

```sh
kubectl exec -n lab-netpol trusted-client -- \
  curl -sS -o /dev/null -w 'trusted HTTP %{http_code}\n' \
  http://web.lab-netpol.svc.cluster.local/

kubectl exec -n lab-netpol untrusted-client -- \
  curl -sS --connect-timeout 2 --max-time 5 \
  http://web.lab-netpol.svc.cluster.local/
```

Expected: trusted 200; untrusted timeout. A standard NetworkPolicy
expresses peer and port constraints, not HTTP paths.

### Cilium L7 phase

Replace the standard policy with the Cilium HTTP policy:

```sh
kubectl delete networkpolicy allow-trusted-web -n lab-netpol \
  --ignore-not-found=true
kubectl apply -f ./lab-netpol-l7.yaml
kubectl get ciliumnetworkpolicy allow-trusted-root-only -n lab-netpol
```

Test the root path, a private path, and the untrusted caller:

```sh
# Expect HTTP 200.
kubectl exec -n lab-netpol trusted-client -- \
  curl -sS -o /dev/null -w 'root HTTP %{http_code}\n' \
  http://web.lab-netpol.svc.cluster.local/

# Expect HTTP 403.
kubectl exec -n lab-netpol trusted-client -- \
  curl -sS -o /dev/null -w 'private HTTP %{http_code}\n' \
  http://web.lab-netpol.svc.cluster.local/private

# Expect timeout / exit 28.
kubectl exec -n lab-netpol untrusted-client -- \
  curl -sS --connect-timeout 2 --max-time 5 \
  http://web.lab-netpol.svc.cluster.local/
```

Expected results: `200`, `403`, timeout. Inspect L7:

```sh
hubble observe -P --since 2m --namespace lab-netpol --type l7
```

## Troubleshooting

- **404 instead of 403:** the HTTP request may have reached nginx without
  the expected CNP; inspect policy validity and Cilium Envoy readiness.
- **Trusted call denied:** compare client and server labels with policy
  selectors; labels are exact key/value matches.
- **Untrusted call succeeds:** check for another allow policy or an
  unintended selector. Policies combine; inspect all policies in the
  namespace.
- **Only L3/L4 fields in Hubble:** check whether the L7 policy is applied
  and the request was generated after application.
