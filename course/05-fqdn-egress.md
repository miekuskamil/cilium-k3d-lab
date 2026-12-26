# 05 — Lab 5: DNS-aware FQDN egress

## Goal

Permit the client to use cluster DNS and HTTP egress to `example.com`,
while preventing DNS resolution of `example.org`.

## Concepts

An IP address is not a stable way to identify a web destination when
addresses can change or multiple domains share an address. Cilium's
`toFQDNs` feature learns addresses from DNS traffic observed by its DNS
proxy, then allows traffic to those IPs under the selected port policy.

The policy needs a DNS L7 rule on the DNS port so Cilium can inspect and
learn the response. Allowing UDP/TCP port 53 without DNS proxy rules may
pass DNS packets but fail to populate the FQDN cache.

## Inspect the workload and policy

```sh
export KUBECONFIG="$(k3d kubeconfig write cilium-lab)"
kubectl get pod fqdn-client -n lab-fqdn -o wide
kubectl get ciliumnetworkpolicy allow-example-com-egress -n lab-fqdn -o yaml
kubectl get pod fqdn-client -n lab-fqdn \
  -o jsonpath='{.spec.dnsConfig.options}{"\n"}'
```

The exercise uses `ndots:1` to keep this exact-name test from trying
cluster search-domain variants first. The policy allows DNS to the
K3s CoreDNS Service IP `10.43.0.10` in this cluster; that address is
cluster-specific and should not be copied to other clusters without
checking `kubectl get service kube-dns -n kube-system`.

The DNS rule and FQDN rule are in `lab-fqdn-egress.yaml`.

## Generate allowed and denied requests

```sh
# Expect HTTP 200.
kubectl exec -n lab-fqdn fqdn-client -- \
  curl -4 -sS --connect-timeout 3 --max-time 10 \
  -o /dev/null -w 'example.com HTTP %{http_code}\n' http://example.com/

# Expect DNS timeout and curl exit 28.
kubectl exec -n lab-fqdn fqdn-client -- \
  curl -4 -sS --connect-timeout 2 --max-time 5 http://example.org/
```

## Inspect DNS, policy, and IP cache

```sh
hubble observe -P --since 2m --namespace lab-fqdn
kubectl describe ciliumnetworkpolicy allow-example-com-egress -n lab-fqdn
CILIUM_POD="$(kubectl get pods -n kube-system -l k8s-app=cilium \
  -o jsonpath='{.items[0].metadata.name}')"
kubectl exec -n kube-system "$CILIUM_POD" -- cilium-dbg fqdn cache list
```

Expected:

- `example.com` DNS request and answer are forwarded.
- The answer's IP is learned; HTTP/TCP 80 egress is allowed.
- `example.org` DNS request is dropped by the DNS rule.
- The CNP reports `Valid=True`.

## Troubleshooting

- **`example.com` cannot resolve:** check the pod's `/etc/resolv.conf`,
  kube-dns IP, CNP `Valid` status, and Hubble DNS events. The DNS port
  rule must include `rules.dns`.
- **DNS is allowed but HTTP is denied:** confirm the DNS answer was
  observed after policy application and that `toFQDNs` matches the queried
  name and port 80.
- **Search-domain names are queried:** inspect `ndots` and search domains.
  This course's pod uses `ndots:1` to focus on exact external names.
- **Both domains work:** inspect for another policy allowing DNS or egress.
  Cilium's allowed name should be exact and the DNS rule should match only
  `example.com`.
- **External timeout unrelated to policy:** test host internet access and
  verify the pod can reach the public endpoint when policy is temporarily
  removed only in a disposable lab. Restore the manifest afterward.
- **Answers/IPs differ:** this is normal; CDN addresses and TTLs change.

Do not hard-code the observed public IP into a permanent policy.
