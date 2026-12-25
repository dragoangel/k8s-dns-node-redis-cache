BINARY   := node-cache
GITHUB_OWNER ?= $(shell git remote get-url origin 2>/dev/null | sed -E 's#.*github.com[:/]([^/]+)/.*#\1#' || true)
REGISTRY ?= ghcr.io/$(if $(GITHUB_OWNER),$(GITHUB_OWNER),your-github-org)
# sigs.k8s.io/node-local-dns release version — kept in sync with the pinned dependency tag.
# Bump via `make update-k8sdns` (auto-detects latest) or `make update-k8sdns K8SDNS_TAG=x.y.z`.
# See: https://github.com/kubernetes-sigs/node-local-dns/tags
VERSION     ?= $(shell cat go-node-cache-version 2>/dev/null || echo unknown)
IMAGE    := $(REGISTRY)/k8s-dns-node-redis-cache:$(VERSION)

VERSION_PKG := sigs.k8s.io/node-local-dns/pkg/version
GOFLAGS  := -ldflags="-s -w -X $(VERSION_PKG).VERSION=$(VERSION)"

.PHONY: build test lint update-coredns update-k8sdns update-redis-cache update-deps release clean docker-build docker-build-legacy docker-push docker-push-legacy

build:
	CGO_ENABLED=0 go build $(GOFLAGS) -o bin/$(BINARY) ./cmd/node-cache/

test:
	go test -race -v ./...

lint:
	golangci-lint run ./...

# update-coredns: bump github.com/coredns/coredns to a release tag.
# Override the detected tag with `make update-coredns COREDNS_TAG=v1.14.3`.
update-coredns:
	@TAG=$${COREDNS_TAG:-$$(git ls-remote --tags --refs --sort='-v:refname' \
	    https://github.com/coredns/coredns.git 'refs/tags/v[0-9]*.[0-9]*.[0-9]*' \
	    | head -1 | sed 's|.*refs/tags/||')}; \
	test -n "$$TAG" || { echo "could not determine latest coredns tag; pass COREDNS_TAG=vX.Y.Z" >&2; exit 1; }; \
	echo "Bumping github.com/coredns/coredns to $$TAG"; \
	go get github.com/coredns/coredns@$$TAG && go mod tidy

# update-k8sdns: bump sigs.k8s.io/node-local-dns to a release tag and sync go-node-cache-version.
# node-local-dns publishes non-`v`-prefixed tags (e.g. 1.27.2); Go records
# the resolved commit as a pseudo-version.
# Override the detected tag with `make update-k8sdns K8SDNS_TAG=1.26.5`.
update-k8sdns:
	@TAG=$${K8SDNS_TAG:-$$(git ls-remote --tags --refs --sort='-v:refname' \
	    https://github.com/kubernetes-sigs/node-local-dns.git 'refs/tags/[0-9]*.[0-9]*.[0-9]*' \
	    | head -1 | sed 's|.*refs/tags/||')}; \
	test -n "$$TAG" || { echo "could not determine latest node-local-dns tag; pass K8SDNS_TAG=x.y.z" >&2; exit 1; }; \
	echo "Bumping sigs.k8s.io/node-local-dns to $$TAG"; \
	go get sigs.k8s.io/node-local-dns@$$TAG && go mod tidy && echo $$TAG > go-node-cache-version && \
	echo "go-node-cache-version: $$(cat go-node-cache-version)"

# update-redis-cache: bump github.com/dragoangel/coredns-redis-cache-plugin to a release tag.
# Override the detected tag with `make update-redis-cache REDIS_CACHE_TAG=v1.1.0`.
update-redis-cache:
	@TAG=$${REDIS_CACHE_TAG:-$$(git ls-remote --tags --refs --sort='-v:refname' \
	    https://github.com/dragoangel/coredns-redis-cache-plugin.git 'refs/tags/v[0-9]*.[0-9]*.[0-9]*' \
	    | head -1 | sed 's|.*refs/tags/||')}; \
	test -n "$$TAG" || { echo "could not determine latest coredns-redis-cache-plugin tag; pass REDIS_CACHE_TAG=vX.Y.Z" >&2; exit 1; }; \
	echo "Bumping github.com/dragoangel/coredns-redis-cache-plugin to $$TAG"; \
	go get github.com/dragoangel/coredns-redis-cache-plugin@$$TAG && go mod tidy

# update-deps: bump pinned dependencies (coredns, node-local-dns, coredns-redis-cache-plugin)
# to their latest release tags. Transitive deps follow from each release's go.mod
# via `go mod tidy`, so no generic `go get -u` sweep is needed (and would diverge
# from what node-local-dns ships at its release tag).
# Override individual tags with COREDNS_TAG / K8SDNS_TAG / REDIS_CACHE_TAG.
update-deps: update-coredns update-k8sdns update-redis-cache

# release: create and validate a git release tag locally.
# Usage: make release TAG=vX.Y.Z
# Optional: SKIP_CHECKS=1 (skip build/test), ALLOW_DIRTY=1 (allow dirty tree)
release:
	@if [ -z "$(TAG)" ]; then \
		echo "Usage: make release TAG=vX.Y.Z (semver, e.g. v0.1.0)" >&2; exit 1; \
	fi
	@case "$(TAG)" in \
		v[0-9]*.[0-9]*.[0-9]*) ;; \
		*) echo "TAG must be vMAJOR.MINOR.PATCH (e.g. v0.1.0)" >&2; exit 1 ;; \
	esac
	@if [ -z "$(ALLOW_DIRTY)" ] && [ -n "$$(git status --porcelain)" ]; then \
		echo "Working tree is dirty. Commit or stash first, or set ALLOW_DIRTY=1 to override." >&2; exit 1; \
	fi
	@if git rev-parse "$(TAG)" >/dev/null 2>&1; then \
		echo "Tag $(TAG) already exists." >&2; exit 1; \
	fi
	@if [ -z "$(SKIP_CHECKS)" ]; then \
		$(MAKE) build test; \
	fi
	@GPG_TTY=$$(tty) git tag -a "$(TAG)" -m "Release $(TAG)"
	@echo
	@echo "Tagged $(TAG) locally. To publish:"
	@echo "    git push origin $(TAG)"

clean:
	rm -rf bin/

docker-build:
	docker build --build-arg VERSION=$(VERSION) -t $(IMAGE) .

docker-build-legacy:
	docker build --provenance=false --sbom=false --build-arg VERSION=$(VERSION) -t $(IMAGE) .

docker-push: docker-build
	docker push $(IMAGE)

docker-push-legacy: docker-build-legacy
	docker push $(IMAGE)
