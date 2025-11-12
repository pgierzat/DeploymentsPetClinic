#!/bin/bash
set -euxo pipefail

if [ "$#" -ne 5 ]; then
  echo "Usage: $0 SERVER_PORT DATABASE_ADDRESS DATABASE_PORT DATABASE_USER DATABASE_PASSWORD" >&2
  exit 1
fi

MARKER="/var/local/petclinic_backend.ok"
SERVER_PORT="$1"
DATABASE_ADDRESS="$2"
DATABASE_PORT="$3"
DATABASE_USER="$4"
DATABASE_PASSWORD="$5"

sudo apt-get update
sudo apt-get install -y openjdk-17-jdk git curl

export HOME=/root
WORKDIR="$HOME/petclinic-backend"
mkdir -p "$WORKDIR"
cd "$WORKDIR"

if [ ! -d spring-petclinic-rest ]; then
  git clone https://github.com/spring-petclinic/spring-petclinic-rest.git
fi

SPRING_CONFIG_URL="https://raw.githubusercontent.com/bartlomiejkrawczyk/WUS-22Z/master/lab_1/scripts/rest/application.properties"
SERVER_CONFIG="$WORKDIR/spring-petclinic-rest/src/main/resources/application.properties"
curl -fsSL "$SPRING_CONFIG_URL" -o "$SERVER_CONFIG"

sed -i "s/SERVER_PORT/$SERVER_PORT/g" "$SERVER_CONFIG"
sed -i "s/DATABASE_ADDRESS/$DATABASE_ADDRESS/g" "$SERVER_CONFIG"
sed -i "s/DATABASE_PORT/$DATABASE_PORT/g" "$SERVER_CONFIG"
sed -i "s/DATABASE_USER/$DATABASE_USER/g" "$SERVER_CONFIG"
sed -i "s/DATABASE_PASSWORD/$DATABASE_PASSWORD/g" "$SERVER_CONFIG"

# Jednostka systemd dla backendu (uruchamiamy spring-boot:run)
sudo tee /etc/systemd/system/petclinic-backend.service >/dev/null <<EOF
[Unit]
Description=Petclinic Spring REST Backend
After=network-online.target mysql.service

[Service]
Type=simple
User=root
WorkingDirectory=$WORKDIR/spring-petclinic-rest
ExecStart=/bin/bash -lc './mvnw -q -DskipTests spring-boot:run'
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now petclinic-backend
sudo systemctl status petclinic-backend --no-pager || true

sudo mkdir -p /var/local
echo ok | sudo tee "$MARKER" >/dev/null
echo DONE
