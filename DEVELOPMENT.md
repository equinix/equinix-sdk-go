# Development

## Repository Contents

- `Makefile` includes tasks to generate and validate the full SDK, to onboard a new service to the SDK, and to generate and validate a single service. Set `service=<service>` to run a task for a single service.
- `config/services/<service>.mk` includes the settings of a single service: the spec URL, the example folders, and optional settings such as generator arguments
- `spec/services/<service>/oas3.fetched` a directory of the latest fetched OpenAPI spec for a single service
- `spec/services/<service>/oas3.patched` a directory of the latest patched OpenAPI spec for a single service (only for services onboarded before spec patching was removed)
- `spec/services/<service>/patches/*.patch` patch files to apply against the fetched OpenAPI spec for a single service (only for services onboarded before spec patching was removed)
- `examples/` hand crafted examples to demonstrate usage
- `services/<service>` generated Go client for a single service

## Optional: customize how Makefile runs Docker containers

If need to change how the `make` tasks run the containers used in this repo, you can use the `DOCKER_EXTRA_ARGS` environment variable that the Make tasks will pass to the `docker` CLI.

For example, if you have custom CA certificates on your host machine that you want to use inside the containers, you can run the following commands before executing any `make` tasks:

### macOS

```bash
# Make a certificate directory that is not inside any git repo
export CUSTOM_CERT_DIR="${HOME}/.certs"
export CA_FILE_NAME="ca-certificates.crt"
mkdir -p ${CUSTOM_CERT_DIR}

# Export CA certificates from system keychain into certificate directory
security export -t certs -f pemseq -k /System/Library/Keychains/SystemRootCertificates.keychain -o ${CUSTOM_CERT_DIR}/${CA_FILE_NAME}
# Append CA certificates from user keychain into CA file created above
security export -t certs -f pemseq -k /Library/Keychains/System.keychain >> $CUSTOM_CERT_DIR/${CA_FILE_NAME}

export DOCKER_EXTRA_ARGS="-v $(realpath ${CUSTOM_CERT_DIR}):/etc/ssl/certs"

# Run `make` tasks as documented below
```

### Windows

TBD

### Linux

TBD

## Build

To build the full SDK, run `make generate-all`.

To build the client for a single service, run `make service=<service> generate`.  The task stops with an error when `service` is empty or unknown.

## Onboard a new service

### Automatic sync with the API catalog

The SDK follows the [Equinix API catalog](https://docs.equinix.com/.well-known/api-catalog) (RFC 9727).  The `Sync SDK with API catalog` workflow runs on weekdays.  You can also run it from the Actions page.  For every catalog entry whose anchor is `https://docs.equinix.com/api-catalog/<name>/`, the workflow starts one parallel job:

- If `config/services/<name>.mk` does not exist, the job onboards the API.  It runs `make onboard-service` with the spec URL from the catalog, and then runs `make service=<name> fetch patch generate`.  Then it opens a PR.
- If `config/services/<name>.mk` exists, the job syncs the API.  It runs `make service=<name> fetch patch generate`, and then opens a PR if anything changed.

Each make target runs in its own workflow step.  A PR is a draft if the spec patch (for older APIs) or the code generation fails, and the PR comment names the step that failed.  If the scaffolding or the spec fetch fails, the job fails and no PR opens.  If an API already has an open PR from a previous run, the job refreshes that PR with the current catalog spec.  The job changes the PR branch only when the generated result differs.  The job skips the API when a person added commits to the PR branch, so that it does not overwrite manual fixes.  The draft status of an existing PR does not change.  A person must change it.  It never removes an API that is in the SDK but not in the catalog.  It only reports that API in the run log.

Run `script/plan_catalog_sync.sh` locally to preview the work.

### Manual onboarding

To add support for a new Equinix service to this SDK, you first need to publish a valid, complete OpenAPI spec for that service.  Once the OpenAPI spec is published:

1. Choose a name for the service
    - The name should start with a lower-case letter and have only lower-case letters and digits; we recommend basing the name on the API URL.  For example, given a service `api.equinix.com/mysvc/v9`, a good service name would be `mysvcv9`
2. Find the URL to the OpenAPI spec for the service
    - The OpenAPI spec must be served on a URL that is publicly available and does not require authentication
3. Run `make onboard-service service=<service> spec_url=<url>`, where `<service>` is the name from (1) and `<url>` is the URL from (2)
4. Run `make service=<service> all` to download the spec and generate the initial client

Step 3 creates a new file `config/services/<service>.mk`.

If initial generation fails, you may need to add custom templates (in `templates/services/<service>/`) or output patches (`patches/services/<service>/*.patch`) for your service.  Create these directories when you need them.  Do not patch the spec for a new service.  Ask the API owner to fix the published spec.

## Adding custom openapi-generator templates for a service

This repo uses [`openapi-generator`](https://github.com/OpenAPITools/openapi-generator) to generate Go code.  When necessary, we can provide custom templates to the generator in order to change the generated code.

Onboarding does not create a template directory.  To modify generated code, create `templates/services/<service>/` and put a custom template in it.  The generate step merges the common templates in `templates/` with the files in `templates/services/<service>/`.  A file in the service directory replaces the common template with the same relative path.  The generator uses its built-in templates for any file that is in neither place.  The merged templates are in `build/templates/<service>`.  The repo does not commit that directory.  Templates that are known to the generator can be seen here: https://github.com/OpenAPITools/openapi-generator/tree/master/modules/openapi-generator/src/main/resources/go

Before adding custom templates for a service, review [the `openapi-generator` docs for templating](https://openapi-generator.tech/docs/templating).

## Patch the OpenAPI spec for a service

This section applies only to services that were onboarded before spec patching was removed (those with spec patches in `spec/services/<service>/patches/`).  New services generate code directly from the fetched spec.  Their `patch` target only prints a message, and it will be removed after all existing spec patches are cleaned up.  Do not add spec patches for them.  If generated code needs a fix that a spec change cannot give, use an output patch in `patches/services/<service>/`.

While we aim to publish OpenAPI specs that can be used as-is for code generation, we sometimes need to make changes to a service's spec within the SDK in order to address language-specific concerns or work around an issue while waiting for a long-term fix.  When necessary, you can patch the spec for a single service as follows:

1. Make changes in ``spec/services/<service>/oas3.patched/`` dir.
2. Create a patch file from the modified spec dir:
   ```
   git diff spec/services/<service>/oas3.patched > spec/services/<service>/patches/<patchfilename>
   cd ..
   ```
3. ``patchfilename`` should be in format: ``<patch_index>-<short_patch_decription_or_identifier>.patch``
4. Run ``make service=<service> patch`` to reapply the changes to the fetched OpenAPI spec and confirm that the patched spec includes the expected changes
5. Run `make service=<service> generate` to regenerate the code using the patched spec and confirm that the code generates successfully and works as expected

## Update the OpenAPI spec for a service

The steps below may vary by service, depending on decisions made by the CODEOWNERS for that service, but by default the process for pulling in the latest OpenAPI specification for a service and regenerating the code is:

1. Publish the updated OpenAPI specification (that happens outside of this repository)
2. If necessary, update `SPEC_URL` to match the URL where the updated OpenAPI specification is published
3. Go to the [Actions page](https://github.com/equinix/equinix-sdk-go/actions) and click the `Sync SDK with API catalog` workflow.  This workflow also runs on weekdays, so you can wait for the next run instead.
4. Click the gray `Run workflow` button, check that `main` is selected in the popup, and then click the green `Run workflow` button in the popup to run the sync workflow
5. The sync workflow will open a Pull Request (PR) that includes the OpenAPI specification updates as well as any code changes caused by the update.

The sync workflow covers only the APIs that are in the API catalog.  For a service that is not in the catalog, run `make service=<service> fetch patch generate` locally and open a PR with the changes.

After merging your service changes you can release a new version of this SDK that includes your updates.

## Release the SDK

This SDK uses a Semantic Release action to automatically determine the next release version based on Conventional Commit tags in commit messages.  There is a push-button workflow for releasing the SDK after changes are made:

1. Navigate to the [Release workflow](https://github.com/equinix/equinix-sdk-go/actions/workflows/release.yaml).
2. Click the gray `Run workflow` button, check that `main` is selected in the popup, and then click the green `Run workflow` button in the popup to run the sync workflow

The release workflow will determine the next version, regenerate the code with the updated version number, and create a [GitHub Release](https://github.com/equinix/equinix-sdk-go/releases).
