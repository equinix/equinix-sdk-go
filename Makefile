.PHONY: update-examples build-examples-all all pull fetch patch generate generate-service generate-all clean codegen validate build-examples mod docs move-other patch-post fmt test stage

CURRENT_UID := $(shell id -u)
CURRENT_GID := $(shell id -g)

GIT_ORG=equinix
GIT_REPO=equinix-sdk-go
PACKAGE_VERSION=$(shell cat version)
USER_AGENT=${GIT_REPO}/${PACKAGE_VERSION}

OPENAPI_IMAGE_TAG=v7.22.0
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
# Common templates are in TEMPLATE_BASE_DIR. A service in SERVICES_WITH_TEMPLATES can replace a
# common template with a file of the same relative path in TEMPLATE_SERVICE_BASE_DIR/<service>/.
# Code generation merges both into a temporary directory for each service, and the generator reads
# that directory. Do not add services to this list. New services must use the common templates.
SERVICES_WITH_TEMPLATES=eiav2 fabricv4
TEMPLATE_BASE_DIR=templates
TEMPLATE_SERVICE_BASE_DIR=templates/services
TEMPLATE_BUILD_DIR=build/templates
CODE_BASE_DIR=services

# Each service has a settings file at config/services/<service>.mk.
# The per-service targets read it when you set "service". For example: make service=fabricv4 generate
SERVICE_CONFIG_DIR=config/services
SERVICES := $(sort $(patsubst $(SERVICE_CONFIG_DIR)/%.mk,%,$(wildcard $(SERVICE_CONFIG_DIR)/*.mk)))

# These targets need a service. The guard below stops the run before any recipe starts
# when "service" is empty, unset or unknown. Without it, an empty name makes
# "clean" run "rm -rf services/" and delete the generated code of every service.
SERVICE_TARGETS := all fetch patch patch-post generate generate-service clean codegen validate build-examples
NEEDS_SERVICE := $(filter $(SERVICE_TARGETS),$(MAKECMDGOALS))

# Keep onboard-service as the default target, because the directory rules below come first.
# Plain "make" then prints how to onboard a service.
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

  # The fetch recipe reads the URL from the environment, so that the shell never parses it.
  export SPEC_URL

  PACKAGE_NAME=${service}
  CODE_DIR=${CODE_BASE_DIR}/${PACKAGE_NAME}
  SERVICE_TEMPLATE_DIR=${TEMPLATE_SERVICE_BASE_DIR}/${PACKAGE_NAME}
  ifneq ($(wildcard $(SERVICE_TEMPLATE_DIR)),)
    ifeq ($(filter $(service),$(SERVICES_WITH_TEMPLATES)),)
      $(error Service-specific templates are not supported for '$(service)'. Add common templates to $(TEMPLATE_BASE_DIR) instead)
    endif
  endif
  MERGED_TEMPLATE_DIR=${TEMPLATE_BUILD_DIR}/${PACKAGE_NAME}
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

${SPEC_FETCHED_DIR}:
	mkdir -p $@
endif

# Create the settings file for a new service:
#   make onboard-service service=<name> spec_url=<url>
# Then generate the client with: make service=<name> all
# The recipe reads the values from the environment. The target escapes "$" and "#" when it
# writes the URL, so that Make reads the URL back unchanged. Write a literal "$" as "$$" on the
# command line, as for any Make variable. The URL cannot contain a newline.
onboard-service:
	@set -eu; LC_ALL=C; export LC_ALL; \
	case "$${service:-}" in \
	  '') echo "The service name is missing. Usage: make onboard-service service=<name> spec_url=<url>" >&2; exit 1;; \
	  *[!a-z0-9]*|[0-9]*) \
	    echo "The service name '$$service' is not valid. Use a name that starts with a lowercase letter and has only lowercase letters and digits." >&2; exit 1;; \
	esac; \
	test -n "$${spec_url:-}" || { echo "The spec URL is missing. Usage: make onboard-service service=<name> spec_url=<url>" >&2; exit 1; }; \
	test "$$(printf '%s' "$$spec_url" | wc -l)" -eq 0 || { echo "spec_url must not contain a newline" >&2; exit 1; }; \
	config="$(SERVICE_CONFIG_DIR)/$$service.mk"; \
	test ! -f "$$config" || { echo "$$service is already onboarded" >&2; exit 1; }; \
	mkdir -p "$(SERVICE_CONFIG_DIR)"; \
	escaped=$$(printf '%s' "$$spec_url" | sed -e 's/\$$/$$$$/g' -e 's/#/\\#/g'); \
	printf '%s\n' \
	  "# Settings for the $$service service. The root Makefile reads this file: make service=$$service <target>" \
	  "SPEC_URL:=$$escaped" \
	  "EXAMPLE_FOLDERS:=" > "$$config"; \
	echo "Created $$config. Next: make service=$$service all"

all: pull fetch patch generate stage

# generate-service is the per-service part of generate. It touches only the service's own
# directory, so generate-all runs it for many services at the same time.
generate-service: clean codegen patch-post

generate: generate-service mod fmt test

pull:
	${CRI} pull ${OPENAPI_IMAGE}

fetch:
ifdef SPEC_FETCH_DISABLED_REASON
	@echo "Cannot fetch the ${PACKAGE_NAME} spec: ${SPEC_FETCH_DISABLED_REASON}" >&2; exit 1
else
	curl --fail --show-error -o ${SPEC_FETCHED_DIR}/${SPEC_FILE} "$$SPEC_URL"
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

# Build the template directory for the service: the common templates first, then the
# service-specific templates on top. A service file replaces the common file with the same path.
codegen:
	rm -rf ${MERGED_TEMPLATE_DIR}
	mkdir -p ${MERGED_TEMPLATE_DIR}
	find ${TEMPLATE_BASE_DIR} -mindepth 1 -maxdepth 1 ! -name services -exec cp -R {} ${MERGED_TEMPLATE_DIR}/ \;
	if [ -d ${SERVICE_TEMPLATE_DIR} ]; then cp -R ${SERVICE_TEMPLATE_DIR}/. ${MERGED_TEMPLATE_DIR}/; fi
	${OPENAPI_GENERATOR} generate -g go \
		--package-name ${PACKAGE_NAME} \
		${CODEGEN_EXTRA_ARGS} \
		--http-user-agent "${USER_AGENT}" \
		-p packageVersion=${PACKAGE_VERSION} \
		--git-user-id ${GIT_ORG} \
		--git-repo-id ${GIT_REPO}/services \
		-c config/openapi-generator.json \
		-t ${MERGED_TEMPLATE_DIR} \
		-o ${CODE_DIR} \
		-i ${SPEC_INPUT_DIR}/${SPEC_FILE}

validate:
	${OPENAPI_GENERATOR} validate \
		--recommend \
		-i ${SPEC_INPUT_DIR}/${SPEC_FILE}

build-examples:
	@for dir in $(EXAMPLE_FOLDERS); do \
		echo "-- Building binary in example directory [examples/services/$(PACKAGE_NAME)/$$dir]" ; \
		( cd examples/services/$(PACKAGE_NAME)/$$dir && go build -o /dev/null . ); \
	done

# Run a target for every service. patch-all runs all services and then reports a failure.
patch-all:
	status=0; \
	for s in $(SERVICES); do \
		$(MAKE) --no-print-directory service=$$s patch || status=1; \
	done; \
	exit $$status

# generate-all runs generate-service for every service, JOBS at a time. Then it runs mod, fmt and
# test one time for the whole module. These three steps cover every service, so running them
# once per service repeats the same work. Set JOBS=1 for a serial run.
JOBS ?= 4

generate-all:
	printf '%s\n' $(SERVICES) | xargs -P $(JOBS) -I{} $(MAKE) --no-print-directory service={} generate-service
	$(MAKE) --no-print-directory mod fmt test

build-examples-all:
	for s in $(SERVICES); do \
		$(MAKE) --no-print-directory service=$$s build-examples || exit 1; \
	done
	@echo
	@echo "All example binaries built successfully."
	@echo

# Pin every example's SDK requirement to the version in ./version. Examples
# build against the local checkout through their replace directive, so this
# only changes the version users see when they copy an example out of the repo.
# The release runs this before tagging, so example go.mod files match the tag.
update-examples:
	@for gomod in $$(find examples -name go.mod); do \
		dir=$$(dirname $$gomod); \
		echo "-- Setting equinix-sdk-go v$(PACKAGE_VERSION) in [$$dir]"; \
		( cd $$dir && go mod edit -require=github.com/equinix/equinix-sdk-go@v$(PACKAGE_VERSION) && go mod tidy ) || exit 1; \
	done

mod:
	${GO_CMD} go mod tidy

test:
	${GO_CMD} go test -v ./...

lint:
	${GOLANGCI_LINT} run -v

fmt:
	${GOLANGCI_LINT} fmt -v

stage:
	test -d .git && git add --intent-to-add .
