# Module 3.21: eBPF and Cilium, the other sidecarless design

> New to a term here, like VirtualService or waypoint? The [glossary](../glossary.md) explains every Istio resource and term in this course.

**Before this module:** modules 3.1 and 3.9, for the comparison.

**You need:** OrbStack running, Homebrew, and the commands `docker`, `kubectl`, `k3d`, `cilium`, and `hubble`. The provisioning script installs missing Homebrew tools, creates a separate Cilium-ready cluster, deploys the demo, and runs its tests. A second script deploys and verifies the follow-on labs.

**Important:** Cilium replaces the cluster CNI. Do not install it into the existing OrbStack Kubernetes cluster or the existing `k8s-lab` cluster. The script creates a separate `cilium-lab` cluster and does not change the default kubeconfig context.

Time: 45-90 minutes, including the optional follow-on labs.

This module keeps the comparison with Istio ambient, then makes Cilium tangible with a real network-policy exercise: allow one caller, block another, narrow the allowed caller to one HTTP method and path, and inspect both decisions in Hubble.

## Concept: what eBPF is

Changing how the Linux kernel behaves normally means writing a kernel module or rebooting into a new kernel. eBPF avoids both, because it lets you add small pieces of your own code to the running kernel.

A bad program inside the kernel could crash the whole machine, so before a program runs, a part of the kernel called the **verifier** checks it. The verifier makes sure that the program always finishes and touches only memory it has permission to touch. If it passes, the kernel compiles it to machine code.

A program does nothing until something triggers it, so you attach it to a **hook**, an event inside the kernel such as a network interface receiving a packet, a program opening a socket, or a system call. For networking, these hooks matter:

| Hook | Runs when | Used for |
|---|---|---|
| XDP | A packet reaches the network driver, before the kernel builds its packet structure | Very fast drops and load balancing |
| tc (traffic control) | A packet enters or leaves an interface, such as a pod's veth | Per-pod policy, routing and NAT |
| Socket hooks | A program calls `connect()` or `sendmsg()` | Rewriting a Service IP to a pod IP before a packet exists |

An eBPF program needs data to make decisions, such as which pods sit behind a Service, and it keeps that data in **BPF maps**. A BPF map is a key-value table inside the kernel that ordinary programs outside the kernel can also read and write. The Cilium agent writes the data; eBPF programs read it while handling packets.

## Concept: kernel space and user space

Linux splits a machine into two places, and crossing the boundary has a cost:

- **Kernel space** holds network interfaces, routing tables and packet filters, including iptables rules.
- **User space** holds ordinary programs, such as applications, Envoy and ztunnel, which reach the network through system calls.

When a user-space proxy handles a connection, the kernel hands data to the proxy, the proxy makes a decision, and then the proxy hands data back to the kernel on a second connection. An eBPF program can make an L3/L4 decision on the packet where it already sits, without that proxy hop.

The trade-off is capability. The eBPF verifier limits program size and execution; a user-space proxy can parse HTTP, hold TLS sessions and maintain larger tables. A bug in a user-space proxy generally crashes that process rather than the whole node. This is why Cilium uses eBPF for much of the network datapath and Envoy for L7 policy.

## Concept: what Cilium does with it

Cilium is a Kubernetes Container Network Interface (CNI): it gives pods IP addresses and connects them. It can also take over service load balancing, enforce network policy and provide flow visibility. The main pieces on a node are:

- eBPF programs in the kernel for packet routing, service load balancing and L3/L4 policy.
- `cilium-agent`, which programs BPF maps and coordinates with Kubernetes.
- Envoy for flows that require L7 inspection.
- Hubble, which exposes network flow events from Cilium.

![The three Cilium parts on one node](../../docs/diagrams/chapters/3.21-cilium-node.svg)

| Job | Without Cilium | With Cilium |
|---|---|---|
| Pod networking | flannel in this lab | Cilium CNI and eBPF |
| Service load balancing | kube-proxy rules | eBPF service maps; can replace kube-proxy |
| L3/L4 policy | NetworkPolicy enforced by the CNI | NetworkPolicy and CiliumNetworkPolicy |
| L7 policy (HTTP methods and paths) | Not possible with plain Kubernetes NetworkPolicy | Envoy, selected by Cilium policy |
| Flow visibility | No built-in cluster flow view | Hubble CLI and UI |

## Why the quote is only partly right

You will read claims like this one:

> Tools built on eBPF, such as Cilium, dominate new deployments by handling networking, security policies and observability directly in the Linux kernel without sidecar proxies.

Part of it holds true:

- **"Directly in the Linux kernel."** This is true for much of L3/L4 processing, but not HTTP parsing. Cilium sends flows with L7 rules through Envoy.
- **"Without sidecar proxies."** True, but Istio ambient is also sidecarless. Ambient uses ztunnel for L4 and a waypoint Envoy for L7 where needed.
- **"Dominate new deployments."** This is too broad without a specific source. Cilium is widely used, but cloud offerings choose different CNIs and defaults.

![Cilium and Istio ambient split L4 and L7 the same way](../../docs/diagrams/chapters/3.21-two-designs.svg)

| | Cilium | Istio ambient |
|---|---|---|
| Is a CNI | Yes; replaces flannel or another CNI | No; runs on top of a CNI |
| L4 layer | eBPF programs in the kernel | ztunnel, a Rust proxy in user space |
| L7 layer | Envoy for flows with L7 rules | Envoy waypoint where configured |
| Encryption between pods | Opt-in, for example WireGuard or IPsec | mTLS for enrolled workloads |
| Workload identity | Numeric security identity derived from labels | SPIFFE ID carried in a certificate |
| Policy | Kubernetes NetworkPolicy and Cilium policy | AuthorizationPolicy and other Istio resources |
| Flow view | Hubble | Kiali and proxy telemetry |

These tools can complement each other. Cilium can provide the CNI, service load balancing and network policy while Istio provides mesh identity, mTLS and traffic-management features. This lab keeps them separate so each layer is easier to learn and troubleshoot.

## Hands-on lab: restrict access to a service

The upstream [Cilium Star Wars demo](https://docs.cilium.io/en/stable/gettingstarted/demo/) has three workloads:

- **Death Star:** an HTTP service.
- **TIE fighter:** a caller labeled as part of the Empire.
- **X-wing:** a caller labeled as part of the Alliance.

The exercise changes the result in three stages: no policy, L3/L4 identity policy, and HTTP-aware L7 policy.

### 1. Provision the separate Cilium cluster

Keep OrbStack's built-in Kubernetes and the existing `k8s-lab` cluster untouched. OrbStack's built-in cluster uses Flannel by default; replacing its CNI is not the supported learning path. The included script creates a separate single-node k3d cluster with Flannel and K3s network policy disabled before installing Cilium.

From the folder containing this article and `provision-cilium-lab.sh`, run:

```sh
bash ./provision-cilium-lab.sh
```

The script pins K3s `v1.35.5-k3s1` and Cilium `1.20.6`, installs Cilium, enables Hubble Relay and UI, deploys the demo, and runs the policy tests. It does not delete a cluster or change the default kubeconfig context. It stops if a cluster named `cilium-lab` already exists.

After provisioning, deploy the additional labs and run their checks:

```sh
bash ./deploy-additional-labs.sh
```

This script requires the lab cluster created above. It leaves the workloads and policies running for inspection.

For later commands, select the lab's separate kubeconfig:

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
kubectl config current-context
kubectl get nodes -o wide
cilium status --wait
```

The current context should be `k3d-cilium-lab`. Without this export, `kubectl` may still target the `orbstack` context. This lab uses a distinct kubeconfig intentionally.

### 2. Observe the baseline

Before applying a policy, both callers can request a landing:

```sh
kubectl exec tiefighter -- curl -sS --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing

kubectl exec xwing -- curl -sS --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing
```

Both responses should say `Ship landed`. The URL is a cluster-internal service address, so run these requests from inside the demo pods rather than a browser on the Mac.

### 3. Apply L3/L4 identity policy

The upstream policy allows ingress to Death Star only from endpoints labeled `org=empire`:

```sh
kubectl apply -f https://raw.githubusercontent.com/cilium/cilium/1.20.6/examples/minikube/sw_l3_l4_policy.yaml
```

The TIE fighter should still land:

```sh
kubectl exec tiefighter -- curl -sS --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing
```

The X-wing's TCP connection should be dropped. Use a timeout so the test returns instead of hanging:

```sh
kubectl exec xwing -- curl -sS --connect-timeout 2 --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing
```

The expected curl exit code is 28, a timeout. Inspect the dropped flow:

```sh
hubble observe -P --last 30 --verdict DROPPED --namespace default
```

Look for `INGRESS DENIED` or `Policy denied DROPPED` to a Death Star pod. Hubble shows the packet decision at the point Cilium enforces it.

### 4. Narrow access with an HTTP-aware L7 policy

The L7 policy permits the TIE fighter's landing request but denies other HTTP requests:

```sh
kubectl apply -f https://raw.githubusercontent.com/cilium/cilium/1.20.6/examples/minikube/sw_l3_l4_l7_policy.yaml
```

The landing POST still succeeds:

```sh
kubectl exec tiefighter -- curl -sS --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing
```

The maintenance PUT is denied by the HTTP policy:

```sh
kubectl exec tiefighter -- curl -sS --max-time 5 -X PUT \
  http://deathstar.default.svc.cluster.local/v1/exhaust-port
```

Expected response: `Access denied`. The X-wing remains blocked by the L3/L4 identity rule. To view the L7 request and response events:

```sh
hubble observe -P --last 50 --type l7 --namespace default
```

You should see the landing POST forwarded with HTTP 200 and the exhaust-port PUT dropped with HTTP 403. Cilium uses Envoy for this HTTP inspection; eBPF handles the L3/L4 datapath, not HTTP parsing.

### 5. Open the graphical Hubble UI

Hubble UI is deployed with the lab script. Start a local port-forward in a terminal that has the lab kubeconfig selected:

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
cilium hubble ui --open-browser=false
```

Leave that command running and open [http://localhost:12000](http://localhost:12000). The UI is a flow map and explorer, not an application page for the Death Star service.

## Prove what is running

These commands inspect the actual cluster state:

```sh
kubectl get pods -A
kubectl get ciliumnetworkpolicy -A
kubectl describe ciliumnetworkpolicy rule1 -n default
cilium status --wait
hubble status -P
```

`rule1` should be valid. Cilium and Hubble Relay should report healthy. To inspect Cilium's endpoint identities:

```sh
kubectl -n kube-system exec ds/cilium -- cilium-dbg endpoint list
```

## Follow-on labs: deployed and verified

Run `bash ./deploy-additional-labs.sh` from this folder after the base provisioning script. The supplemental script tests each policy and leaves the namespaces, pods, and policies deployed.

### 1. Least-privilege ingress

In `lab-default-deny`, the trusted client received HTTP 200 and the untrusted client timed out (curl exit 28). The Cilium policy is `allow-trusted-web`; Hubble showed the denied ingress. Inspect it with:

```sh
kubectl get ciliumnetworkpolicy -A
hubble observe -P --last 50 --namespace lab-default-deny
```

### 2. Standard NetworkPolicy versus Cilium L7 policy

The supplemental script first applies a standard Kubernetes `NetworkPolicy`: the trusted client gets HTTP 200 and the untrusted client is denied. It then removes that policy and applies `allow-trusted-root-only`: trusted `GET /` returns 200, trusted `GET /private` returns 403, and the untrusted client is denied. Standard NetworkPolicy covers L3/L4; the HTTP method/path rule uses Cilium's L7 policy and Envoy.

```sh
kubectl get networkpolicy,ciliumnetworkpolicy -n lab-netpol
hubble observe -P --last 50 --type l7 --namespace lab-netpol
```

### 3. DNS-aware FQDN egress

In `lab-fqdn`, `example.com` resolves through Cilium's DNS proxy and returns HTTP 200. `example.org` is denied at DNS and curl times out. The policy allows DNS only to the cluster DNS Service and includes a DNS L7 rule for `example.com`; without that DNS rule, Cilium does not learn the allowed name's address for the FQDN policy. The client uses `ndots:1` to avoid Kubernetes search-domain queries for this exact-name exercise.

```sh
kubectl describe ciliumnetworkpolicy allow-example-com-egress -n lab-fqdn
hubble observe -P --last 50 --namespace lab-fqdn
```

Hubble showed the allowed DNS query/answer and HTTP connection, then a dropped DNS query for `example.org`.

### 4. eBPF Service load balancing

The Death Star Service kept ClusterIP `10.43.176.233` after scaling from two replicas to three. Kubernetes EndpointSlices and Cilium's Service and BPF load-balancer maps showed the three backends (`10.42.0.95`, `10.42.0.180`, and `10.42.0.236`). Repeated landing POSTs returned HTTP 200.

```sh
kubectl get service deathstar -o wide
kubectl get endpointslices -l kubernetes.io/service-name=deathstar -o wide
kubectl -n kube-system exec ds/cilium -- cilium-dbg service list
kubectl -n kube-system exec ds/cilium -- cilium-dbg bpf lb list
hubble observe -P --last 50 --namespace default
```

### 5. Hubble flow investigation

Generate one allowed and one denied request, then inspect flows by namespace and verdict. Verified examples include the X-wing's L3/L4 denial, the TIE fighter's L7 HTTP 403, the FQDN DNS answer and egress, and the blocked `example.org` DNS request.

```sh
hubble observe -P --last 50 --verdict DROPPED --namespace default
hubble observe -P --last 50 --type l7 --namespace lab-netpol
hubble observe -P --last 50 --namespace lab-fqdn
```

The Hubble UI remains available at [http://localhost:12000](http://localhost:12000) while its port-forward is running.

Starting points: [Cilium policy overview](https://docs.cilium.io/en/stable/security/policy/), [DNS policy and IP discovery](https://docs.cilium.io/en/stable/security/policy/layer3/#dns-based), and [Hubble CLI](https://docs.cilium.io/en/stable/observability/hubble/hubble-cli/).

## Existing lab versus Cilium lab

The original lab's flannel, Istio ambient, Kiali, Prometheus and application workloads remain in their existing cluster. The Cilium exercise runs separately because a CNI replacement affects all pod networking. Use the lab kubeconfig export above when testing Cilium; unset `KUBECONFIG` to return to your normal kubeconfig.

The OrbStack Linux kernel in this setup is `7.2.12-orbstack` on arm64, which exceeds Cilium's kernel minimum. The practical constraint is cluster setup, not the macOS host kernel.

## Clean up

The provision script intentionally does not delete anything. To remove only this disposable lab and its workloads:

```sh
k3d cluster delete cilium-lab
```

Do not substitute `k8s-lab` or another cluster name unless you intend to delete that cluster.

## Further reading

- [Cilium: introduction and concepts](https://docs.cilium.io/en/stable/overview/intro/)
- [Cilium installation on K3s](https://docs.cilium.io/en/stable/installation/k3s/)
- [Cilium's upstream Star Wars demo](https://github.com/cilium/cilium/tree/main/examples/minikube)
- [Hubble setup and observability](https://docs.cilium.io/en/stable/observability/hubble/setup/)
- [Istio ambient platform prerequisites](https://istio.io/latest/docs/ambient/install/platform-prerequisites/)
