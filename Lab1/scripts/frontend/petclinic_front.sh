#!/bin/bash
set -euxo pipefail

# Usage: SERVER_IP SERVER_PORT FRONT_PORT
if [ "$#" -ne 3 ]; then
  echo "Usage: $0 SERVER_IP SERVER_PORT FRONT_PORT" >&2
  exit 1
fi

MARKER="/var/local/petclinic_front.ok"
SERVER_IP="$1"      # prywatny IP backendu (np. 10.0.2.10)
SERVER_PORT="$2"    # port backendu (np. 8080)
FRONT_PORT="$3"     # port frontu (np. 8080)

# --- pakiety bazowe ---
sudo apt-get update -y
sudo apt-get install -y curl git npm nginx

# Wyłącz (stare) serwowanie przez angular-http-server, jeśli istnieje
sudo systemctl disable --now petclinic-front || true
sudo rm -f /etc/systemd/system/petclinic-front.service || true

# --- NVM + Node ---
export HOME=/root
export NVM_DIR="$HOME/.nvm"
if [ ! -d "$NVM_DIR" ]; then
  curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.39.7/install.sh | bash
fi
# shellcheck disable=SC1091
. "$NVM_DIR/nvm.sh"

# PIN_NODE (opcjonalnie) np. 18.x; domyślnie LTS
set +u
if [ -n "${PIN_NODE:-}" ]; then
  nvm install "$PIN_NODE"
  nvm use "$PIN_NODE"
else
  nvm install --lts
  nvm use --lts
fi
set -u

# --- Źródła frontu ---
WORKDIR="$HOME/petclinic-front"
mkdir -p "$WORKDIR"
cd "$WORKDIR"

if [ ! -d spring-petclinic-angular ]; then
  git clone https://github.com/spring-petclinic/spring-petclinic-angular.git
fi
cd spring-petclinic-angular

# Podmiana endpointu backendu w artefakcie (nie będzie użyte przez przeglądarkę,
# ale zostawiamy spójnie; ruch i tak proxujemy przez Nginx na tym samym hoście)
sed -i "s#http://localhost:9966/petclinic/api/#http://$SERVER_IP:$SERVER_PORT/petclinic/api/#g" \
  src/environments/environment.ts src/environments/environment.prod.ts || true
sed -i "s/localhost/$SERVER_IP/g" src/environments/environment.ts src/environments/environment.prod.ts || true
sed -i "s/9966/$SERVER_PORT/g"    src/environments/environment.ts src/environments/environment.prod.ts || true

# Instalacje NPM – szybciej/bez audytu
npm set fund false; npm set audit false
npm ci --no-audit --no-fund --loglevel=error || npm install --no-audit --no-fund --loglevel=error
npx ng analytics off || true

# Build produkcyjny
npm run -s build -- --configuration=production || npm run -s build -- --prod

# --- Konfiguracja Nginx: serwowanie statyków + reverse proxy /petclinic/api/ ---
DIST_DIR="$WORKDIR/spring-petclinic-angular/dist/spring-petclinic-angular"
SITE_FILE="/etc/nginx/sites-available/petclinic"

sudo tee "$SITE_FILE" >/dev/null <<NG
server {
    listen $FRONT_PORT;
    server_name _;

    # Statyczny frontend (Angular build)
    root $DIST_DIR;
    index index.html;

    # API: reverse proxy do backendu wewnątrz VNet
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

sudo ln -sf "$SITE_FILE" /etc/nginx/sites-enabled/petclinic
# Upewnij się, że nie ma konfliktu defaultu na tym samym porcie
sudo sed -i "s/listen 80 default_server;/# listen 80 default_server;/" /etc/nginx/sites-available/default || true
sudo sed -i "s/listen \[::]:80 default_server;/# listen \[::]:80 default_server;/" /etc/nginx/sites-available/default || true

sudo nginx -t
sudo systemctl enable --now nginx
sudo systemctl restart nginx

# --- marker idempotencji ---
sudo mkdir -p /var/local
echo ok | sudo tee "$MARKER" >/dev/null
echo DONE
