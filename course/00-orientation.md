# 00 — Orientation and lab workflow

## What this course is

This course connects the Cilium concepts to observable Kubernetes behavior.
You will create traffic, apply a policy, inspect its result, and then
compare the Kubernetes object with what Cilium and Hubble report.

It is not a course in writing eBPF bytecode. You will observe the eBPF
datapath Cilium programs and the maps its agent maintains.

## The six labs

1. **Identity-based L3/L4:** the Empire's TIE fighter can reach Death Star;
   the Alliance's X-wing cannot.
2. **HTTP L7:** the TIE fighter's landing `POST` is allowed, while a
   maintenance `PUT` is denied by an HTTP rule.
3. **Least privilege:** only a labeled trusted client reaches a web
   endpoint.
4. **Kubernetes versus Cilium policy:** compare portable L3/L4
   `NetworkPolicy` with Cilium's HTTP-aware extension.
5. **DNS/FQDN egress:** permit DNS and HTTP only for `example.com`.
6. **eBPF Service load balancing:** scale Death Star and inspect the
   stable Service frontend and its changing backend set.

Hubble provides evidence throughout. Module 07 combines the flows into a
guided investigation.

## Workflow: predict, change, generate, inspect

For every lab:

1. **Predict** what should happen before applying a policy.
2. **Change** one policy or workload setting.
3. **Generate** a request that exercises the rule.
4. **Inspect** the response, Kubernetes policy status, and Hubble flow.
5. **Explain** which component made the decision.

Prefer a single request per change. Avoid generating unrelated traffic
while investigating, and use namespace/pod/time filters in Hubble.

## Select the right cluster

The lab cluster is named `cilium-lab`; the default kubeconfig context is
intentionally not changed by the installer. In every new terminal, run:

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
kubectl config current-context
kubectl get nodes
```

Expected context: `k3d-cilium-lab`. If that is not the output, stop and
correct the kubeconfig before running commands that change resources.

## Expected evidence types

- **HTTP 200:** the application request succeeded.
- **HTTP 403:** Envoy applied an HTTP-layer denial and returned a response.
- **curl exit 28 / timeout:** the connection or DNS request was dropped;
  use Hubble to identify which one.
- **CNP `VALID=True`:** Cilium accepted the policy schema. It does not by
  itself prove that the policy selects the intended pod or allows the
  intended request.
- **BPF LB backend entry:** Cilium programmed a Service backend. It is not
  proof that a particular request reached every backend.
- **Hubble flow:** evidence of an observed decision. A missing flow can
  result from an inactive namespace selection, old time window, or
  disconnected UI/Relay.

## Keep the lab disposable

Use the supplied manifests, which target `default` and `lab-*` namespaces
inside `cilium-lab`. Do not copy the Cilium install command into an
existing production or OrbStack-managed cluster.

Proceed to [01 — Build the testbed](01-build-the-testbed.md).
