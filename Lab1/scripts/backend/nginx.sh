#!/bin/bash
set -euxo pipefail

validate_args() {
  if [ "$#" -ne 5 ]; then
    echo "Usage: $0 NGINX_PORT READ_SERVER_ADDRESS READ_SERVER_PORT WRITE_SERVER_ADDRESS WRITE_SERVER_PORT" >&2
    exit 1
  fi
}
install_nginx() {
  sudo apt-get update
  sudo apt-get install -y nginx
}
render_conf() {
  local port="$1" r_addr="$2" r_port="$3" w_addr="$4" w_port="$5"
  sudo tee /etc/nginx/conf.d/lb.conf >/dev/null <<EOF
map \$request_method \$upstream_location {
  GET     $r_addr:$r_port;
  default $w_addr:$w_port;
}
server {
  listen $port;
  location /petclinic/api/ {
    proxy_pass http://\$upstream_location;
    include proxy_params;
  }
}
EOF
}
restart_nginx() { sudo systemctl restart nginx.service; }

main() {
  validate_args "$@"
  install_nginx
  render_conf "$@"
  restart_nginx
  echo DONE
}
main "$@"
