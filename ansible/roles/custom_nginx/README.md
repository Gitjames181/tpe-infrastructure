# custom_nginx role

This role installs a custom nginx package artifact from a remote internet URL and ensures the system nginx service is enabled.

Supported artifact formats:

- Direct .deb URL
- .tar.gz containing a .deb package

This role also deploys internal .tpe ingress vhosts on compute/database nodes and generates a local self-signed certificate for internal TLS termination.

## Variables

- custom_nginx_package_url: URL to a remote .deb package (required)
- custom_nginx_extract_dir: extraction directory used when artifact is a tarball
- custom_nginx_package_name: package name to check/install
- custom_nginx_package_tmp_path: temporary destination for the downloaded package
- custom_nginx_service_name: service name to manage (default: nginx)
- custom_nginx_internal_cert_dir: directory for internal TLS certificate
- custom_nginx_internal_cert_name: internal TLS certificate/key basename

## Example

Set this in inventory or group vars:

```yaml
custom_nginx_package_url: https://raw.githubusercontent.com/Gitjames181/tpe-nginx-artefact/master/nginx-modsecurity-quic_1.0.0_amd64.deb
custom_nginx_package_name: tpe-nginx
```
