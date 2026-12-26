# 08 — Review, outputs, and cleanup

## Course results at a glance

The tested course environment produced these outcomes:

| Exercise | Test | Expected/verified result |
| --- | --- | --- |
| Star Wars baseline | TIE and X-wing landing POST before policy | Both return `Ship landed` |
| Lab 1: L3/L4 | TIE POST vs X-wing POST after identity policy | TIE succeeds; X-wing times out, curl 28 |
| Lab 2: L7 | TIE POST landing vs PUT maintenance | POST succeeds; PUT returns HTTP 403 / `Access denied` |
| Lab 3: least privilege | Trusted and untrusted client to `web` | Trusted HTTP 200; untrusted timeout |
| Lab 4: portable vs Cilium policy | Standard NP, then Cilium root-path L7 | Standard allows trusted root only; Cilium allows `/` (200), denies `/private` (403), blocks untrusted |
| Lab 5: FQDN egress | `example.com` vs `example.org` | `example.com` HTTP 200; `example.org` DNS denied |
| Lab 6: BPF Service map | Scale Death Star from two to three | Stable ClusterIP; three active backend entries; landing still succeeds |
| Hubble | Inspect generated tests | Allowed, dropped, DNS, and HTTP events visible |

The IP addresses shown in recorded examples are time/cluster-specific.
Validate current IPs from Kubernetes and Cilium instead of relying on
hard-coded addresses.

## Final health/output check

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
kubectl config current-context
kubectl get nodes -o wide
kubectl get ciliumnetworkpolicy -A
kubectl get networkpolicy -A
kubectl get pods -A
cilium status --wait
hubble status -P
```

At the verified run:

- The node was Ready.
- Base Cilium/Hubble components and lab workloads were running.
- Cilium policies reported `Valid=True`.
- `lab-netpol` ended in the Cilium L7 phase; the standard policy had been
  removed after its comparison test.
- The Death Star deployment remained scaled to three replicas.
- The Hubble UI port-forward was a separate local process and had to stay
  running for browser access.

## Questions to answer

1. Why must a CNI be selected before deploying ordinary workloads?
2. Which part handles packet-level L3/L4 enforcement? Which part parses
   HTTP for the L7 rule?
3. Why does Cilium need to observe the DNS answer before `toFQDNs` can
   allow connections to the corresponding address?
4. How does the Service ClusterIP differ from the pod backend addresses?
5. What can a Hubble `DROPPED` event tell you that a curl timeout alone
   cannot?
6. Which result demonstrates Kubernetes NetworkPolicy portability, and
   which result uses a Cilium-specific feature?

## Repeat the supplemental tests

```sh
bash ./deploy-additional-labs.sh
```

This is a verification/replay script, not a clean-cluster provisioner.
It checks Cilium, recreates the FQDN client to clear DNS cache, runs the
trusted/untrusted and FQDN tests, verifies the three-backend Service map,
and leaves lab workloads deployed.

## Cleanup

Only if you want to delete the disposable lab, verify the name first:

```sh
k3d cluster list
```

Then delete **only** this course cluster:

```sh
k3d cluster delete cilium-lab
```

This removes the Cilium lab cluster and its workloads. It does not remove
OrbStack, other Kubernetes contexts, or another k3d cluster. If you used a
custom cluster name, substitute that exact name only after verifying it.

## Optional next topics

- Cilium encryption with WireGuard.
- Egress gateways and identities outside the cluster.
- Gateway API and ingress traffic.
- Multi-cluster connectivity (ClusterMesh).
- Directly writing/compiling eBPF programs and inspecting them with
  `bpftool` on a supported Linux environment.

These are deliberately not claimed as tested parts of this course.
