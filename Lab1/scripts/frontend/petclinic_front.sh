#!/bin/bash
set -euxo pipefail

require_args() {
  if [ "$#" -ne 3 ]; then
    echo "Usage: $0 SERVER_IP SERVER_PORT FRONT_PORT" >&2
    exit 1
  fi
}
env_setup() {
  export HOME=/root
  export NVM_DIR="$HOME/.nvm"
}
install_node_stack() {
  sudo apt-get update -y
  sudo apt-get install -y curl git npm
  if [ ! -d "$NVM_DIR" ]; then
    curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.39.7/install.sh | bash
  fi
  . "$NVM_DIR/nvm.sh"
  nvm install --lts
  nvm use --lts
  npm i -g @angular/cli@latest
}
sync_frontend_repo() {
  local workdir="$HOME/petclinic-front"
  mkdir -p "$workdir"
  cd "$workdir"
  [ -d spring-petclinic-angular ] || git clone https://github.com/spring-petclinic/spring-petclinic-angular.git
  cd spring-petclinic-angular
  sed -i "s#REST_API_URL: 'http://localhost:9966/petclinic/api/'#REST_API_URL: '/petclinic/api/'#g" src/environments/environment.ts  || true
  sed -i "s#REST_API_URL: 'http://localhost:9966/petclinic/api/'#REST_API_URL: '/petclinic/api/'#g" src/environments/environment.prod.ts || true
  npm set fund false
  npm set audit false
  npm ci --no-audit --no-fund --loglevel=error || npm install --no-audit --no-fund --legacy-peer-deps --loglevel=error
  npx ng analytics off || true
}
write_proxy() {
  local srv="$1" sport="$2"
  cat > proxy.conf.json <<JSON
{
  "/petclinic/api/**": {
    "target": "http://$srv:$sport",
    "secure": false,
    "changeOrigin": true,
    "logLevel": "info"
  }
}
JSON
}
install_service() {
  local front_port="$1"
  local workdir="$HOME/petclinic-front/spring-petclinic-angular"
  sudo tee /etc/systemd/system/petclinic-front.service >/dev/null <<EOF
[Unit]
Description=Petclinic Angular DEV
After=network-online.target
[Service]
Type=simple
User=root
Environment=HOME=/root
Environment=NVM_DIR=/root/.nvm
WorkingDirectory=$workdir
ExecStart=/bin/bash -lc '. \$NVM_DIR/nvm.sh && nvm use --lts >/dev/null && npm i -g @angular/cli@latest && ng serve --host 0.0.0.0 --port $front_port --disable-host-check --proxy-config proxy.conf.json'
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
  sudo systemctl daemon-reload
  sudo systemctl enable --now petclinic-front
  sudo systemctl status petclinic-front --no-pager || true
}
mark_done() {
  sudo mkdir -p /var/local
  echo ok | sudo tee /var/local/petclinic_front_dev.ok >/dev/null
  echo DONE
}
main() {
  require_args "$@"
  env_setup
  install_node_stack
  sync_frontend_repo
  write_proxy "$1" "$2"
  install_service "$3"
  mark_done
}
main "$@"
