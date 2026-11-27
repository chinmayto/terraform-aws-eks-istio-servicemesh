# Istio service mesh demo manifests

These manifests demonstrate the core things a service mesh does, using two
versions of a small Node.js app. Istio itself is installed by the Terraform in
[`../../infrastructure`](../../infrastructure) (the `base`, `istiod`, and
`gateway` Helm releases); these files only deploy the demo workload and the mesh
configuration around it.

## What each file shows

| File | Mesh concept | What to look at |
|------|--------------|-----------------|
| `01-namespace.yaml` | **Sidecar injection** | `istio-injection=enabled` makes istiod inject an Envoy proxy into every pod. Pods show `2/2` containers. |
| `02-deployments.yaml` | **Service vs. versions** | Two Deployments (`v1`, `v2`) behind one Service. One named port fronts both images (8080 / 8081). |
| `03-destinationrule.yaml` | **Subsets, mTLS, circuit breaking** | Defines the `v1`/`v2` subsets, `ISTIO_MUTUAL` TLS, connection pool limits and outlier detection. |
| `04-gateway-virtualservice.yaml` | **Ingress + traffic management** | Gateway is the front door; VirtualService does an 80/20 canary split, header routing, timeouts and retries. |
| `05-peer-authentication.yaml` | **Zero-trust mTLS** | `STRICT` mode makes sidecars refuse any non-mTLS traffic. |
| `06-authorization-policy.yaml` | **L7 authorization** | Allow rules based on verified workload identity and HTTP method. |

## Apply

```bash
kubectl apply -f 01-namespace.yaml
kubectl apply -f 02-deployments.yaml
kubectl apply -f 03-destinationrule.yaml
kubectl apply -f 04-gateway-virtualservice.yaml
kubectl apply -f 05-peer-authentication.yaml
kubectl apply -f 06-authorization-policy.yaml
```

## Exercise the mesh

```bash
# External address of the ingress gateway load balancer (from Terraform output
# istio_ingressgateway_hint, or directly):
GW=$(kubectl -n istio-ingress get svc istio-ingressgateway \
      -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')

# Weighted canary: count which version answered (the VirtualService adds an
# x-served-by response header). Expect roughly "16 v1" and "4 v2".
for i in $(seq 1 20); do
  curl -s -o /dev/null -w '%header{x-served-by}\n' "http://$GW/"
done | sort | uniq -c

# Header routing: always v2.
curl -s -o /dev/null -H "x-version: v2" -w '%header{x-served-by}\n' "http://$GW/"

# Shift the canary to 50/50 by editing the weights in
# 04-gateway-virtualservice.yaml and re-applying. No pod restarts.
```

For the mTLS and authorization experiments (a client with and without a
sidecar), see "Step 3: Watch the mesh work" in the [main README](../../README.md).

## Observability (optional)

Install the Istio sample addons to see the mesh topology and traffic:

```bash
kubectl apply -f https://raw.githubusercontent.com/istio/istio/release-1.32/samples/addons/prometheus.yaml
kubectl apply -f https://raw.githubusercontent.com/istio/istio/release-1.32/samples/addons/kiali.yaml
kubectl -n istio-system rollout status deployment/kiali
kubectl -n istio-system port-forward svc/kiali 20001:20001
```

Then open http://localhost:20001. No `istioctl` needed.

## Clean up

```bash
kubectl delete -f 06-authorization-policy.yaml -f 05-peer-authentication.yaml \
  -f 04-gateway-virtualservice.yaml -f 03-destinationrule.yaml \
  -f 02-deployments.yaml -f 01-namespace.yaml
```
