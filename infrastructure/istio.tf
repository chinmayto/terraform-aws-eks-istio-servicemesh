####################################################################################
### Istio service mesh
###
### Installs Istio via its official Helm charts, served anonymously from
### https://blob.istio.io/istio-release/charts (the repo the Istio docs use).
### The older https://istio-release.storage.googleapis.com/charts repo stops at
### 1.30.x, so newer versions such as 1.32.0 are only available here.
### Three charts, applied in the required order:
###
###   1. base    -> installs the Istio CRDs and cluster-wide roles
###   2. istiod  -> the control plane (xDS, sidecar injection webhook, CA for mTLS)
###   3. gateway -> an ingress gateway Deployment + LoadBalancer Service (an AWS
###                 ELB/NLB) that fronts traffic entering the mesh
###
### After `terraform apply`, label any namespace with `istio-injection=enabled`
### (the demo manifests in k8s-manifests/istio already do this) so that istiod
### injects an Envoy sidecar into every pod. The sidecars are the data plane:
### they carry all service-to-service traffic, enforce mTLS, and apply the
### VirtualService / DestinationRule / PeerAuthentication rules you define.
###
### NOTE: configuration is passed via `values = [yamlencode(...)]`. The Helm
### provider v3 changed the `set {}` block into a list attribute, so the
### yamlencode style used here is the version-safe way to set chart values.
####################################################################################

# 1) CRDs + cluster roles. Everything else depends on these existing first.
resource "helm_release" "istio_base" {
  name             = "istio-base"
  repository       = "https://blob.istio.io/istio-release/charts"
  chart            = "base"
  version          = var.istio_version
  namespace        = var.istio_namespace
  create_namespace = true

  values = [
    yamlencode({
      defaultRevision = "default"
    })
  ]

  depends_on = [
    module.eks,
    null_resource.update_kubeconfig
  ]
}

# 2) The Istio control plane (istiod).
resource "helm_release" "istiod" {
  name       = "istiod"
  repository = "https://blob.istio.io/istio-release/charts"
  chart      = "istiod"
  version    = var.istio_version
  namespace  = var.istio_namespace
  wait       = true

  values = [
    yamlencode({
      # Automatically upgrade plaintext calls to mutual TLS when both sides have
      # a sidecar. Namespaces can still pin STRICT mTLS with PeerAuthentication
      # (see the demo manifests).
      meshConfig = {
        enableAutoMtls = true
      }
    })
  ]

  depends_on = [helm_release.istio_base]
}

# 3) The ingress gateway. The gateway chart creates a Service of type
#    LoadBalancer, which AWS fulfils with an external ELB. Traffic hits this LB,
#    enters the mesh through the gateway proxy, and is routed by the Gateway +
#    VirtualService resources in k8s-manifests/istio.
#
#    NOTE: `wait = false` is deliberate. With `wait = true`, Helm blocks until
#    the LoadBalancer Service has an external address, but AWS can take several
#    minutes (or stall) provisioning the ELB, which made the apply hang and the
#    release time out. We let Helm return as soon as the chart's objects are
#    applied; the ELB finishes provisioning asynchronously. Fetch its address
#    afterwards with the `istio_ingressgateway_hint` output (or `kubectl -n
#    istio-ingress get svc istio-ingressgateway`, waiting for EXTERNAL-IP).
resource "helm_release" "istio_ingressgateway" {
  name             = "istio-ingressgateway"
  repository       = "https://blob.istio.io/istio-release/charts"
  chart            = "gateway"
  version          = var.istio_version
  namespace        = var.istio_ingress_namespace
  create_namespace = true
  wait             = false
  cleanup_on_fail  = true

  values = [
    yamlencode({
      service = {
        type = "LoadBalancer"
      }
    })
  ]

  depends_on = [helm_release.istiod]
}
