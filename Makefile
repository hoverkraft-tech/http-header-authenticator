.DEFAULT_GOAL := help
.PHONY: help setup lint lint-code lint-repository lint-fix test audit build docker-build test-image ci

LINTER_IMAGE := http-header-authenticator-linter:local
IMAGE := http-header-authenticator:local
# Match the shared docker/test-image action's Goss toolchain.
GOSS_IMAGE := ghcr.io/goss-org/goss:v0.4.10@sha256:8d3924f722a04a660e9e6c2403be0399d737c0187fc065714d26b992286c3f0a

help: ## Show development commands
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z_-]+:.*## / {printf "%-20s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

setup: ## Download and verify Go dependencies
	go mod download
	go mod verify

lint-code: ## Check formatting, module tidiness and Go diagnostics
	@test -z "$$(gofmt -l $$(git ls-files '*.go'))" || { gofmt -l $$(git ls-files '*.go'); exit 1; }
	go mod tidy -diff
	golangci-lint run --timeout=5m

test: ## Run race tests with atomic coverage
	go test -mod=readonly -race -count=1 -timeout=5m -covermode=atomic -coverprofile=coverage.out ./...

audit: ## Audit Go dependencies and the standard library
	go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 ./...

build: ## Build the application without publishing
	go build -mod=readonly -trimpath -o bin/http-header-authenticator ./src/github.com/hoverkraft-tech/http-header-authenticator

docker-build: ## Build the production image without publishing
	docker build --tag "$(IMAGE)" .

test-image: docker-build ## Build and test the production image with the CI suite
	@set -eu; \
	image_id=$$(docker image inspect --format '{{.Id}}' "$(IMAGE)"); \
	platform=$$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$$image_id"); \
	socket=$$(docker context inspect --format '{{.Endpoints.docker.Host}}'); \
	if [ -n "$${DOCKER_HOST:-}" ] && [ -z "$${DOCKER_CONTEXT:-}" ]; then socket=$$DOCKER_HOST; fi; \
	case "$$socket" in unix://*) socket=$${socket#unix://} ;; *) echo 'Image tests require a local Unix Docker socket.' >&2; exit 1 ;; esac; \
	test -S "$$socket"; \
	mkdir -p .cache/container-tests; \
	rm -f .cache/container-tests/junit.xml; \
	tools=$$(mktemp -d "$(CURDIR)/.cache/container-tests/tools.XXXXXX"); \
	tool_container=; test_container=; \
	trap 'if [ -n "$$test_container" ]; then docker rm --force --volumes "$$test_container" >/dev/null; fi; if [ -n "$$tool_container" ]; then docker rm --force --volumes "$$tool_container" >/dev/null; fi; rm -rf "$$tools"' EXIT; \
	trap 'exit 130' INT; trap 'exit 143' TERM; \
	tool_container=$$(docker create --platform "$$platform" "$(GOSS_IMAGE)" /bin/true); \
	docker cp "$$tool_container:/usr/bin/goss" "$$tools/goss"; \
	chmod 755 "$$tools/goss"; \
	set --; \
	while IFS= read -r option || [ -n "$$option" ]; do \
		case "$$option" in ''|'#'*) continue ;; esac; \
		set -- "$$@" "$$option"; \
	done < tests/container-image/docker-args; \
	test_container=$$(docker create "$$@" --platform "$$platform" \
		--volume "$$tools/goss:/goss-bin:ro" \
		--volume "$(CURDIR)/tests/container-image:/goss:ro" \
		--entrypoint /goss-bin "$$image_id" -g /goss/goss.yaml validate --format junit); \
	echo 'Running image checks; JUnit report: .cache/container-tests/junit.xml'; \
	timeout --kill-after=5s 300s docker start --attach "$$test_container" > .cache/container-tests/junit.xml

lint-fix: ## Apply Go and repository formatting fixes
	go fmt ./...
	golangci-lint run --fix --timeout=5m
	$(call run_linter,-e FIX_YAML_PRETTIER=true -e FIX_MARKDOWN=true -e FIX_MARKDOWN_PRETTIER=true -e FIX_BIOME_FORMAT=true -e FIX_SHELL_SHFMT=true)

lint: lint-code lint-repository ## Run application and repository checks

lint-repository: ## Run Hoverkraft's shared repository linter
	$(call run_linter,)

ci: setup ## Run local validation without rewriting tracked files
	$(MAKE) lint test audit build

define run_linter
	docker build --build-arg UID=$(shell id -u) --build-arg GID=$(shell id -g) --tag $(LINTER_IMAGE) .github/linters
	docker run --rm -v "$(CURDIR):$(CURDIR)" -w "$(CURDIR)" -e DEFAULT_WORKSPACE="$(CURDIR)" $(1) $(LINTER_IMAGE)
endef
