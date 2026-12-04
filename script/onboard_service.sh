#!/bin/bash
# Onboard a new service to the SDK.
#
# Usage: script/onboard_service.sh [<service> [<spec-url>]]
#
#   service   short lowercase name, used as the Go package name (for example fabricv4)
#   spec-url  URL of the OpenAPI spec. The script asks for any argument that is missing.
#
# Set SKIP_GENERATE=1 to create the settings file only. The script then does not fetch
# the spec or generate code. Run "make service=<service> fetch patch generate" afterwards.

set -eu


service_name=${1:-}
if [ -z "$service_name" ]; then
  echo "What service are you onboarding?"
  read -r service_name
fi
service_name=$(echo "$service_name" | tr '[:upper:]' '[:lower:]')
if ! [[ $service_name =~ ^[a-z0-9]+$ ]]; then
  echo "Invalid service name '${service_name}': use lowercase letters and digits only" >&2
  exit 1
fi
config_file="config/services/${service_name}.mk"
test ! -f "$config_file" || { echo "${service_name} already onboarded" >&2; exit 1; }

spec_url=${2:-}
if [ -z "$spec_url" ]; then
  echo "What is the URL for the OpenAPI spec for ${service_name}?"
  read -r spec_url
fi
# The URL goes into a Makefile. Allow only characters that Make does not treat as special
# (no "$", "#", spaces or query strings).
if ! [[ $spec_url =~ ^https?://[A-Za-z0-9._~/-]+$ ]]; then
  echo "Invalid spec URL '${spec_url}': use an http(s) URL with letters, digits and . _ ~ / - only" >&2
  exit 1
fi

# The Makefile creates the other directories (spec, templates) when a target needs them.
mkdir -p config/services
printf '%s\n' \
  "# Settings for the ${service_name} service. The root Makefile reads this file: make service=${service_name} <target>" \
  "SPEC_URL:=${spec_url}" \
  "EXAMPLE_FOLDERS:=" > "$config_file"

if [ "${SKIP_GENERATE:-0}" != "1" ]; then
  make service="${service_name}" all
fi
