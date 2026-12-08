# Settings for the eiav2 service. The root Makefile reads this file: make service=eiav2 <target>
SPEC_URL:=https://api.swaggerhub.com/apis/equinix-api/Equinix_Internet_Access_API_v2/2.0/swagger.yaml
EXAMPLE_FOLDERS:=create_eia_service
# eiav2 keeps its original file name, which its spec patch names. Remove this line when eiav2 is replaced.
SPEC_FILE:=swagger.yaml
CODEGEN_EXTRA_ARGS:=--additional-properties=useOneOfDiscriminatorLookup=true
