# 01 — Build a Cilium testbed from scratch

## Goal

Create a single-node K3s cluster in k3d, disable the default Flannel CNI,
install Cilium as the CNI, and enable Hubble. This is an isolated learning
cluster, not a production topology.

## Why create the cluster this way?

A CNI is responsible for pod networking. It is needed as Kubernetes creates
pods, so installing a different CNI into a populated cluster can interrupt
all workloads. The lab therefore creates a new cluster with Flannel and
K3s's built-in network-policy controller disabled before Cilium is
installed.

The cluster runs in OrbStack's Docker runtime. Cilium's Linux programs run
inside the Linux node, not directly in macOS.

## Prerequisites

1. Install and start OrbStack. Enable its Docker runtime; Kubernetes in
   OrbStack itself is not required for this k3d lab.
2. Install Homebrew if needed: <https://brew.sh/>.
3. Optionally install the prerequisites yourself (the provisioning script
   installs missing CLI tools, but does not install OrbStack):

   ```sh
   brew install --cask orbstack
   brew install kubectl k3d cilium-cli hubble
   open -a OrbStack
   ```

   If OrbStack is already installed, skip the first line. Wait for OrbStack
   to start and ensure its Docker runtime is available before proceeding.

4. Check the required commands:

   ```sh
   command -v docker
   command -v kubectl
   command -v k3d
   command -v cilium
   command -v hubble
   docker info
   ```

   `provision-cilium-lab.sh` installs missing `kubectl`, `k3d`,
   `cilium-cli`, and `hubble` with Homebrew. Docker must already be
   available through OrbStack.

5. Confirm that a cluster named `cilium-lab` does not already exist:

   ```sh
   k3d cluster list
   ```

   If it exists, do **not** run the provisioner to replace it. The script
   intentionally refuses to overwrite it. Use the existing cluster or
   choose an unused name with `CLUSTER_NAME`.

## Provision from a fresh state

Run from the course root:

```sh
bash ./provision-cilium-lab.sh
```

The script:

1. Checks Docker and tools.
2. Creates one K3s server with Flannel and K3s network policy disabled.
3. Gets the node's internal IP and configures Cilium to use the K3s API
   endpoint reachable inside this k3d topology.
4. Installs pinned Cilium `1.20.6`, enables Hubble Relay/UI, and waits for
   readiness.
5. Deploys the upstream Star Wars application.
6. Verifies the baseline, L3/L4 identity policy, and HTTP L7 policy.

The script does not switch the default kubeconfig context and does not
delete clusters. Helm state is isolated in a temporary directory to avoid
conflicts with unrelated cached Helm repositories.

## Expected output and acceptance checks

At the end, expect messages showing Cilium and Hubble healthy, TIE fighter
landing success, X-wing denial, and HTTP L7 denial. Then run:

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
kubectl config current-context
kubectl get nodes -o wide
kubectl get pods -A
cilium status --wait
hubble status -P
```

Expected:

- Context is `k3d-cilium-lab`.
- The single node is `Ready`.
- Cilium, Cilium Envoy, Operator, Hubble Relay, and Hubble UI are ready.
- `cilium status --wait` reports `Cilium: OK`.
- Hubble reports one connected node.

Deploy and test the additional policy and service-map exercises:

```sh
bash ./deploy-additional-labs.sh
```

This supplemental script expects the base cluster and Star Wars demo. It
leaves lab resources deployed. It deletes/recreates only the
`lab-fqdn/fqdn-client` pod to clear DNS cache, and switches the
`lab-netpol` namespace from standard NetworkPolicy to Cilium L7 policy as
part of its demonstrations.

## Use a distinct cluster name

To keep another lab cluster intact, both scripts accept `CLUSTER_NAME`.
Create the base cluster and run the supplemental labs with the same chosen
name:

```sh
CLUSTER_NAME=cilium-course-test bash ./provision-cilium-lab.sh
CLUSTER_NAME=cilium-course-test bash ./deploy-additional-labs.sh
export KUBECONFIG="$(k3d kubeconfig write cilium-course-test)"
```

The provisioner checks only that exact cluster name before creation.
Choose a name that is not already in `k3d cluster list`.

## Open Hubble UI

In a dedicated terminal, select the lab kubeconfig and start the local
port-forward:

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
cilium hubble ui --open-browser=false
```

Leave it running and open <http://localhost:12000>. Use the namespace
selector; the default landing view has no namespace selected. See
[07 — Hubble and troubleshooting](07-hubble-and-troubleshooting.md).

## Troubleshooting

### `docker info` fails

Start OrbStack and ensure its Docker runtime is enabled. This script uses
the Docker CLI; it does not start OrbStack or enable its runtime for you.

### The provisioner says the cluster already exists

This is a safety stop. Check the context and inspect the cluster:

```sh
k3d cluster list
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
kubectl get nodes
```

Continue with the existing cluster if it is the lab. Do not delete it just
to rerun the installer.

### Cilium cannot reach the Kubernetes API

Check node readiness and Cilium health before changing configuration:

```sh
kubectl get nodes -o wide
kubectl -n kube-system get pods -o wide
cilium status --wait
kubectl -n kube-system logs ds/cilium --tail=100
```

The provisioner sets `k8sServiceHost` from the k3d node's internal
address. Avoid substituting `127.0.0.1` or `0.0.0.0` inside the
containerized node.

### Image pulls or FQDN lab fail

Check that OrbStack has internet access and that the workloads are not in
`ImagePullBackOff`. The FQDN lab specifically needs external DNS and HTTP
access to `example.com`.

Proceed to [02 — eBPF and Cilium concepts](02-ebpf-and-cilium.md).
