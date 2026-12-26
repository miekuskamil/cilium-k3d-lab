# 02 — eBPF and Cilium concepts

## Goal

Build a usable mental model for the datapath before interpreting the lab
results. The short version: Cilium's agent watches Kubernetes state,
assigns identities, and programs kernel eBPF state; packet processing uses
that state; Hubble makes the decisions observable.

## Kernel and user space

The Linux **kernel** manages networking devices, routes, packet processing,
and isolation. **User-space** processes include applications, the
Cilium agent, Envoy, and Hubble Relay. A network packet travels through
kernel networking even when a user-space proxy makes an application-layer
decision.

eBPF enables verified programs to attach to kernel hooks. Cilium uses
these programs for work such as routing, identity-aware L3/L4 policy, and
Service lookup. It is not accurate to say that every Cilium feature runs
in eBPF: HTTP parsing and HTTP policy use Envoy in user space.

## eBPF program, hook, map

- **Program:** bounded code that runs when a hook fires.
- **Verifier:** kernel checks that an eBPF program meets safety rules
  before loading it.
- **Hook:** an event or point in processing where a program runs.
- **Map:** kernel data structure that programs and user-space agents can
  access. A Service map can relate a virtual Service frontend to backend
  addresses.

Networking hooks you may encounter:

| Hook family | Approximate point | Why it matters |
| --- | --- | --- |
| XDP | Early receive path near the driver | Very early packet processing; hardware/driver support affects availability |
| tc | Ingress/egress at a network interface | Common Cilium packet policy and forwarding path |
| Socket hooks | Around socket operations such as `connect()` | Can perform Service translation before packet transmission |

Do not infer that every Cilium feature uses every hook. The exact datapath
depends on configuration, kernel, and feature.

## Cilium building blocks

- **CNI plugin:** configures pod networking as pods are created.
- **`cilium-agent`:** runs on each node, observes Kubernetes objects,
  manages endpoint identities, and programs datapath state.
- **Cilium Operator:** handles cluster-wide coordination tasks.
- **Cilium Envoy:** supports features that require L7 proxy processing.
- **Hubble:** exposes flow information collected by Cilium agents.
- **Hubble Relay:** provides a cluster-wide API over agent flow data.
- **Hubble UI/CLI:** lets an operator filter and visualize the flow data.

## Kubernetes Service and Cilium map

A Kubernetes Service provides a stable virtual address and selects
endpoints. In this lab:

1. `deathstar` has a ClusterIP.
2. An EndpointSlice lists the ready Death Star pods.
3. Cilium tracks a Service frontend and backend entries.
4. eBPF datapath can translate/forward Service traffic to a backend.

The Service object is the Kubernetes API view; the BPF LB map is evidence
of Cilium's programmed datapath. They should agree after reconciliation.

## Workload identity and policy

Cilium derives security identities from endpoint labels rather than
relying only on a source IP. An endpoint selector matches labels. When
policy is applied, a flow is evaluated against selected endpoints and
allowed peers, ports, and optionally L7 rules.

This is why changing a pod label can change policy selection without
changing the network address. It also explains why a namespace selector
or endpoint selector must be checked carefully.

## L3/L4 compared with L7

- **L3:** IP identity/address.
- **L4:** transport protocol and port, such as TCP/80.
- **L7:** application protocol fields, such as HTTP method and path.

Kubernetes `NetworkPolicy` provides portable pod/namespace/IP and port
controls, not an HTTP-method allowlist. Cilium L7 policy can redirect
selected traffic to Envoy for HTTP inspection. The datapath may be
eBPF-backed, but the HTTP decision itself is not made by parsing HTTP in
the eBPF program.

## Cilium and Istio

Cilium is a CNI and network-policy/datapath implementation. Istio is a
service mesh. They can complement one another; an ambient mesh is also
sidecarless. This course deploys only Cilium in the disposable cluster so
the datapath behavior is easier to isolate.

## What the course proves (and does not prove)

The course demonstrates actual Cilium enforcement, DNS proxy learning,
Hubble events, and BPF Service entries on the selected host kernel. It
does not benchmark performance, prove that eBPF always outperforms
iptables, show all Cilium datapath modes, or teach writing custom
bytecode. Treat performance and supported hooks as environment-dependent.

Continue to [03 — L3/L4 policy](03-l3-l4-policy.md).
