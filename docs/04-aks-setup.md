# 04 — AKS Setup

Bicep provisions the AKS cluster. This doc covers **post‑provisioning cluster configuration**.

## 1. Get credentials

```powershell
az aks get-credentials -g rg-<prefix>-dev -n aks-<prefix>-dev --overwrite-existing
kubectl get nodes
```

## 2. Install ingress‑nginx (internal LB)

```powershell
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
helm repo update

helm install ingress-nginx ingress-nginx/ingress-nginx `
  --namespace ingress-nginx --create-namespace `
  -f k8s/helm-values/ingress-nginx-values.yaml
```

The values file sets the internal LB annotation and pins the IP to `snet-aks`.

## 3. Install cert‑manager (optional, for internal TLS)

```powershell
helm repo add jetstack https://charts.jetstack.io
helm install cert-manager jetstack/cert-manager `
  --namespace cert-manager --create-namespace `
  --set installCRDs=true
```

## 4. Enable Key Vault CSI + Workload Identity

These add‑ons are enabled by Bicep (`azureKeyvaultSecretsProvider`, `workloadIdentity`, `oidcIssuer`).
Verify:

```powershell
kubectl get pods -n kube-system | Select-String secrets-store
```

## 5. Create app namespace + service accounts

```powershell
kubectl apply -f k8s/00-namespace.yaml
kubectl apply -f k8s/01-serviceaccounts.yaml
```

The backend `ServiceAccount` is annotated with the **workload identity** client ID (created by Bicep). The federated credential trusts `system:serviceaccount:reports:backend-sa`.

## 6. Create the SecretProviderClass

```powershell
kubectl apply -f k8s/02-secret-provider.yaml
```

This mounts Key Vault secrets as files and syncs a subset into a Kubernetes Secret named `backend-secrets`.

## 7. Deploy the apps (usually done by CI/CD; manual for first time)

```powershell
kubectl apply -f k8s/10-backend-deployment.yaml
kubectl apply -f k8s/11-backend-service.yaml
kubectl apply -f k8s/20-frontend-deployment.yaml
kubectl apply -f k8s/21-frontend-service.yaml
kubectl apply -f k8s/30-ingress.yaml
```

## 8. Verify

```powershell
kubectl -n reports get pods,svc,ingress
kubectl -n reports logs deploy/backend
```

Test from inside the cluster:

```powershell
kubectl -n reports run curl --rm -it --image=curlimages/curl -- `
  curl -v http://backend/api/health
```

## 9. Optional: FusionAuth + MailCatcher in‑cluster

For dev/staging you can host FusionAuth and MailCatcher inside AKS:

```powershell
kubectl apply -f k8s/fusionauth/
```

See [docs/07-fusionauth-mailcatcher.md](07-fusionauth-mailcatcher.md).

## Cluster hardening checklist

- [x] Azure AD RBAC + local accounts disabled
- [x] Private cluster API server (Bicep flag `enablePrivateCluster`)
- [x] Network policies (Cilium) on
- [x] Image pull only from ACR (`acrPull` on kubelet identity)
- [x] Pod Security Admission `restricted` on `reports` namespace
- [x] Log Analytics / Container Insights enabled
