#!/bin/bash
set -euxo pipefail

require_args() {
  if [ $# -lt 5 ]; then
    echo "Usage: $0 DATABASE_PORT DATABASE_USER DATABASE_PASSWORD MASTER_DATABASE_ADDRESS MASTER_DATABASE_PORT" >&2
    exit 1
  fi
}
already_done() {
  local marker="/var/local/petclinic_db_slave.ok"
  [ -f "$marker" ] && { echo "DB SLAVE configured"; exit 0; }
}
install_mysql() {
  sudo apt-get update
  sudo apt-get install -y mysql-server wget
}
fetch_sql() {
  cd /tmp
  wget -q "https://raw.githubusercontent.com/bartlomiejkrawczyk/WUS-22Z/master/lab_1/scripts/mySql/user.sql" -O user.sql
  wget -q "https://raw.githubusercontent.com/spring-petclinic/spring-petclinic-rest/master/src/main/resources/db/mysql/initDB.sql" -O initDB.sql
  wget -q "https://raw.githubusercontent.com/spring-petclinic/spring-petclinic-rest/master/src/main/resources/db/mysql/populateDB.sql" -O populateDB.sql
}
configure_mysql() {
  local port="$1" user="$2" pass="$3"
  local cfg="/etc/mysql/mysql.conf.d/mysqld.cnf"
  {
    echo "port = $port"
    echo "server-id = 2"
    echo "read_only = 1"
  } | sudo tee -a "$cfg" >/dev/null
  sudo sed -i "s/127.0.0.1/0.0.0.0/g" "$cfg"
  sudo sed -i "s/DATABASE_USER/$user/g" /tmp/user.sql
  sudo sed -i "s/DATABASE_PASSWORD/$pass/g" /tmp/user.sql
  sed -i "1s/^/USE petclinic;\n/" /tmp/populateDB.sql
}
apply_sql() {
  cat /tmp/user.sql       | sudo mysql -f
  cat /tmp/initDB.sql     | sudo mysql -f
  cat /tmp/populateDB.sql | sudo mysql -f
}
configure_replication() {
  local port="$1" user="$2" pass="$3" master_addr="$4" master_port="$5"
  sudo systemctl restart mysql
  local stmt="CHANGE MASTER TO MASTER_HOST='${master_addr}', MASTER_PORT=${master_port}, MASTER_USER='${user}', MASTER_PASSWORD='${pass}';"
  sudo mysql -v -e "$stmt"
  sudo mysql -v -e "START SLAVE;"
  sudo mysql -v -e "SHOW SLAVE STATUS\\G;"
}
finalize() {
  sudo mkdir -p /var/local
  echo ok | sudo tee /var/local/petclinic_db_slave.ok >/dev/null
  echo DONE
}
main() {
  require_args "$@"
  already_done
  install_mysql
  fetch_sql
  configure_mysql "$1" "$2" "$3"
  apply_sql
  configure_replication "$@"
  finalize
}
main "$@"
