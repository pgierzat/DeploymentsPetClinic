#!/bin/bash
# scripts/frontend/petclinic_front.sh
# Usage: SERVER_IP SERVER_PORT FRONT_PORT
# - FAST_DEV=1 (domyślnie) uruchamia Angular dev server (szybko)
# - FAST_DEV=0 buduje prod i serwuje przez Nginx (stabilniej)

set -euxo pipefail

if [ "$#" -ne 3 ]; then
  echo "Usage: $0 SERVER_IP SERVER_PORT FRONT_PORT" >&2
  exit 1
fi

SERVER_IP="$1"
SERVER_PORT="$2"
FRONT_PORT="$3"
FAST_DEV="${FAST_DEV:-1}"   # 1 = dev (szybko), 0 = prod+nginx

MARKER="/var/local/petclinic_front.ok"

export HOME=/root
export NVM_DIR="$HOME/.nvm"

ensure_base() {
  sudo apt-get update -y
  sudo apt-get install -y curl git npm
  if ! command -v nginx >/dev/null 2>&1; then
    sudo apt-get install -y nginx
  fi

  # NVM + Node LTS (pewne środowisko)
  if [ ! -d "$NVM_DIR" ]; then
    curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.39.7/install.sh | bash
  fi
  # shellcheck disable=SC1091
  . "$NVM_DIR/nvm.sh"
  nvm install --lts
  nvm use --lts
}

fetch_front() {
  local workdir="$HOME/petclinic-front"
  mkdir -p "$workdir"
  cd "$workdir"
  if [ ! -d spring-petclinic-angular ]; then
    git clone https://github.com/spring-petclinic/spring-petclinic-angular.git
  fi
  cd spring-petclinic-angular

  # Ustaw backend API URL w envach (spójność, nawet jeśli w DEV proxy nie używamy)
  sed -i "s#http://localhost:9966/petclinic/api/#http://$SERVER_IP:$SERVER_PORT/petclinic/api/#g" \
    src/environments/environment.ts src/environments/environment.prod.ts || true
  sed -i "s/localhost/$SERVER_IP/g" src/environments/environment.ts src/environments/environment.prod.ts || true
  sed -i "s/9966/$SERVER_PORT/g"    src/environments/environment.ts src/environments/environment.prod.ts || true

  # *** KLUCZ: zainstaluj zależności zanim odpalimy ng serve ***
  npm set fund false; npm set audit false
  npm ci --no-audit --no-fund --loglevel=error || npm install --no-audit --no-fund --legacy-peer-deps --loglevel=error
  npx ng analytics off || true
}

install_dev_unit() {
  local workdir="$HOME/petclinic-front/spring-petclinic-angular"
  sudo tee /etc/systemd/system/petclinic-front.service >/dev/null <<EOF
[Unit]
Description=Petclinic Angular (DEV)
After=network-online.target

[Service]
Type=simple
User=root
Environment=HOME=/root
Environment=NVM_DIR=/root/.nvm
WorkingDirectory=$workdir
ExecStart=/bin/bash -lc '. \$NVM_DIR/nvm.sh && nvm use --lts >/dev/null && npm i -g @angular/cli@latest && ng serve --host 0.0.0.0 --port $FRONT_PORT --disable-host-check'
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
  sudo systemctl daemon-reload
  sudo systemctl enable --now petclinic-front
  sudo systemctl status petclinic-front --no-pager || true
}

install_prod_nginx() {
  local workdir="$HOME/petclinic-front/spring-petclinic-angular"
  cd "$workdir"

  # Build prod (po npm ci już wykonanym)
  npm run -s build -- --configuration=production || npm run -s build -- --prod

  local dist_dir="$workdir/dist/spring-petclinic-angular"
  sudo tee /etc/nginx/sites-available/petclinic >/dev/null <<NG
server {
    listen $FRONT_PORT;
    server_name _;

    # Statyczny build Angular
    root $dist_dir;
    index index.html;

    # Reverse proxy do backendu
    location /petclinic/api/ {
        proxy_pass http://$SERVER_IP:$SERVER_PORT/petclinic/api/;
        proxy_http_version 1.1;
        proxy_set_header   Host \$host;
        proxy_set_header   X-Real-IP \$remote_addr;
        proxy_set_header   X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header   X-Forwarded-Proto \$scheme;
    }

    # SPA fallback
    location / {
        try_files \$uri \$uri/ /index.html;
    }
}
NG

  sudo ln -sf /etc/nginx/sites-available/petclinic /etc/nginx/sites-enabled/petclinic
  # wyłącz default, jeśli nasłuchuje na tym samym porcie
  sudo sed -i "s/listen 80 default_server;/# listen 80 default_server;/" /etc/nginx/sites-available/default || true
  sudo sed -i "s/listen \[::]:80 default_server;/# listen \[::]:80 default_server;/" /etc/nginx/sites-available/default || true

  sudo nginx -t
  sudo systemctl enable --now nginx
  sudo systemctl restart nginx
}

# -------------------- MAIN --------------------
ensure_base

if [ -f "$MARKER" ]; then
  # idempotencja: tylko upewnij się, że serwisy chodzą
  if [ "$FAST_DEV" = "1" ]; then
    sudo systemctl enable --now petclinic-front || true
  else
    sudo systemctl enable --now nginx || true
  fi
  exit 0
fi

fetch_front

if [ "$FAST_DEV" = "1" ]; then
  install_dev_unit
else
  install_prod_nginx
fi

sudo mkdir -p /var/local
echo ok | sudo tee "$MARKER" >/dev/null
echo "DONE"
