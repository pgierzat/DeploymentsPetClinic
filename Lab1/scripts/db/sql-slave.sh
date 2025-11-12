#!/bin/bash
set -euxo pipefail

if [ $# -lt 5 ]; then
  echo "Usage: $0 DATABASE_PORT DATABASE_USER DATABASE_PASSWORD MASTER_DATABASE_ADDRESS MASTER_DATABASE_PORT" >&2
  exit 1
fi

MARKER="/var/local/petclinic_db_slave.ok"
if [ -f "$MARKER" ]; then
  echo "[i] DB SLAVE już skonfigurowana – pomijam."
  exit 0
fi

DATABASE_PORT=$1
DATABASE_USER=$2
DATABASE_PASSWORD=$3
MASTER_DATABASE_ADDRESS=$4
MASTER_DATABASE_PORT=$5

MY_SQL_CONFIG="/etc/mysql/mysql.conf.d/mysqld.cnf"
USER_DATABASE="https://raw.githubusercontent.com/bartlomiejkrawczyk/WUS-22Z/master/lab_1/scripts/mySql/user.sql"
INIT_DATABASE="https://raw.githubusercontent.com/spring-petclinic/spring-petclinic-rest/master/src/main/resources/db/mysql/initDB.sql"
POPULATE_DATABASE="https://raw.githubusercontent.com/spring-petclinic/spring-petclinic-rest/master/src/main/resources/db/mysql/populateDB.sql"

sudo apt-get update
sudo apt-get install -y mysql-server wget

cd /tmp
wget -q "$USER_DATABASE" -O user.sql
wget -q "$INIT_DATABASE" -O initDB.sql
wget -q "$POPULATE_DATABASE" -O populateDB.sql

{
  echo "port = $DATABASE_PORT"
  echo "server-id = 2"
  echo "read_only = 1"
} | sudo tee -a "$MY_SQL_CONFIG" >/dev/null
sudo sed -i "s/127.0.0.1/0.0.0.0/g" "$MY_SQL_CONFIG"

sudo sed -i "s/DATABASE_USER/$DATABASE_USER/g" user.sql
sudo sed -i "s/DATABASE_PASSWORD/$DATABASE_PASSWORD/g" user.sql
sed -i "1s/^/USE petclinic;\n/" populateDB.sql

cat user.sql       | sudo mysql -f
cat initDB.sql     | sudo mysql -f
cat populateDB.sql | sudo mysql -f

sudo systemctl restart mysql

STATEMENT="CHANGE MASTER TO MASTER_HOST='${MASTER_DATABASE_ADDRESS}', MASTER_PORT=${MASTER_DATABASE_PORT}, MASTER_USER='${DATABASE_USER}', MASTER_PASSWORD='${DATABASE_PASSWORD}';"
sudo mysql -v -e "${STATEMENT}"
sudo mysql -v -e "START SLAVE;"
sudo mysql -v -e "SHOW SLAVE STATUS\\G;"

sudo mkdir -p /var/local
echo ok | sudo tee "$MARKER" >/dev/null
echo DONE
