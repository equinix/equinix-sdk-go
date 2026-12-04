# Settings for the orderhistoryv1 service. The root Makefile reads this file: make service=orderhistoryv1 <target>
SPEC_URL:=https://docs.equinix.com/api-catalog/orderhistoryv1/openapi.yaml
# FIXME: the weird thing of orderhistoryv1 is that even if the OpenAPI file ends with .yaml, it's actually a JSON file
# (strictly speaking YAML is a superset of JSON but still the JSON syntax inside a .yaml file may sound confusing)
EXAMPLE_FOLDERS:=get_all_orders
