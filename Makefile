# One-command bootstrap for the whole demo.
#
# `make up` is the entry point required by the exercise: it creates the kind
# cluster, builds the image, loads it into the cluster, installs Istio and the
# Helm chart, and verifies the service answers.

# Run every recipe line in one bash shell with strict flags, instead of make's
# default of a separate /bin/sh per line (which would lose `set -e` between lines).
SHELL := /usr/bin/env bash
.SHELLFLAGS := -euo pipefail -c

CLUSTER      ?= istio-demo
NAMESPACE    ?= app
RELEASE      ?= app
IMAGE        ?= app
TAG          ?= dev
REQUESTS     ?= 100
# Larger sample for the asserted test, so an unlucky run cannot fail it.
SPLIT_TEST_REQUESTS ?= 300

# Put the locally downloaded istioctl ahead of anything system-wide.
export PATH := $(CURDIR)/bin:$(PATH)

# Targets that are commands, not files. Without this, a file named "up" in the
# repo would make `make up` say "nothing to be done".
.PHONY: up down preflight cluster build load istio install verify smoke split test mtls-verify status logs clean

## up: create everything and check the service answers
up: preflight cluster build load istio install verify smoke
	@echo
	@echo "Ready. Try:  make split"

## preflight: check required tools, install kind/istioctl if missing
preflight:
	@scripts/preflight.sh

## cluster: create the kind cluster (no-op if it already exists)
cluster:
	@if kind get clusters 2>/dev/null | grep -qx "$(CLUSTER)"; then \
		echo ">> kind cluster '$(CLUSTER)' already exists"; \
	else \
		echo ">> creating kind cluster '$(CLUSTER)'"; \
		kind create cluster --name "$(CLUSTER)" --config kind-config.yaml --wait 120s; \
	fi
	@# kind names the context kind-<cluster>. Set it explicitly so nothing
	@# below can act on whatever cluster kubectl happened to point at before.
	kubectl config use-context "kind-$(CLUSTER)"

## build: build the container image
build:
	@echo ">> building $(IMAGE):$(TAG)"
	docker build -t "$(IMAGE):$(TAG)" ./app

## load: side-load the image into the kind nodes (no registry needed)
load:
	@echo ">> loading $(IMAGE):$(TAG) into cluster '$(CLUSTER)'"
	@# The kind "nodes" are containers with their own image store. This copies
	@# the image straight in, so nothing is pushed to a registry and the demo
	@# works offline -- and costs nothing, as the exercise requires.
	kind load docker-image "$(IMAGE):$(TAG)" --name "$(CLUSTER)"

## istio: install the Istio control plane and label the namespace
istio:
	@scripts/install-istio.sh

## install: install/upgrade the Helm chart
install:
	@echo ">> helm upgrade --install $(RELEASE)"
	@# upgrade --install: install if absent, upgrade if present. Makes `make up`
	@# safe to run repeatedly.
	@# --wait: block until pods pass their readiness probes, so a failure shows
	@# up here rather than as a confusing error in the next target.
	helm upgrade --install "$(RELEASE)" charts/app \
		--namespace "$(NAMESPACE)" \
		--set image.repository="$(IMAGE)" \
		--set image.tag="$(TAG)" \
		--wait --timeout 180s

## verify: confirm both Deployments rolled out with sidecars attached
verify:
	@echo ">> waiting for rollouts"
	kubectl -n "$(NAMESPACE)" rollout status deployment/app-v1 --timeout=120s
	kubectl -n "$(NAMESPACE)" rollout status deployment/app-v2 --timeout=120s
	@echo
	kubectl -n "$(NAMESPACE)" get deploy,pods -o wide
	@echo
	@echo ">> checking every app pod has an istio-proxy sidecar"
	@# Istio 1.20+ on Kubernetes 1.29+ injects the proxy as a NATIVE SIDECAR:
	@# an initContainer with restartPolicy: Always. It starts before the app
	@# container and keeps running alongside it, which fixes the old ordering
	@# problems (app racing the proxy at startup, proxy outliving a Job).
	@# So we have to look in BOTH lists -- checking .spec.containers alone
	@# reports a false negative on a perfectly healthy injected pod.
	@for pod in $$(kubectl -n "$(NAMESPACE)" get pods -l app=app -o name); do \
		names=$$(kubectl -n "$(NAMESPACE)" get $$pod \
			-o jsonpath='{.spec.containers[*].name} {.spec.initContainers[*].name}'); \
		case "$$names" in \
			*istio-proxy*) echo "  OK   $$pod  [$$names]" ;; \
			*) echo "  FAIL $$pod has no sidecar [$$names]"; exit 1 ;; \
		esac; \
	done
	@echo "all app pods are in the mesh"

## smoke: curl /health, /ready and /metrics from inside the mesh
smoke:
	@scripts/smoke.sh

## split: send $(REQUESTS) requests from an in-mesh pod, print count per version
split:
	@REQUESTS=$(REQUESTS) scripts/traffic-split.sh

## test: assert the traffic split actually works (used by CI)
test:
	@REQUESTS=$(SPLIT_TEST_REQUESTS) scripts/assert-split.sh

## mtls-verify: prove STRICT mTLS is on and that plaintext is refused
mtls-verify:
	@scripts/mtls-verify.sh

## status: show what is running
status:
	@kubectl -n "$(NAMESPACE)" get deploy,svc,pods
	@echo
	@kubectl -n "$(NAMESPACE)" get peerauthentication,destinationrule,virtualservice

## logs: tail the app containers
logs:
	kubectl -n "$(NAMESPACE)" logs -l app=app -c app --tail=50 -f

## down: delete the kind cluster (removes everything)
down:
	@echo ">> deleting kind cluster '$(CLUSTER)'"
	kind delete cluster --name "$(CLUSTER)"

## clean: delete the cluster and the downloaded tool binaries
clean: down
	rm -rf bin

## help: list targets
help:
	@grep -E '^## ' $(MAKEFILE_LIST) | sed 's/^## /  /'
