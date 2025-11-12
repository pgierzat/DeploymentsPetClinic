#!/bin/bash
set -euxo pipefail

if [ "$#" -ne 7 ]; then
  echo "Usage: $0 SERVER_PORT DATABASE_MASTER_ADDRESS DATABASE_MASTER_PORT DATABASE_SLAVE_ADDRESS DATABASE_SLAVE_PORT DATABASE_USER DATABASE_PASSWORD" >&2
  exit 1
fi

MARKER="/var/local/petclinic_backend_repl.ok"
if [ -f "$MARKER" ]; then
  echo "[i] BACKEND-REPL już zdeployowany – pomijam."
  exit 0
fi

SERVER_PORT="$1"
DATABASE_MASTER_ADDRESS="$2"
DATABASE_MASTER_PORT="$3"
DATABASE_SLAVE_ADDRESS="$4"
DATABASE_SLAVE_PORT="$5"
DATABASE_USER="$6"
DATABASE_PASSWORD="$7"

SPRING_CONFIG="https://raw.githubusercontent.com/bartlomiejkrawczyk/WUS-22Z/master/lab_1/scripts/rest/application-replicaset.properties"
SERVER_CONFIG="./spring-petclinic-rest/src/main/resources/application.properties"

sudo apt-get update
sudo apt-get install -y openjdk-17-jdk git curl

WORKDIR="$HOME/petclinic-backend-repl"
mkdir -p "$WORKDIR"
cd "$WORKDIR"

if [ ! -d spring-petclinic-rest ]; then
  git clone https://github.com/spring-petclinic/spring-petclinic-rest.git
fi

wget -q "$SPRING_CONFIG" -O "$SERVER_CONFIG"

sed -i "s/SERVER_PORT/$SERVER_PORT/g" "$SERVER_CONFIG"
sed -i "s/DATABASE_MASTER_ADDRESS/$DATABASE_MASTER_ADDRESS/g" "$SERVER_CONFIG"
sed -i "s/DATABASE_MASTER_PORT/$DATABASE_MASTER_PORT/g" "$SERVER_CONFIG"
sed -i "s/DATABASE_SLAVE_ADDRESS/$DATABASE_SLAVE_ADDRESS/g" "$SERVER_CONFIG"
sed -i "s/DATABASE_SLAVE_PORT/$DATABASE_SLAVE_PORT/g" "$SERVER_CONFIG"
sed -i "s/DATABASE_USER/$DATABASE_USER/g" "$SERVER_CONFIG"
sed -i "s/DATABASE_PASSWORD/$DATABASE_PASSWORD/g" "$SERVER_CONFIG"

cd spring-petclinic-rest
./mvnw -q -DskipTests spring-boot:run &

sudo mkdir -p /var/local
echo ok | sudo tee "$MARKER" >/dev/null
echo DONE
