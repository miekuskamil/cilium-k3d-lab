# Practical Cilium and eBPF Course

A hands-on course for understanding how Cilium uses eBPF in Kubernetes:
from building a disposable K3s cluster, through network policy and Hubble,
to inspecting the Service backend map programmed by Cilium.

This is a **six-lab course**. It is designed for macOS with OrbStack and
k3d, and keeps the lab isolated from OrbStack Kubernetes and any other
Kubernetes clusters. It teaches and observes Cilium's eBPF datapath; it
does not ask you to write custom eBPF programs or bytecode.

## Learning outcomes

By the end, you should be able to:

- Explain the roles of the Linux kernel, eBPF programs, BPF maps,
  `cilium-agent`, Envoy, and Hubble.
- Describe why a CNI must be chosen when a cluster is created and why
  replacing a CNI in a working cluster is risky.
- Apply and troubleshoot Kubernetes `NetworkPolicy` and
  `CiliumNetworkPolicy`.
- Demonstrate identity-based L3/L4 enforcement and HTTP L7 enforcement.
- Use Cilium's DNS proxy and FQDN policy to restrict egress by domain.
- Compare a Kubernetes Service and its EndpointSlices with Cilium's BPF
  load-balancer map.
- Use Hubble to find allowed, denied, DNS, and HTTP flows.

## Course outline

| Module | Topic | Hands-on result |
| --- | --- | --- |
| [00 — Orientation](course/00-orientation.md) | What you will build and how to use the course | Safe lab workflow |
| [01 — Build the testbed](course/01-build-the-testbed.md) | OrbStack, k3d, K3s, Cilium, Hubble | Isolated, observable Cilium cluster |
| [02 — eBPF and Cilium concepts](course/02-ebpf-and-cilium.md) | Hooks, maps, identities, datapath, proxies | Mental model for the experiments |
| [03 — L3/L4 policy](course/03-l3-l4-policy.md) | Cilium identities and endpoint selectors | TIE fighter allowed; X-wing denied |
| [04 — L7 and Kubernetes policy](course/04-l7-and-kubernetes-policy.md) | HTTP policy, Envoy, standard NetworkPolicy | Method/path filtering and policy comparison |
| [05 — DNS/FQDN egress](course/05-fqdn-egress.md) | DNS proxy and `toFQDNs` | `example.com` allowed; `example.org` blocked |
| [06 — Service maps](course/06-service-maps.md) | Service frontend, backends, BPF LB maps | Trace scaling to three active backends |
| [07 — Hubble and troubleshooting](course/07-hubble-and-troubleshooting.md) | Flow evidence and diagnosis | Find the decision and its cause |
| [08 — Review and cleanup](course/08-review-and-cleanup.md) | Knowledge check and safe cleanup | Explain results and remove only the lab |
| [Outputs and cross-checks](course/outputs-and-cross-checks.md) | Observed run results and evidence sources | Distinguish command output from interpretation |

Hubble is used in every lab. A separate flow-investigation exercise appears
in module 07.

## Quick start

1. Read [the testbed setup](course/01-build-the-testbed.md) before creating
   anything. It explains cluster isolation, prerequisites, and safeguards.
2. On a **fresh** machine, provision the base cluster:

   ```sh
   bash ./provision-cilium-lab.sh
   ```

3. Deploy and verify all follow-on labs:

   ```sh
   bash ./deploy-additional-labs.sh
   ```

4. Start Hubble UI in a dedicated terminal and open
   [http://localhost:12000](http://localhost:12000):

   ```sh
   export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
   cilium hubble ui --open-browser=false
   ```

The scripts deliberately stop rather than overwrite an existing
`cilium-lab`. If it already exists, inspect it and continue at the labs; do
not delete it merely to make provisioning succeed.

## Testbed snapshot

The checked-in lab scripts pin K3s `v1.35.5-k3s1` and Cilium `1.20.6`.
They create one k3d server node, disable Flannel and K3s network policy,
then install Cilium as the CNI. The current verified OrbStack host has an
arm64 Linux kernel; the macOS host itself is not running the Cilium
datapath.

The lab uses outbound internet access to pull container images and, for
the FQDN exercise, resolve and reach `example.com`. DNS answers and public
IP addresses may change; do not treat the example IPs as constants.

## Repository contents

- `provision-cilium-lab.sh`: creates a **new** isolated cluster and runs
  the Star Wars baseline, L3/L4, and L7 checks.
- `deploy-additional-labs.sh`: deploys/retests policy and Service-map labs
  in that cluster; leaves workloads in place.
- `additional-labs-workloads.yaml` and `lab-*.yaml`: workloads and policy
  examples used in modules 04 and 05.
- `21-ebpf-and-cilium.md` / `.txt`: standalone article versions of the
  original tutorial module.
- `cilium-concepts-and-more-labs.txt`: concepts and verified lab summary.

## Verification status

The base provisioning and supplemental deployment scripts have been run
against the isolated lab. The tested outcomes are recorded in each module:
allowed and denied requests, valid policies, DNS proxy events, and the
three-backend Cilium Service map. Re-run `bash ./deploy-additional-labs.sh`
to repeat the supplemental checks. It resets only the exercise policy
choice in `lab-netpol` and recreates `fqdn-client` to clear its DNS cache.

## Safety

The scripts do not delete clusters. Do not install Cilium into
OrbStack-managed Kubernetes or another cluster for this exercise. The
cleanup command in module 08 deletes only the named disposable `cilium-lab`
cluster; check the target name before running it.
