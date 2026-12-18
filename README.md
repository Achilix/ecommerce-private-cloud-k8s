# E-commerce platform on a private cloud

A student project that builds a **private cloud with OpenStack (DevStack) on a
single nested-virtualization Azure VM**, deploys a **Kubernetes cluster** on it
(kubeadm + Cilium + ingress-nginx + MetalLB), migrates a simple **3-tier
e-commerce application** to it, and applies **e-commerce-appropriate security
measures** (RBAC, NetworkPolicies, TLS, Pod Security, image scanning).

Everything is provisioned with **Terraform** (Azure + OpenStack providers) and is
reproducible from this repository.

---

## Table of contents

1. [Architecture](#architecture)
2. [Repository layout](#repository-layout)
3. [Prerequisites (Phase 0)](#prerequisites-phase-0)
4. [Phase 1 — Azure infrastructure (Terraform)](#phase-1--azure-infrastructure-terraform)
5. [Phase 2 — OpenStack with DevStack](#phase-2--openstack-with-devstack)
6. [Phase 3 — Kubernetes VMs in OpenStack (Terraform)](#phase-3--kubernetes-vms-in-openstack-terraform)
7. [Phase 4 — Kubernetes cluster bootstrap](#phase-4--kubernetes-cluster-bootstrap)
8. [Phase 5 — Application build + deploy](#phase-5--application-build--deploy)
9. [Phase 6 — Security hardening](#phase-6--security-hardening)
10. [Phase 7 — Scalability & resilience demos](#phase-7--scalability--resilience-demos)
11. [Cost control & cleanup](#cost-control--cleanup)
12. [Troubleshooting](#troubleshooting)
13. [Evidence checklist for the report](#evidence-checklist-for-the-report)

---

## Architecture

```
Developer PC (Terraform, Azure CLI, kubectl, Git)
        │  terraform apply (azurerm provider)
        ▼
Azure VM "openstack-host" — Ubuntu 22.04, 8 vCPU, 32 GB, 128 GB
        │  DevStack: Keystone, Nova, Neutron, Glance, Cinder, Horizon
        │  terraform apply (openstack provider, run on the VM)
        ▼
OpenStack project "ecommerce"
  private network 10.10.0.0/24 + router + floating IPs
    k8s-master    (2 vCPU, 4 GB)
    k8s-worker-0  (2 vCPU, 4 GB)
    k8s-worker-1  (2 vCPU, 4 GB)
        │  kubeadm + Cilium + ingress-nginx + MetalLB + cert-manager
        ▼
Namespace "ecommerce"
  frontend (Deployment + HPA)
    → backend (Deployment + HPA) → postgres (StatefulSet + PVC)
  Ingress shop.local with TLS, NetworkPolicies, RBAC, Secrets
```

External access goes through an **SSH tunnel** to the Azure VM (default), or
optionally an NSG rule + iptables DNAT for ports 80/443 (`expose_web` variable).

**Why nested virtualization:** Azure for Students gives ~$100 credit and no
bare-metal option, so OpenStack runs inside one large Azure VM
(`Standard_D8s_v5`, which supports nested virt). If nested virt or quota fails,
see the [fallback plan](#fallback-plan).

---

## Repository layout

```
ecommerce-k8s-project/
├── README.md                     ← you are here
├── .gitignore                    ← blocks tfstate, tfvars, secrets, openrc
├── terraform-azure/              ← Phase 1: the OpenStack host VM
│   ├── main.tf  variables.tf  outputs.tf
│   ├── cloud-init.yaml          ← packages, 'stack' user, IP forwarding
│   └── terraform.tfvars.example
├── devstack/                     ← Phase 2: OpenStack install
│   ├── local.conf.example
│   ├── install.sh                ← clone DevStack + ./stack.sh
│   └── post-install.sh           ← image, flavor, project, quotas, openrc
├── terraform-openstack/          ← Phase 3: k8s node VMs in OpenStack
│   ├── main.tf  variables.tf  outputs.tf  terraform.tfvars.example
│   └── user_data.tftpl           ← cloud-init for node hostname/agent
├── kubernetes-setup/             ← Phase 4: cluster bootstrap scripts
│   ├── 01-prereqs.sh             ← containerd + kubeadm/kubelet/kubectl
│   ├── 02-kubeadm-init.sh        ← control-plane init (master)
│   ├── 03-join-workers.sh        ← join command (workers)
│   ├── 04-cilium.sh              ← CNI + Hubble
│   ├── 05-ingress-metallb.sh     ← MetalLB, ingress-nginx, metrics-server
│   └── 06-cert-manager.sh        ← cert-manager
├── app/                          ← Phase 5: application sources
│   ├── frontend/                 ← nginx + static HTML/JS
│   ├── backend/                  ← Node.js 20 + Express + pg
│   └── db/                       ← init.sql schema + seed data
├── k8s-manifests/                ← Phase 5: workloads
│   ├── 00-namespace.yaml … 06-hpa.yaml
│   └── security/                 ← Phase 6: RBAC, NetworkPolicy, PSS, issuer
├── tests/
│   ├── load-test.js              ← k6 script (autoscaling demo)
│   └── verify.sh                 ← security validation suite
└── docs/
    ├── architecture.md  report.md  screenshots/
```

---

## Prerequisites (Phase 0)

On your **developer PC**:

```bash
# Install: Terraform, Azure CLI, kubectl, Helm, Git, k6 (optional)
# Windows: use winget / Chocolatey / the official installers.
# macOS/Linux: use the package manager or vendor install scripts.

# SSH key pair (used for the Azure VM AND imported into OpenStack):
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519   # or rsa if you prefer
```

Then:

```bash
az login                          # sign in with your student account
az account show                   # confirm the Azure for Students subscription

# Budget alerts (Cost Management -> Budgets): create alerts at 50 USD and 80 USD.

# Verify your region + VM size BEFORE applying:
az vm list-skus --location <region> --size Standard_D8s_v5 --output table
# If blocked by quota/policy, pick another region or a smaller nested-virt
# size (minimum 4 vCPU / 16 GB — less comfortable).
```

Finally, create the Git repo and make the first commit **before any apply** —
`.gitignore` already excludes every secret-bearing file.

---

## Phase 1 — Azure infrastructure (Terraform)

Creates: resource group, VNet `10.0.0.0/16`, subnet `10.0.1.0/24`, NSG
(SSH restricted to **your IP only**), static public IP, Ubuntu 22.04 gen2 VM
(`Standard_D8s_v5`, 128 GB Premium_LRS), nightly auto-shutdown.

```bash
cd terraform-azure
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars: allowed_ssh_cidr = "<your-ip>/32"  (get it: curl ifconfig.me)

terraform init
terraform validate
terraform plan -out tfplan
terraform apply tfplan
```

**Expected:** `Apply complete! Resources: 9 added` (approx).

```bash
ssh azureuser@$(terraform output -raw public_ip)
# Inside the VM:
egrep -c '(vmx|svm)' /proc/cpuinfo   # MUST be > 0 → nested virtualization OK
kvm-ok                               # should report /dev/kvm usable
```

If `kvm-ok` fails, DevStack will fall back to `LIBVIRT_TYPE=qemu` (slower).

> **Cost rule:** at the end of EVERY work session run
> `az vm deallocate -g rg-ecommerce-k8s -n openstack-host`.
> Run `terraform destroy` only at the end of the project.

---

## Phase 2 — OpenStack with DevStack

Runs on the Azure VM as the `stack` user (created by cloud-init with
passwordless sudo).

```bash
# On the Azure VM:
sudo su - stack
mkdir -p ~/devstack
cp /path/to/repo/devstack/local.conf.example ~/devstack/local.conf
# Edit local.conf: set ADMIN_PASSWORD (strong random), HOST_IP (hostname -I | awk '{print $1}')

bash ~/devstack/install.sh        # clones stable/2024.1 + runs ./stack.sh
                                  # takes 30-60 min — watch the log:
                                  #   tail -f ~/devstack/logs/stack.sh.log
```

If `./stack.sh` fails, read the last error in the log, fix `local.conf`, and
re-run `./stack.sh` from `~/devstack`.

Then bootstrap the project:

```bash
K8SADMIN_PASSWORD='<strong random>' bash ~/devstack/post-install.sh
```

This uploads the Ubuntu 22.04 image, creates flavor `k8s.medium`, project
`ecommerce`, user `k8sadmin`, keypair `k8s-key`, raises quotas, and writes
`~/ecommerce-openrc.sh` (chmod 600, git-ignored pattern `*openrc*`).

**Validation:**

```bash
source ~/devstack/openrc admin admin
openstack service list          # keystone, nova, neutron, glance, cinder, horizon...
openstack hypervisor list       # one KVM/QEMU hypervisor
openstack image list            # ubuntu-22.04
openstack flavor list           # k8s.medium
```

Horizon (dashboard): `ssh -L 8080:localhost:80 azureuser@<public-ip>` then open
<http://localhost:8080/dashboard>. **Never expose Horizon publicly.**

> **Snapshot:** after DevStack succeeds, take an Azure disk snapshot —
> DevStack does not survive reboots reliably:
> `az snapshot create -g rg-ecommerce-k8s -n devstack-snap --source <os-disk-id>`

---

## Phase 3 — Kubernetes VMs in OpenStack (Terraform)

Runs **on the Azure VM** (where Terraform + the OpenStack provider live —
install Terraform there if needed: `apt` or the HashiCorp repo).

```bash
# On the Azure VM, as 'stack':
source ~/ecommerce-openrc.sh      # OS_* env vars authenticate the provider
cd ~/ecommerce-k8s-project/terraform-openstack   # or copy the folder over
terraform init
terraform validate
terraform plan -out tfplan
terraform apply tfplan
```

Creates: `k8s-net` (10.10.0.0/24), router to `public`, security group
(SSH/kubeadm/CNI/NodePort/web rules, lab-internal only), ports, 3 instances
(`k8s-master`, `k8s-worker-0`, `k8s-worker-1` — flavor `k8s.medium`, image
`ubuntu-22.04`, keypair `k8s-key`), floating IPs, and `inventory.ini`.

**Validation:**

```bash
terraform output                 # floating + private IPs of all nodes
openstack server list            # 3 ACTIVE instances
ssh -i ~/.ssh/id_ed25519 ubuntu@<master-floating-ip>
```

> **MetalLB note:** Neutron port security can block announced IPs. If the
> MetalLB IP is unreachable later, add an *allowed address pair* on the node
> ports or disable port security on them (Horizon or `openstack port set`).

---

## Phase 4 — Kubernetes cluster bootstrap

Copy `kubernetes-setup/` to your PC (or run from the Azure VM — kubectl/helm
must reach the API server, so an SSH tunnel is the easiest path):

```bash
# From your PC — tunnel the API server through the Azure VM:
ssh -L 6443:<master-floating-ip>:6443 -L 80:<ingress-ip>:80 -L 443:<ingress-ip>:443 \
    azureuser@<azure-public-ip> -N

# Then run the scripts against localhost:6443, or copy them to each node and
# run them over SSH (they are plain bash + sudo).
```

Order of execution:

| Script | Where | What it does |
|---|---|---|
| `01-prereqs.sh` | **every node** | swap off, kernel modules, sysctls, containerd (SystemdCgroup), kubeadm/kubelet/kubectl `v1.31.2` (held) |
| `02-kubeadm-init.sh` | **master** | `kubeadm init` (pod CIDR `10.244.0.0/16`), admin kubeconfig, writes `~/join.sh` |
| `03-join-workers.sh` | **each worker** | runs `~/join.sh` (copy it from master first) |
| `04-cilium.sh` | **master** | Helm install Cilium `1.16.6` + Hubble |
| `05-ingress-metallb.sh` | **master** | local-path-provisioner, MetalLB `v0.14.8` (pool `10.10.0.200-10.10.0.220`), ingress-nginx `4.11.3`, metrics-server `v0.7.2` |
| `06-cert-manager.sh` | **master** | cert-manager `1.16.2` |

**Validation:**

```bash
kubectl get nodes -o wide     # all 3 Ready
kubectl get pods -A           # all Running (cilium, ingress-nginx, metallb,
                              # cert-manager, metrics-server, local-path)
cilium status                 # if cilium-cli is installed
kubectl -n ingress-nginx get svc   # EXTERNAL-IP from the MetalLB pool
kubectl top nodes             # metrics-server working
```

Then apply the manifests (Phase 5 below).

---

## Phase 5 — Application build + deploy

### 5a. Build & push images

Replace `youruser` with your Docker Hub username everywhere:

```bash
cd app/backend  && docker build -t youruser/shop-backend:1.0.0 .  && docker push youruser/shop-backend:1.0.0
cd ../frontend  && docker build -t youruser/shop-frontend:1.0.0 . && docker push youruser/shop-frontend:1.0.0
# If you use a private registry instead, create an imagePullSecret and add
# imagePullSecrets to the pod specs.
```

Then update the `image:` fields in `k8s-manifests/03-backend.yaml` and
`04-frontend.yaml`.

### 5b. Create the real secret (never committed)

```bash
cp k8s-manifests/01-secrets.example.yaml k8s-manifests/01-secrets.yaml
# edit DB_PASSWORD, then:
kubectl apply -f k8s-manifests/01-secrets.yaml
```

### 5c. Apply manifests

```bash
kubectl apply -f k8s-manifests/security/cluster-issuer.yaml   # after cert-manager
kubectl apply -f k8s-manifests/
kubectl -n ecommerce get pods,svc,ingress,hpa,pvc
```

**Validation:**

```bash
kubectl -n ecommerce get pods          # frontend, backend, postgres all Running
kubectl -n ecommerce get certificate   # shop-tls issued by selfsigned-issuer
curl -k --resolve shop.local:443:<ingress-ip> https://shop.local/api/products
# place an order in the browser, then confirm it survives a DB restart:
kubectl -n ecommerce delete pod postgres-0 && kubectl -n ecommerce get pods -w
curl -k --resolve shop.local:443:<ingress-ip> https://shop.local/api/orders
```

---

## Phase 6 — Security hardening

Already generated under `k8s-manifests/security/`:

| File | Control |
|---|---|
| `rbac.yaml` | `shop-sa` ServiceAccount (no API rights), `dev-readonly` Role + RoleBinding for group `developers` |
| `networkpolicies.yaml` | default-deny in/out; only ingress-nginx→frontend:8080, frontend→backend:3000, backend→postgres:5432, DNS egress; optional Cilium L7 policy (commented) |
| `pod-security.yaml` | PSS labels — start `baseline`/audit `restricted`, tighten to `restricted` after verification |
| `cluster-issuer.yaml` | self-signed `ClusterIssuer`; ingress gets `shop-tls` automatically; HTTP→HTTPS redirect |

Plus: DB credentials only in the `db-credentials` Secret; containers run
non-root with read-only rootfs, dropped caps, `seccompProfile: RuntimeDefault`;
Neutron security group + Azure NSG restrict network exposure; Horizon and the
K8s API are never public.

**Apply + verify:**

```bash
kubectl apply -f k8s-manifests/security/
bash tests/verify.sh        # automated checks (see script for details)
```

Manual checks the script performs:

- pod in another namespace → `postgres:5432` **times out** (blocked)
- frontend pod → `postgres:5432` **blocked**
- backend pod → `postgres:5432` **allowed**
- `kubectl auth can-i delete pods --as ... -n ecommerce` → **no**
- `curl http://shop.local` → **301/302 to HTTPS**
- `trivy image --severity HIGH,CRITICAL <image>` → no CRITICAL (save reports to `docs/`)

---

## Phase 7 — Scalability & resilience demos

```bash
# Autoscaling: watch HPAs + pods in one terminal, run k6 in another.
kubectl get hpa -w &  kubectl -n ecommerce get pods -w &
k6 run -e BASE_URL=https://<ingress-ip> tests/load-test.js
# Expect backend HPA to scale 2 -> up to 6 replicas, then back down.

# Self-healing:
kubectl -n ecommerce delete pod -l app=backend   # requests keep succeeding

# Rolling update:
#   build/push shop-backend:1.0.1, update image tag in 03-backend.yaml
kubectl -n ecommerce rollout status deploy/backend   # zero failed requests
kubectl -n ecommerce rollout undo deploy/backend     # demonstrate rollback

# Node failure (optional): stop a worker in OpenStack/Horizon -> pods reschedule.
```

---

## Cost control & cleanup

- Budget alerts at **$50 / $80** (Phase 0).
- **Deallocate** the VM after every session:
  `az vm deallocate -g rg-ecommerce-k8s -n openstack-host`
- Nightly auto-shutdown is built into Terraform (`auto_shutdown_time = "2300"` UTC).
- No unattached disks/IPs: everything lives in `terraform-azure/` state.
- **End of project:** `cd terraform-azure && terraform destroy`, then delete the
  resource group if anything remains, and remove snapshots.

---

## Troubleshooting

| Problem | Likely cause | Fix |
|---|---|---|
| Azure refuses the VM size | quota / student policy | other region or smaller nested-virt size |
| `kvm-ok` fails | no nested virt on the size | use a Dv3+/Ev3+ size, or `LIBVIRT_TYPE=qemu` |
| DevStack breaks after reboot | not reboot-safe | restore snapshot or `./unstack.sh && ./stack.sh` |
| Nodes `NotReady` | CNI missing, swap on, cgroup mismatch | check `journalctl -u kubelet`, SystemdCgroup=true |
| MetalLB IP unreachable | Neutron port security | allowed address pair / disable port security |
| Pods can't pull images | registry/DNS | subnet DNS `8.8.8.8`, imagePullSecret |
| HPA shows `<unknown>` | metrics-server missing | `kubectl -n kube-system get pods -l k8s-app=metrics-server` |
| `local.conf` HOST_IP wrong | used public IP | must be the VM's **private** IP (`hostname -I`) |
| terraform-openstack auth errors | openrc not sourced | `source ~/ecommerce-openrc.sh` first |
| MetalLB pool overlaps DHCP | Neutron DHCP range | shrink DHCP pool in Horizon or change `METALLB_IP_POOL` |

---

## Fallback plan

If credit or nested virtualization makes OpenStack impossible: create **3 small
Azure VMs directly with Terraform** (control-plane + 2 workers) and run Phase 4
on them. Document the deviation and get teacher approval — the rest of the
project (cluster, app, security, demos) is unchanged.

---

## Evidence checklist for the report

Save under `docs/screenshots/` and reference in `docs/report.md`:

- [ ] `terraform plan`/`apply` output (Phase 1) + `egrep -c '(vmx|svm)'` result
- [ ] Horizon screenshots: instances, networks, security groups
- [ ] `openstack service list`, `hypervisor list`, `image list`, `flavor list`
- [ ] `terraform output` of node IPs + `openstack server list`
- [ ] `kubectl get nodes -o wide`, `kubectl get pods -A`
- [ ] `kubectl -n ingress-nginx get svc` (MetalLB EXTERNAL-IP)
- [ ] App in browser over HTTPS + an order visible in `api/orders`
- [ ] `kubectl get hpa -w` + `kubectl get pods -w` during k6 run
- [ ] `kubectl delete pod` self-healing + `rollout status`/`undo` output
- [ ] `tests/verify.sh` output (blocked connections, RBAC `no`, HTTPS redirect)
- [ ] Trivy reports in `docs/`
- [ ] (Optional) OpenStack vs Proxmox benchmark table — Phase 8
