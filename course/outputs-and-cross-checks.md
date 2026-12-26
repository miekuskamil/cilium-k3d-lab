# Outputs and cross-checks

This section records the expected output for each test and a second
independent way to verify it. HTTP responses alone are not enough to
identify why a request was denied; combine client output with Kubernetes,
Cilium, or Hubble evidence.

## 1. Base cluster

### Command

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
kubectl config current-context
kubectl get nodes
cilium status --wait
hubble status -P
```

### Expected output

- Context: `k3d-cilium-lab`.
- Node: `Ready`.
- Cilium reports healthy, including its node agent and Operator.
- Hubble reports a connected node.

### Cross-check

```sh
kubectl get pods -n kube-system -o wide
kubectl get ciliumnetworkpolicy -A
```

The Cilium, Envoy, Operator, Hubble Relay/UI pods should be ready and
`rule1` should report valid.

## 2. Star Wars identity policy

### Commands

```sh
kubectl exec -n default tiefighter -- \
  curl -sS -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing

kubectl exec -n default xwing -- \
  curl -sS --connect-timeout 2 --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing
```

### Expected output

- TIE fighter: `Ship landed`.
- X-wing: connection timed out; curl exit code `28`.

### Cross-check

```sh
hubble observe -P --since 2m --namespace default --verdict DROPPED
kubectl describe ciliumnetworkpolicy rule1 -n default
```

Hubble should show an X-wing ingress denial; policy selects Death Star and
allows the intended Empire identity.

## 3. HTTP L7

### Commands and output

```sh
kubectl exec -n default tiefighter -- \
  curl -sS -o /dev/null -w 'POST HTTP %{http_code}\n' -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing

kubectl exec -n default tiefighter -- \
  curl -sS -o /dev/null -w 'PUT HTTP %{http_code}\n' -X PUT \
  http://deathstar.default.svc.cluster.local/v1/exhaust-port
```

Expected:

```text
POST HTTP 200
PUT HTTP 403
```

### Cross-check

```sh
hubble observe -P --since 2m --namespace default --type l7
```

Hubble should report the HTTP method/path and response codes. The 403 is
an HTTP-level denial returned by Envoy, not the same outcome as a
connection timeout.

## 4. Least-privilege ingress

### Commands and output

```sh
kubectl exec -n lab-default-deny trusted-client -- \
  curl -sS -o /dev/null -w 'trusted HTTP %{http_code}\n' \
  http://web.lab-default-deny.svc.cluster.local/

kubectl exec -n lab-default-deny untrusted-client -- \
  curl -sS --connect-timeout 2 --max-time 5 \
  http://web.lab-default-deny.svc.cluster.local/
```

Expected: `trusted HTTP 200`; untrusted request times out with exit 28.

### Cross-check

```sh
kubectl get ciliumnetworkpolicy allow-trusted-web -n lab-default-deny
hubble observe -P --since 2m --namespace lab-default-deny
```

The policy should be valid and Hubble should show the untrusted ingress
drop.

## 5. Standard NetworkPolicy versus Cilium HTTP policy

The supplemental script runs the standard policy first, then replaces it
with the Cilium L7 policy. Under standard NetworkPolicy, the trusted
client's root request is HTTP 200 and the untrusted request is denied.
Under Cilium L7 policy:

```text
trusted GET /          -> HTTP 200
trusted GET /private   -> HTTP 403
untrusted GET /        -> timeout / curl exit 28
```

### Cross-check

```sh
kubectl get networkpolicy,ciliumnetworkpolicy -n lab-netpol
hubble observe -P --since 2m --namespace lab-netpol --type l7
```

At the end, the standard NetworkPolicy should be absent and
`allow-trusted-root-only` should be valid.

## 6. DNS/FQDN egress

### Commands and expected output

```sh
kubectl exec -n lab-fqdn fqdn-client -- \
  curl -4 -sS -o /dev/null -w 'example.com HTTP %{http_code}\n' \
  http://example.com/

kubectl exec -n lab-fqdn fqdn-client -- \
  curl -4 -sS --connect-timeout 2 --max-time 5 http://example.org/
```

Expected:

```text
example.com HTTP 200
example.org DNS resolution timeout / curl exit 28
```

### Cross-check

```sh
hubble observe -P --since 2m --namespace lab-fqdn
CILIUM_POD="$(kubectl get pods -n kube-system -l k8s-app=cilium \
  -o jsonpath='{.items[0].metadata.name}')"
kubectl exec -n kube-system "$CILIUM_POD" -- cilium-dbg fqdn cache list
kubectl describe ciliumnetworkpolicy allow-example-com-egress -n lab-fqdn
```

Expect forwarded DNS query/answer and allowed TCP/80 for `example.com`,
then a dropped DNS request for `example.org`. FQDN cache IPs/TTLs change.

## 7. Service and BPF map

### Command

```sh
kubectl get service deathstar -n default -o wide
kubectl get endpointslices -n default \
  -l kubernetes.io/service-name=deathstar -o wide
kubectl -n kube-system exec ds/cilium -- cilium-dbg service list
kubectl -n kube-system exec ds/cilium -- cilium-dbg bpf lb list
```

### Expected output

At the verified run, the Service kept ClusterIP `10.43.176.233` and had
three backend pod IPs. The exact IPs can change when a pod is recreated.
The Cilium service list and BPF map must show the current frontend and
three active backends.

### Cross-check

```sh
kubectl get pods -n default -l class=deathstar -o wide
kubectl get deployment deathstar -n default
```

The deployment should be `3/3` and its ready pod IPs should match the
EndpointSlice and Cilium backend list.

## Repeat all supplemental checks

From the course root:

```sh
bash -n ./provision-cilium-lab.sh ./deploy-additional-labs.sh
bash ./deploy-additional-labs.sh
```

The script prints each expected success/denial and stops with an error if
a check fails. It requires an already provisioned cluster. It does not
recreate a fresh cluster or delete the existing one.
