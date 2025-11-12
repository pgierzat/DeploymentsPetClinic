#!/bin/bash
set -euxo pipefail

require_args() {
  if [ "$#" -ne 7 ]; then
    echo "Usage: $0 SERVER_PORT DATABASE_MASTER_ADDRESS DATABASE_MASTER_PORT DATABASE_SLAVE_ADDRESS DATABASE_SLAVE_PORT DATABASE_USER DATABASE_PASSWORD" >&2
    exit 1
  fi
}
already_done() {
  local m="/var/local/petclinic_backend_repl.ok"
  [ -f "$m" ] && { echo "BACKEND-REPL configured"; exit 0; }
}
install_jdk_git() {
  sudo apt-get update
  sudo apt-get install -y openjdk-17-jdk git curl
}
sync_repo() {
  local w="$HOME/petclinic-backend-repl"
  mkdir -p "$w"
  cd "$w"
  [ -d spring-petclinic-rest ] || git clone https://github.com/spring-petclinic/spring-petclinic-rest.git
}
render_properties() {
  local port="$1" m_addr="$2" m_port="$3" s_addr="$4" s_port="$5" db_user="$6" db_pass="$7"
  local cfg="./spring-petclinic-rest/src/main/resources/application.properties"
  wget -q "https://raw.githubusercontent.com/bartlomiejkrawczyk/WUS-22Z/master/lab_1/scripts/rest/application-replicaset.properties" -O "$cfg"
  sed -i "s/SERVER_PORT/$port/g" "$cfg"
  sed -i "s/DATABASE_MASTER_ADDRESS/$m_addr/g" "$cfg"
  sed -i "s/DATABASE_MASTER_PORT/$m_port/g" "$cfg"
  sed -i "s/DATABASE_SLAVE_ADDRESS/$s_addr/g" "$cfg"
  sed -i "s/DATABASE_SLAVE_PORT/$s_port/g" "$cfg"
  sed -i "s/DATABASE_USER/$db_user/g" "$cfg"
  sed -i "s/DATABASE_PASSWORD/$db_pass/g" "$cfg"
}
start_backend() {
  cd spring-petclinic-rest
  ./mvnw -q -DskipTests spring-boot:run &
}
mark_done() {
  sudo mkdir -p /var/local
  echo ok | sudo tee /var/local/petclinic_backend_repl.ok >/dev/null
  echo DONE
}
main() {
  require_args "$@"
  already_done
  install_jdk_git
  sync_repo
  render_properties "$@"
  start_backend
  mark_done
}
main "$@"
