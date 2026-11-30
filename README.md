# app — Istio 90/10 canary on kind

[![ci](https://github.com/gilenz/bringits/actions/workflows/ci.yml/badge.svg)](https://github.com/gilenz/bringits/actions/workflows/ci.yml)
[![quality gate](https://sonarcloud.io/api/project_badges/measure?project=gilenz-labs_bringits&metric=alert_status)](https://sonarcloud.io/summary/new_code?id=gilenz-labs_bringits)

A tiny Flask service deployed twice from one image, behind an Istio sidecar-mode
mesh with a 90/10 traffic split and namespace-wide STRICT mTLS. Everything runs
locally in Docker. Nothing is pushed to a registry, nothing costs money, and
there are no secrets or keys in this repo.

```
make up      # create cluster, build image, install Istio + chart, verify
make split   # 100 requests from inside the mesh, counted per version
make test    # 300 requests, asserted -- fails if the split is broken
make down    # delete everything
```

---

## Requirements

Already installed: **Docker** (running), **kubectl**, **helm**, **curl**.

`make up` installs the other two for you:
- `kind` via Homebrew
- `istioctl` 1.32.0 downloaded into `./bin` (never system-wide; `make clean` removes it)

Docker Desktop should have at least ~4GB of memory available.

## Quick start

```bash
git clone https://github.com/gilenz/bringits.git
cd bringits
make up
```

Takes about 75 seconds from scratch. It will:

1. check tools, install `kind` and `istioctl` if missing
2. create the kind cluster `istio-demo`
3. `docker build` the image as `app:dev`
4. `kind load docker-image` it into the cluster — no registry involved
5. `istioctl install` the Istio control plane and label namespace `app` for sidecar injection
6. `helm upgrade --install` the chart
7. wait for both rollouts and assert every pod has an `istio-proxy` sidecar
8. curl `/health`, `/ready` and `/metrics` from a pod inside the mesh

Then:

```bash
make split         # the 90/10 proof
make mtls-verify   # the STRICT mTLS proof
make status        # what is running
make down          # delete the cluster
```

## What you get

```
$ kubectl get deploy -n app
NAME     READY   UP-TO-DATE   AVAILABLE
app-v1   1/1     1            1
app-v2   1/1     1            1

$ make split
count  version
  86 v1
  14 v2
```

Both Deployments run the **same image**; the only difference is the `VERSION`
environment variable, which `GET /` returns.

The split is weighted-random per request, not a quota, so 100 requests give
roughly — not exactly — 90/10. Run `REQUESTS=1000 make split` and it tightens.

## Reaching the app from a browser

The Service is ClusterIP, so forward a local port:

```bash
kubectl -n app port-forward deploy/app-v1 18080:8080   # -> always v1
kubectl -n app port-forward deploy/app-v2 18081:8080   # -> always v2
```

Then open `localhost:18080` and `localhost:18081`. Use high ports: 8080 is
often already taken on a laptop.

Target the Deployments, not the Service. `port-forward svc/app` is not a load
balancer — it resolves the Service to its pods, picks **one**, and tunnels to
that pod for the whole session. Which version you get is arbitrary.

This path bypasses the mesh — see "Why the script curls from a pod" below. For
the split, use `make split`.

## Endpoints

| Path | Purpose |
|---|---|
| `GET /` | returns the `VERSION` env var (`v1` / `v2`) — this is what the split script counts |
| `GET /health` | liveness probe target |
| `GET /ready` | readiness probe target |
| `GET /metrics` | Prometheus text exposition format |

`/health` deliberately checks nothing external: if liveness failed during a
dependency outage, Kubernetes would restart healthy pods and make it worse.
Readiness is the probe allowed to fail on dependencies.

## Layout

```
app/                     Flask service + Dockerfile
charts/app/              Helm chart
  templates/
    deployment.yaml        renders app-v1 and app-v2 from values.versions
    service.yaml           one ClusterIP Service selecting BOTH versions
    destinationrule.yaml   names the v1/v2 subsets by pod label
    virtualservice.yaml    weights those subsets 90/10
    peerauthentication.yaml  STRICT mTLS, namespace-wide
scripts/
  preflight.sh           tool checks + installs kind/istioctl
  install-istio.sh       istioctl install, create + label namespace app
  smoke.sh               asserts /health, /ready, /metrics answer
  traffic-split.sh       100 requests from an in-mesh pod, counted
  mtls-verify.sh         proves STRICT mTLS blocks plaintext
kind-config.yaml         single-node cluster
Makefile                 make up / split / mtls-verify / down
```

## How the traffic split works

Three objects, each with one job:

1. **Service `app`** selects on `app: app` only — *no* version label — so it
   fronts the pods of both Deployments as one logical service.
2. **DestinationRule** *names* groups of those pods: subset `v1` is pods
   labelled `version: v1`, subset `v2` is `version: v2`.
3. **VirtualService** *weights* those names: 90 to `v1`, 10 to `v2`.

Kubernetes alone cannot do this — a plain Service round-robins evenly across
all endpoints.

Both the Deployments and the route weights are generated from a single list in
`values.yaml`, so the split lives in one place:

```yaml
versions:
  v1: { replicas: 1, weight: 90 }
  v2: { replicas: 1, weight: 10 }
```

Change it to 50/50 and re-apply:

```bash
helm upgrade app charts/app -n app \
  --set versions.v1.weight=50 --set versions.v2.weight=50
make split
```

`versions` is a **map**, not a list, specifically so that works. With a list,
`--set versions[0].weight=50` replaces the whole element and silently drops
`name` and `replicas`, producing a Deployment named `app-`.

To go back to the chart defaults, `--reset-values` is required — `helm upgrade`
carries the previous release's overrides forward otherwise:

```bash
helm upgrade app charts/app -n app --reset-values
```

### Why the script curls from a pod, not from your laptop

A VirtualService is applied by the **client's** Envoy sidecar. `scripts/traffic-split.sh`
runs its loop in a pod inside namespace `app`, so that pod has a sidecar and the
rule applies.

`kubectl port-forward` tunnels from your laptop through the API server straight
into one pod. No sidecar sits in that path, so Istio's routing is never
consulted and you always get whichever pod the forward attached to. The split
exists only where a sidecar is in the path — which is exactly why the exercise
asks for the requests to come from a pod inside the mesh.

| path | goes through | result |
|---|---|---|
| `port-forward svc/app` | API server → one pod | always the same version |
| in-mesh pod → `http://app:8080` | client sidecar → Istio routing | ~90/10 |

## How mTLS works

`PeerAuthentication` named `default` with **no selector** applies to every
workload in its namespace. `mode: STRICT` makes sidecars refuse plaintext
outright.

The Flask app still listens on plain HTTP :8080 and knows nothing about TLS —
the sidecar terminates mTLS and forwards over localhost. That is the point of a
mesh: encryption and workload identity without touching application code.

`make mtls-verify` proves it three ways: shows the policy, succeeds from inside
the mesh, then fails a plaintext curl from a pod in an unlabelled namespace.

## CI

`.github/workflows/ci.yml` runs on every push and pull request, so you do not
have to take this README's word for any of it.

**lint** — `shellcheck` on every script, `hadolint` on the Dockerfile,
`helm lint`, the rendered manifests validated against the Kubernetes and Istio
schemas with `kubeconform --strict`, and an assertion that `app-v1` / `app-v2`
still render literally under a deliberately odd release name.

**end-to-end** — runs only after `lint` and `static analysis` both pass. On a
clean `ubuntu-latest` runner: `make up`, then `make test`, then `make mtls-verify`,
then `make down`. `make up` is run unmodified; that is the point of the job.
Gating it this way means a shell typo or a failed quality gate costs 30 seconds
instead of six minutes and a cluster build.

`make test` sends 300 requests and asserts that both versions are reachable and
that v1 receives more than v2. It deliberately does **not** assert exactly
90/10 — the weight is a per-request probability, not a quota, so an equality
check would be a flaky test. It fails loudly if the split is inverted, missing,
or bypassed.

**static analysis** — SonarCloud scans `app/`, `charts/` and `scripts/` on every
push. As well as the Python, it applies its IaC rules to the Dockerfile and the
Kubernetes manifests. The job fails if the quality gate fails, so this is a gate
rather than a report.

The `SONAR_TOKEN` lives as a GitHub Actions secret and is injected at run time —
it is never committed, in keeping with the no-secrets-in-the-repo rule. The job
is skipped on pull requests from forks, which by design receive no secrets.

Free: GitHub Actions has unlimited minutes on public repositories, SonarCloud is
free for public projects, and every resource is ephemeral and local to the
runner.

## Notes and deliberate choices

- **Deployment names are literal.** `app-v1` / `app-v2` are *not* prefixed with
  the Helm release name, so the names cannot change based on how the chart is
  installed. `helm template weird-name charts/app` still yields `app-v1`.
- **`imagePullPolicy: IfNotPresent`.** The image exists only on the kind node.
  `Always` would make the kubelet try a registry pull and fail.
- **The Service port is named `http`.** Istio infers the protocol from the port
  name; misname it and it falls back to raw TCP, silently disabling L7 weighting.
- **`gunicorn --workers 1`.** `prometheus_client` keeps counters in process
  memory, so multiple workers would each hold their own counts and `/metrics`
  would return whichever answered. Multi-worker needs its multiprocess mode.
- **Read-only root filesystem** with an `emptyDir` mounted at `/tmp`, which
  gunicorn and Python's `tempfile` need. Containers also run as uid 10001 with
  all capabilities dropped.
- **Istio profile `default`** (istiod + ingress gateway), not `demo` — the
  observability add-ons aren't needed here and are more to go wrong.
- **The sidecar is a native sidecar.** On Kubernetes ≥1.29, Istio injects
  `istio-proxy` as an initContainer with `restartPolicy: Always`, so it appears
  under `.spec.initContainers`, not `.spec.containers`. Pods still show `2/2`.

## Troubleshooting

| Symptom | Cause |
|---|---|
| `ErrImagePull` on `app:dev` | image not loaded — run `make load` |
| pods `1/1` instead of `2/2` | namespace missing `istio-injection=enabled`, or pods created before the label — `kubectl rollout restart deploy -n app` |
| split comes out ~50/50 | requests are not originating from inside the mesh |
| `make up` hangs on `helm --wait` | `kubectl -n app describe pod` and `kubectl -n app logs -l app=app -c app` |
