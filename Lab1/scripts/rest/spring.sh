#!/bin/bash
set -euxo pipefail

require_args() {
  if [ "$#" -ne 5 ]; then
    echo "Usage: $0 SERVER_PORT DATABASE_ADDRESS DATABASE_PORT DATABASE_USER DATABASE_PASSWORD" >&2
    exit 1
  fi
}
install_jdk_git() {
  sudo apt-get update
  sudo apt-get install -y openjdk-17-jdk git curl
}
sync_repo() {
  export HOME=/root
  local workdir="$HOME/petclinic-backend"
  mkdir -p "$workdir"
  cd "$workdir"
  [ -d spring-petclinic-rest ] || git clone https://github.com/spring-petclinic/spring-petclinic-rest.git
}
render_properties() {
  local port="$1" db_addr="$2" db_port="$3" db_user="$4" db_pass="$5"
  local workdir="$HOME/petclinic-backend"
  local cfg="$workdir/spring-petclinic-rest/src/main/resources/application.properties"
  curl -fsSL "https://raw.githubusercontent.com/bartlomiejkrawczyk/WUS-22Z/master/lab_1/scripts/rest/application.properties" -o "$cfg"
  sed -i "s/SERVER_PORT/$port/g" "$cfg"
  sed -i "s/DATABASE_ADDRESS/$db_addr/g" "$cfg"
  sed -i "s/DATABASE_PORT/$db_port/g" "$cfg"
  sed -i "s/DATABASE_USER/$db_user/g" "$cfg"
  sed -i "s/DATABASE_PASSWORD/$db_pass/g" "$cfg"
}
install_service() {
  local workdir="$HOME/petclinic-backend/spring-petclinic-rest"
  sudo tee /etc/systemd/system/petclinic-backend.service >/dev/null <<EOF
[Unit]
Description=Petclinic Spring REST Backend
After=network-online.target mysql.service
[Service]
Type=simple
User=root
WorkingDirectory=$workdir
ExecStart=/bin/bash -lc './mvnw -q -DskipTests spring-boot:run'
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
  sudo systemctl daemon-reload
  sudo systemctl enable --now petclinic-backend
  sudo systemctl status petclinic-backend --no-pager || true
}
mark_done() {
  sudo mkdir -p /var/local
  echo ok | sudo tee /var/local/petclinic_backend.ok >/dev/null
  echo DONE
}
main() {
  require_args "$@"
  install_jdk_git
  sync_repo
  render_properties "$@"
  install_service
  mark_done
}
main "$@"
