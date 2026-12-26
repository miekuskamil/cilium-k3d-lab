# 06 — Lab 6: Kubernetes Service and eBPF load-balancer maps

## Goal

Connect the Kubernetes Service frontend to EndpointSlice backends and
the entries Cilium programs into its BPF load-balancer map.

## Record the Service before scaling

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
kubectl get service deathstar -n default -o wide
kubectl get endpointslices -n default \
  -l kubernetes.io/service-name=deathstar -o wide
kubectl -n kube-system exec ds/cilium -- cilium-dbg service list
kubectl -n kube-system exec ds/cilium -- cilium-dbg bpf lb list
```

Identify:

- Service `CLUSTER-IP` and port.
- EndpointSlice pod IPs on port 80.
- The matching Cilium frontend and backend entries.

The frontend is virtual and stable; the backend set follows the ready
endpoints. Cilium's service list and `bpf lb list` present related views
of its programmed load-balancing state.

## Scale and compare

```sh
kubectl scale deployment/deathstar -n default --replicas=3
kubectl rollout status deployment/deathstar -n default --timeout=180s
kubectl get service deathstar -n default -o wide
kubectl get pods -n default -l class=deathstar -o wide
kubectl get endpointslices -n default \
  -l kubernetes.io/service-name=deathstar -o wide
kubectl -n kube-system exec ds/cilium -- cilium-dbg service list
kubectl -n kube-system exec ds/cilium -- cilium-dbg bpf lb list
```

### Verified output in this lab

The Death Star ClusterIP remained `10.43.176.233`. EndpointSlices and
Cilium maps showed three backends at test time:

```text
10.42.0.95:80
10.42.0.180:80
10.42.0.236:80
```

Pod IPs may differ after recreation. Verify the current endpoints instead
of expecting these exact addresses.

## Generate Service traffic

```sh
kubectl exec -n default tiefighter -- \
  curl -sS --max-time 5 -X POST \
  http://deathstar.default.svc.cluster.local/v1/request-landing
hubble observe -P --since 2m --namespace default
```

The request should return `Ship landed`; Hubble identifies the Service
flow and backend when visible in the flow record.

## What this proves

The test proves that Kubernetes endpoints were synchronized into
Cilium's Service/backend map and that the Service continued serving
requests after scaling. It does not by itself prove that a short sample
evenly distributes requests across all pods. Connection tracking and
load-balancing algorithms can make repeated requests favor one backend.

## Troubleshooting

- **Only two backends shown:** wait for rollout and EndpointSlice
  convergence, then check pod readiness and Cilium service list again.
- **EndpointSlice has three but Cilium map does not:** check Cilium agent
  health/logs and allow a short reconciliation interval.
- **Service ClusterIP changed:** the Service was deleted/recreated or a
  different cluster was selected; inspect namespace and context.
- **No BPF map command:** ensure the command runs inside the Cilium agent:
  `kubectl -n kube-system exec ds/cilium -- cilium-dbg bpf lb list`.
