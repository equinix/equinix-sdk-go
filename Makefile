.PHONY: all pull fetch patch generate clean codegen validate build-examples mod docs move-other patch-post fmt test stage

CURRENT_UID := $(shell id -u)
CURRENT_GID := $(shell id -g)

GIT_ORG=equinix
GIT_REPO=equinix-sdk-go
PACKAGE_VERSION=$(shell cat version)
USER_AGENT=${GIT_REPO}/${PACKAGE_VERSION}

OPENAPI_IMAGE_TAG=v7.16.0
OPENAPI_IMAGE=openapitools/openapi-generator-cli:${OPENAPI_IMAGE_TAG}
CRI=docker # nerdctl
CRI_COMMAND_BASE=${CRI} run --rm -u ${CURRENT_UID}:${CURRENT_GID} $(DOCKER_EXTRA_ARGS)
OPENAPI_GENERATOR=${CRI_COMMAND_BASE} -v $(CURDIR):/workdir -w /workdir ${OPENAPI_IMAGE}
MIN_GO_VERSION=$(shell sed -n 's/^go \(.*\)/\1/p' go.mod)
GO_CMD=${CRI_COMMAND_BASE} -v $(CURDIR):/workdir -w /workdir -e GOCACHE=/tmp/.cache golang:${MIN_GO_VERSION}
GOLANGCI_LINT_VERSION=v2.3.0
GOLANGCI_LINT_IMAGE=golangci/golangci-lint:${GOLANGCI_LINT_VERSION}
GOLANGCI_LINT=${CRI_COMMAND_BASE} -v $(CURDIR):/app -w /app -e GOLANGCI_LINT_CACHE=/tmp/.cache -e GOCACHE=/tmp/.cache ${GOLANGCI_LINT_IMAGE} golangci-lint

SPEC_BASE_DIR=spec/services
TEMPLATE_BASE_DIR=templates/services
CODE_BASE_DIR=services

# Each service has a settings file at config/services/<service>.mk.
# The per-service targets read it when you set "service". For example: make service=fabricv4 generate
SERVICE_CONFIG_DIR=config/services
SERVICES := $(sort $(patsubst $(SERVICE_CONFIG_DIR)/%.mk,%,$(wildcard $(SERVICE_CONFIG_DIR)/*.mk)))

# These targets need a service. The guard below stops the run before any recipe starts
# when "service" is empty, unset or unknown. Without it, an empty name makes
# "clean" run "rm -rf services/" and delete the generated code of every service.
SERVICE_TARGETS := all fetch patch patch-post generate clean codegen validate build-examples
NEEDS_SERVICE := $(filter $(SERVICE_TARGETS),$(MAKECMDGOALS))

# Keep onboard-service as the default target, because the directory rules below come first.
.DEFAULT_GOAL := onboard-service

ifneq ($(NEEDS_SERVICE),)
  ifeq ($(strip $(service)),)
    $(error service is not set. Usage: make service=<name> <target>. Known services: $(SERVICES))
  endif
  ifneq ($(findstring /,$(service)),)
    $(error Invalid service '$(service)'. The name must not contain '/')
  endif
  ifeq ($(wildcard $(SERVICE_CONFIG_DIR)/$(service).mk),)
    $(error Unknown service '$(service)'. File $(SERVICE_CONFIG_DIR)/$(service).mk does not exist. Known services: $(SERVICES))
  endif

  # Settings from the service file:
  #   SPEC_URL                      required. URL of the OpenAPI spec file.
  #   EXAMPLE_FOLDERS               example directories that build-examples builds.
  #   SPEC_FILE                     local file name of the spec. Default: openapi.yaml.
  #   CODEGEN_EXTRA_ARGS            extra arguments for openapi-generator.
  #   SPEC_FETCH_DISABLED_REASON    when set, the fetch target fails and prints this text.
  include $(SERVICE_CONFIG_DIR)/$(service).mk

  ifeq ($(strip $(SPEC_URL)),)
    $(error $(SERVICE_CONFIG_DIR)/$(service).mk does not set SPEC_URL)
  endif

  # Only eiav2 sets SPEC_FILE. Remove this default and the setting when eiav2 is replaced.
  SPEC_FILE ?= openapi.yaml

  PACKAGE_NAME=${service}
  CODE_DIR=${CODE_BASE_DIR}/${PACKAGE_NAME}
  TEMPLATE_DIR=${TEMPLATE_BASE_DIR}/${PACKAGE_NAME}
  SPEC_FETCHED_DIR=${SPEC_BASE_DIR}/${PACKAGE_NAME}/oas3.fetched
  SPEC_PATCH_DIR=${SPEC_BASE_DIR}/${PACKAGE_NAME}/patches
  SPEC_PATCHED_DIR=${SPEC_BASE_DIR}/${PACKAGE_NAME}/oas3.patched

  # Older services keep spec patches. Code generation then uses the patched spec.
  # A service without spec patches uses the fetched spec directly.
  SPEC_PATCH_FILES := $(shell find ${SPEC_PATCH_DIR} -name '*.patch' 2>/dev/null | sort -n)
  ifneq ($(strip $(SPEC_PATCH_FILES)),)
    SPEC_INPUT_DIR=${SPEC_PATCHED_DIR}
  else
    SPEC_INPUT_DIR=${SPEC_FETCHED_DIR}
  endif

  # Targets that write into a directory list it as an order-only prerequisite (after "|").
  # Make creates the directory when it is missing and ignores its modification time.
  # CODE_DIR is not listed: openapi-generator creates it, and "clean" deletes it.
  fetch: | ${SPEC_FETCHED_DIR}
  codegen: | ${TEMPLATE_DIR}

${SPEC_FETCHED_DIR} ${TEMPLATE_DIR}:
	mkdir -p $@
endif

onboard-service:
	script/onboard_service.sh

all: pull fetch patch generate stage

generate: clean codegen patch-post mod fmt test

pull:
	${CRI} pull ${OPENAPI_IMAGE}

fetch:
ifdef SPEC_FETCH_DISABLED_REASON
	@echo "Cannot fetch the ${PACKAGE_NAME} spec: ${SPEC_FETCH_DISABLED_REASON}" >&2; exit 1
else
	curl --fail --show-error -o ${SPEC_FETCHED_DIR}/${SPEC_FILE} ${SPEC_URL}
endif

patch:
ifneq ($(strip $(SPEC_PATCH_FILES)),)
	rm -rf ${SPEC_PATCHED_DIR}
	cp -r ${SPEC_FETCHED_DIR} ${SPEC_PATCHED_DIR}

	status=0; \
	for diff in ${SPEC_PATCH_FILES}; do \
		patch --no-backup-if-mismatch -N -t -p1 -i $$diff || status=1; \
	done; \
	exit $$status
else
	@echo "Spec patching is no longer supported. Code generation uses the fetched spec."
	@echo "This target will be removed after all existing spec patches are cleaned up."
endif

patch-post:
	# patch is idempotent, always starting with the generated files
	for diff in $(shell find patches/services/${PACKAGE_NAME} -name \*.patch 2>/dev/null | sort -n); do \
		patch --no-backup-if-mismatch -N -t -p1 -i $$diff; \
	done

clean:
	rm -rf $(CODE_DIR)

codegen:
	${OPENAPI_GENERATOR} generate -g go \
		--package-name ${PACKAGE_NAME} \
		${CODEGEN_EXTRA_ARGS} \
		--http-user-agent "${USER_AGENT}" \
		-p packageVersion=${PACKAGE_VERSION} \
		--git-user-id ${GIT_ORG} \
		--git-repo-id ${GIT_REPO}/services \
		-c config/openapi-generator.json \
		-t ${TEMPLATE_DIR} \
		-o ${CODE_DIR} \
		-i ${SPEC_INPUT_DIR}/${SPEC_FILE}

validate:
	${OPENAPI_GENERATOR} validate \
		--recommend \
		-i ${SPEC_INPUT_DIR}/${SPEC_FILE}

build-examples:
	@for dir in $(EXAMPLE_FOLDERS); do \
		echo "-- Building binary in example directory [examples/services/$(PACKAGE_NAME)/$$dir]" ; \
		( cd examples/services/$(PACKAGE_NAME)/$$dir && go build . ); \
	done

# Run a target for every service. patch-all runs all services and then reports a failure.
patch-all:
	status=0; \
	for s in $(SERVICES); do \
		$(MAKE) --no-print-directory service=$$s patch || status=1; \
	done; \
	exit $$status

generate-all:
	for s in $(SERVICES); do \
		$(MAKE) --no-print-directory service=$$s generate || exit 1; \
	done

build-examples-all:
	for s in $(SERVICES); do \
		$(MAKE) --no-print-directory service=$$s build-examples || exit 1; \
	done
	@echo
	@echo "All example binaries built successfully."
	@echo

mod:
	${GO_CMD} go mod tidy

test:
	${GO_CMD} go test -v ./...

lint:
	${GOLANGCI_LINT} run -v

fmt:
	${GO_CMD} go run mvdan.cc/gofumpt@v0.3.1 -l -w .

stage:
	test -d .git && git add --intent-to-add .
