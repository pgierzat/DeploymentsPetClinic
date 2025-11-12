#!/bin/bash

CONFIGURATION="1"

MYSQL_PORT="3306"
MYSQL_USENAME="pc"
MYSQL_PASSWORD="petclinic"
MYSQL_SLAVE_USERNAME="pcSlave"
MYSQL_SLAVE_PASSWORD="petclinic"

FRONTEND_HOST="localhost"
BACKEND_HOSTS=("localhost")
MYSQL_HOST="localhost"
MYSQL_SLAVE_HOST=""
NGINX_HOST="localhost"

FRONTEND_PORT="80"
BACKEND_PORT="9966"
MYSQL_MASTER_PORT="3306"
MYSQL_SLAVE_PORT="3306"

DEF_HOST=0
KEY_PATH="$HOME/.ssh/id_rsa"
USER="azureuser"

while [[ $# -gt 0 ]]; do
    arg="$1"

    case $arg in
        -c|--configuration)
            CONFIGURATION="$2"
            shift
            shift
        ;;
        -d|--default-host)
            FRONTEND_HOST="$2"
            BACKEND_HOSTS=("$2")
            MYSQL_HOST="$2"
            NGINX_HOST="$2"
            DEF_HOST=1
            shift
            shift
        ;;
        --frontend-host)
            FRONTEND_HOST="$2"
            shift
            shift
        ;;
        --backend-hosts)
            IFS=',' read -ra BACKEND_HOSTS <<< "$2"
            shift
            shift
        ;;
        --mysql-master-host)
            MYSQL_HOST="$2"
            shift
            shift
        ;;
        --mysql-slave-host)
            MYSQL_SLAVE_HOST="$2"
            shift
            shift
        ;;
        --nginx-host)
            NGINX_HOST="$2"
            shift
            shift
        ;;
        --frontend-port)
            FRONTEND_PORT="$2"
            shift
            shift
        ;;
        --backend-port)
            BACKEND_PORT="$2"
            shift
            shift
        ;;
        --mysql-master-port)
            MYSQL_MASTER_PORT="$2"
            shift
            shift
        ;;
        --mysql-slave-port)
            MYSQL_SLAVE_PORT="$2"
            shift
            shift
        ;;
        --user)
            USER="$2"
            shift
            shift
        ;;
        --mysql-secret-password)
            MYSQL_PASSWORD=$(gcloud secrets versions access latest --secret="$2")
            shift
            shift
        ;;
        --mysql-slave-secret-password)
            MYSQL_SLAVE_PASSWORD=$(gcloud secrets versions access latest --secret="$2")
            shift
            shift
        ;;
        --key-path)
            KEY_PATH="$2"
            shift
            shift

        ;;
        *)
            echo "Unknown argument: $1"
            exit 1
        ;;
    esac
done


#if [ "$DEF_HOST" == "1" ] && [ $CONFIGURATION == "3" ] ; then
#    echo "Default host cannot be used for configration 3"
#    exit 1
#fi

#if [[ $MYSQL_HOST == $MYSQL_SLAVE_HOST ]]; then
#    echo "MySQL master and slave hosts cannot be the same"
#    exit 1
#fi

function prepare() {
    cat <<EOF
    export DEBIAN_FRONTEND=noninteractive
    sudo apt-get update -qq
    sudo mkdir -p /app
EOF
}

function clear_install_frontend(){
    cat <<EOF
    sudo rm -r -f /app/spring-petclinic-angular
    sudo pkill -9 -f "ng serve" || true
    sudo fuser -k 80/tcp || true
EOF
}

function clear_install_backend(){
    cat <<EOF
    sudo rm -r -f /app/spring-petclinic-rest
    sudo pkill -9 -f "spring-boot:run" || true
    sudo fuser -k 9966/tcp || true
EOF
}

function install_frontend() {
    local frontend_port="$1"
    local backend_host="$2"
    local backend_port="$3"

    cat <<EOF
    # Instalacja Node.js 20.x LTS
    curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
    sudo apt-get install -y -qq nodejs

    # Klonowanie repozytorium
    sudo git clone https://github.com/spring-petclinic/spring-petclinic-angular.git /app/spring-petclinic-angular
    cd /app/spring-petclinic-angular

    # Konfiguracja backend URL
    sudo sed -i "s|REST_API_URL: 'http://localhost:9966/petclinic/api/'|REST_API_URL: 'http://${backend_host}:${backend_port}/petclinic/api/'|" src/environments/environment.ts

    # Instalacja najnowszego Angular CLI globalnie
    sudo npm install -g @angular/cli@latest

    # Instalacja zależności projektu
    sudo npm install --legacy-peer-deps

    # Utworzenie pliku service
    sudo tee /etc/systemd/system/petclinic-frontend.service > /dev/null <<EOF2
[Unit]
Description=Spring Petclinic Frontend
After=network.target

[Service]
Type=simple
User=root
WorkingDirectory=/app/spring-petclinic-angular
ExecStart=/usr/bin/ng serve --host 0.0.0.0 --port ${frontend_port} --disable-host-check
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF2

    sudo systemctl daemon-reload
    sudo systemctl enable petclinic-frontend.service
    sudo systemctl start petclinic-frontend.service
EOF
}

function install_backend() {
    local backend_port="$1"
    local mysql_host="$2"
    local mysql_port="$3"
    local mysql_username="$4"
    local mysql_password="$5"

    cat <<EOF
    # Instalacja Java 17 (nowsza wersja LTS)
    sudo apt-get install -y -qq openjdk-17-jdk-headless

    # Klonowanie repozytorium
    sudo git clone https://github.com/spring-petclinic/spring-petclinic-rest.git /app/spring-petclinic-rest
    cd /app/spring-petclinic-rest

    # Konfiguracja aplikacji
    sudo sed -i 's/spring.profiles.active=hsqldb,spring-data-jpa/spring.profiles.active=mysql,spring-data-jpa/' src/main/resources/application.properties
    sudo sed -i 's/spring.datasource.driver-class-name=com.mysql.jdbc.Driver/spring.datasource.driver-class-name=com.mysql.cj.jdbc.Driver/' src/main/resources/application-mysql.properties
    sudo sed -i "s/server.port=9966/server.port=${backend_port}/" src/main/resources/application.properties
    sudo sed -i "s|jdbc:mysql://localhost:3306/petclinic|jdbc:mysql://${mysql_host}:${mysql_port}/petclinic|" src/main/resources/application-mysql.properties
    sudo sed -i "s/spring.datasource.username=.*/spring.datasource.username=${mysql_username}/" src/main/resources/application-mysql.properties
    sudo sed -i "s/spring.datasource.password=.*/spring.datasource.password=${mysql_password}/" src/main/resources/application-mysql.properties

    # Utworzenie pliku service
    sudo tee /etc/systemd/system/petclinic-backend.service > /dev/null <<EOF2
[Unit]
Description=Spring Petclinic Backend
After=network.target

[Service]
Type=simple
User=root
WorkingDirectory=/app/spring-petclinic-rest
ExecStart=/app/spring-petclinic-rest/mvnw spring-boot:run
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF2

    sudo systemctl daemon-reload
    sudo systemctl enable petclinic-backend.service
    sudo systemctl start petclinic-backend.service
EOF
}

function install_backend_replication() {
    local backend_port="$1"
    local mysql_host="$2"
    local mysql_port="$3"
    local mysql_username="$4"
    local mysql_password="$5"
    local mysql_host_slave="$6"
    local mysql_port_slave="$7"

    cat <<EOF
    sudo apt-get install -y -qq openjdk-17-jdk-headless
    sudo git clone https://github.com/spring-petclinic/spring-petclinic-rest.git /app/spring-petclinic-rest
    cd /app/spring-petclinic-rest

    sudo sed -i 's/spring.profiles.active=hsqldb,spring-data-jpa/spring.profiles.active=mysql,spring-data-jpa/' src/main/resources/application.properties
    sudo sed -i 's/spring.datasource.driver-class-name=com.mysql.jdbc.Driver/spring.datasource.driver-class-name=com.mysql.cj.jdbc.Driver/' src/main/resources/application-mysql.properties
    sudo sed -i "s/server.port=9966/server.port=${backend_port}/" src/main/resources/application.properties
    sudo sed -i "s|jdbc:mysql://|jdbc:mysql:replication://|" src/main/resources/application-mysql.properties
    sudo sed -i "s|localhost:3306|${mysql_host}:${mysql_port},${mysql_host_slave}:${mysql_port_slave}|" src/main/resources/application-mysql.properties
    sudo sed -i "s/useUnicode=true/useUnicode=true\&allowSourceDownConnections=true\&allowMasterDownConnections=true/" src/main/resources/application-mysql.properties
    sudo sed -i "s/spring.datasource.username=.*/spring.datasource.username=${mysql_username}/" src/main/resources/application-mysql.properties
    sudo sed -i "s/spring.datasource.password=.*/spring.datasource.password=${mysql_password}/" src/main/resources/application-mysql.properties

    sudo tee /etc/systemd/system/petclinic-backend.service > /dev/null <<EOF2
[Unit]
Description=Spring Petclinic Backend
After=network.target

[Service]
Type=simple
User=root
WorkingDirectory=/app/spring-petclinic-rest
ExecStart=/app/spring-petclinic-rest/mvnw spring-boot:run
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF2

    sudo systemctl daemon-reload
    sudo systemctl enable petclinic-backend.service
    sudo systemctl start petclinic-backend.service
EOF
}

function install_mysql() {
    local mysql_host="$1"
    local mysql_port="$2"
    local mysql_username="$3"
    local mysql_password="$4"

    cat <<EOF
    sudo apt-get install -y -qq mysql-server
    sudo mysql -e "CREATE USER IF NOT EXISTS '${mysql_username}'@'%' IDENTIFIED BY '${mysql_password}';"
    sudo mysql -e "CREATE DATABASE IF NOT EXISTS petclinic;"
    sudo mysql -e "GRANT ALL PRIVILEGES ON petclinic.* TO '${mysql_username}'@'%';"
    sudo mysql -e "FLUSH PRIVILEGES;"
    sudo sed -i "s|bind-address.*|bind-address = 0.0.0.0|" /etc/mysql/mysql.conf.d/mysqld.cnf
    sudo sed -i "s/#\s*port\s*=\s*3306/port = ${mysql_port}/" /etc/mysql/mysql.conf.d/mysqld.cnf
    sudo systemctl restart mysql.service
EOF
}

function populateDB() {
    cat <<EOF
    cd /tmp
    git clone https://github.com/spring-petclinic/spring-petclinic-rest.git
    sed -i "/GRANT ALL PRIVILEGES ON petclinic.* TO pc@localhost IDENTIFIED BY 'pc';/d" spring-petclinic-rest/src/main/resources/db/mysql/initDB.sql
    sudo mysql -uroot < spring-petclinic-rest/src/main/resources/db/mysql/initDB.sql
    sudo mysql -uroot petclinic < spring-petclinic-rest/src/main/resources/db/mysql/populateDB.sql
    cd -
EOF
}

function install_nginx() {
    local public_host="8080"
    local backend_port="$1"
    shift
    local backend_hosts=("$@")

    local nginx_upstream=$(printf "        server %s:${backend_port};\n" "${backend_hosts[@]}")

    cat <<EOF
    sudo apt-get install -y -qq nginx
    sudo tee /etc/nginx/conf.d/load-balancer.conf > /dev/null <<EOF2
upstream myapp1 {
${nginx_upstream}
}

server {
    listen ${public_port};

    location / {
        proxy_pass http://myapp1;
        proxy_set_header Host \\\$host;
        proxy_set_header X-Real-IP \\\$remote_addr;
        proxy_set_header X-Forwarded-For \\\$proxy_add_x_forwarded_for;
    }
}
EOF2
    sudo systemctl restart nginx.service
EOF
}

function setup_mysql_master() {
    local mysql_slave_host="$1"
    local mysql_slave_username="$2"
    local mysql_slave_password="$3"

    cat <<EOF
    sudo sed -i "s|bind-address.*|bind-address = 0.0.0.0|" /etc/mysql/mysql.conf.d/mysqld.cnf
    sudo sed -i 's/# log_bin/log_bin/' /etc/mysql/mysql.conf.d/mysqld.cnf
    sudo sed -i 's/# server-id/server-id/' /etc/mysql/mysql.conf.d/mysqld.cnf
    sudo sed -i 's/# binlog_do_db.*/binlog_do_db = petclinic/' /etc/mysql/mysql.conf.d/mysqld.cnf
    sudo systemctl restart mysql

    sudo mysql -e "CREATE USER IF NOT EXISTS '${mysql_slave_username}'@'${mysql_slave_host}' IDENTIFIED WITH mysql_native_password BY '${mysql_slave_password}';"
    sudo mysql -e "GRANT SELECT, SHOW VIEW, RELOAD, REPLICATION SLAVE, REPLICATION CLIENT ON *.* TO '${mysql_slave_username}'@'${mysql_slave_host}';"
    sudo mysql -e "FLUSH PRIVILEGES;"
    sudo mysql -e "FLUSH TABLES WITH READ LOCK;"
EOF
}

function setup_mysql_slave() {
    local mysql_host="$1"
    local mysql_username="$2"
    local mysql_password="$3"
    local SOURCE_LOG_FILE="$4"
    local SOURCE_LOG_POS="$5"

    cat <<EOF
    sudo sed -i "s|bind-address.*|bind-address = 0.0.0.0|" /etc/mysql/mysql.conf.d/mysqld.cnf
    sudo sed -i 's/# server-id.*/server-id   = 2/' /etc/mysql/mysql.conf.d/mysqld.cnf
    sudo sed -i 's/# log_bin/log_bin/' /etc/mysql/mysql.conf.d/mysqld.cnf
    sudo sed -i 's/# binlog_do_db.*/binlog_do_db = petclinic/' /etc/mysql/mysql.conf.d/mysqld.cnf
    sudo sed -i '/relay-log /d' /etc/mysql/mysql.conf.d/mysqld.cnf
    echo 'relay-log = /var/log/mysql/mysql-relay-bin.log' | sudo tee -a /etc/mysql/mysql.conf.d/mysqld.cnf
    sudo systemctl restart mysql
    sudo mysql -uroot -e "STOP SLAVE;"
    sudo mysql -uroot -e "CHANGE REPLICATION SOURCE TO SOURCE_HOST='${MYSQL_HOST}', SOURCE_USER='${mysql_username}', SOURCE_PASSWORD='${mysql_password}', SOURCE_LOG_FILE='${SOURCE_LOG_FILE}', SOURCE_LOG_POS=${SOURCE_LOG_POS};"
    sudo mysql -uroot -e "START SLAVE;"
    sudo mysql -uroot -e "START REPLICA;"
EOF
}

function ssh_cmd() {
    local host="$1"
    echo ssh -i "$KEY_PATH" -oUserKnownHostsFile=/dev/null -oStrictHostKeyChecking=no "$USER"@"$host"
}

function testBackend() {
    local backend_host="$1"
    local backend_port="$2"
    echo "Testing backend at ${backend_host}:${backend_port}..."
    for i in {1..30}; do
        status=$(curl -s "http://${backend_host}:${backend_port}/petclinic/actuator/health" 2>/dev/null)
        if [[ $status == *'"status":"UP"'* ]]; then
            echo "✓ Backend is working"
            return 0
        fi
        echo "Waiting for backend to start... ($i/30)"
        sleep 10
    done
    echo "✗ Backend is not working"
    return 1
}

function testFrontend() {
    local frontend_host="$1"
    local frontend_port="$2"
    echo "Testing frontend at ${frontend_host}:${frontend_port}..."

    for i in {1..30}; do
        if curl -sSf --connect-timeout 5 "http://$frontend_host:$frontend_port" > /dev/null 2>&1; then
            echo "✓ Frontend is ready"
            return 0
        fi
        echo "Waiting for frontend to start... ($i/30)"
        sleep 10
    done
    echo "✗ Frontend is down"
    return 1
}

function testMySql() {
    local mysql_host="$1"
    echo "Testing MySQL at ${mysql_host}..."
    commands=$(cat << EOF
    if sudo mysql -e "SELECT 1" > /dev/null 2>&1; then
        echo "✓ MySQL is working"
    else
        echo "✗ MySQL is not working"
    fi
EOF
)
    $(ssh_cmd "$mysql_host") "$commands"
}

echo "Starting deployment with configuration ${CONFIGURATION}..."

if [[ $CONFIGURATION == 1 ]]; then
    echo "=== Configuration 1: Single server setup ==="

    echo "[1/3] Setting up MySQL..."
    $(ssh_cmd "$MYSQL_HOST") "$(prepare)"
    $(ssh_cmd "$MYSQL_HOST") "$(install_mysql ${MYSQL_HOST} ${MYSQL_PORT} ${MYSQL_USENAME} ${MYSQL_PASSWORD})"
    $(ssh_cmd "$MYSQL_HOST") "$(populateDB)"

    echo "[2/3] Setting up Backend..."
    $(ssh_cmd "${BACKEND_HOSTS[0]}") "$(prepare)"
    $(ssh_cmd "${BACKEND_HOSTS[0]}") "$(install_backend ${BACKEND_PORT} ${MYSQL_HOST} ${MYSQL_PORT} ${MYSQL_USENAME} ${MYSQL_PASSWORD})"

    echo "[3/3] Setting up Frontend..."
    $(ssh_cmd "$FRONTEND_HOST") "$(prepare)"
    $(ssh_cmd "$FRONTEND_HOST") "$(install_frontend ${FRONTEND_PORT} ${BACKEND_HOSTS[0]} ${BACKEND_PORT})"

    echo ""
    echo "=== Running tests ==="
    testMySql "${MYSQL_HOST}"
    testBackend "${BACKEND_HOSTS[0]}" "${BACKEND_PORT}"
    testFrontend "${FRONTEND_HOST}" "${FRONTEND_PORT}"

elif [[ $CONFIGURATION == 2 ]]; then
    echo "=== Configuration 2: Load balanced setup ==="

    echo "[1/4] Setting up MySQL..."
    $(ssh_cmd "$MYSQL_HOST") "$(prepare)"
    $(ssh_cmd "$MYSQL_HOST") "$(install_mysql ${MYSQL_HOST} ${MYSQL_PORT} ${MYSQL_USENAME} ${MYSQL_PASSWORD})"
    $(ssh_cmd "$MYSQL_HOST") "$(populateDB)"

    echo "[2/4] Setting up Backend servers..."
    for BACKEND_HOST in "${BACKEND_HOSTS[@]}"; do
        echo "  - Setting up backend on ${BACKEND_HOST}..."
        $(ssh_cmd "$BACKEND_HOST") "$(prepare)"
        $(ssh_cmd "$BACKEND_HOST") "$(install_backend ${BACKEND_PORT} ${MYSQL_HOST} ${MYSQL_PORT} ${MYSQL_USENAME} ${MYSQL_PASSWORD})"
    done

    echo "[3/4] Setting up Nginx load balancer..."
    $(ssh_cmd "$NGINX_HOST") "$(prepare)"
    $(ssh_cmd "$NGINX_HOST") "$(install_nginx ${BACKEND_PORT} ${BACKEND_HOSTS[@]})"

    echo "[4/4] Setting up Frontend..."
    $(ssh_cmd "$FRONTEND_HOST") "$(prepare)"
    $(ssh_cmd "$FRONTEND_HOST") "$(install_frontend ${FRONTEND_PORT} ${NGINX_HOST} ${BACKEND_PORT})"

    echo ""
    echo "=== Running tests ==="
    testMySql "${MYSQL_HOST}"
    for BACKEND_HOST in "${BACKEND_HOSTS[@]}"; do
        testBackend "${BACKEND_HOST}" "${BACKEND_PORT}"
    done
    testFrontend "${FRONTEND_HOST}" "${FRONTEND_PORT}"

elif [[ $CONFIGURATION == 3 ]]; then
    echo "=== Configuration 3: Master-Slave replication + Load Balancer setup ==="

    echo "[1/7] Setting up MySQL Master..."
    $(ssh_cmd "$MYSQL_HOST") "$(prepare)"
    $(ssh_cmd "$MYSQL_HOST") "$(install_mysql ${MYSQL_HOST} ${MYSQL_MASTER_PORT} ${MYSQL_USENAME} ${MYSQL_PASSWORD})"
    $(ssh_cmd "$MYSQL_HOST") "$(setup_mysql_master ${MYSQL_SLAVE_HOST} ${MYSQL_SLAVE_USERNAME} ${MYSQL_SLAVE_PASSWORD})"

    echo "[2/7] Getting master replication status..."
    masterLogFileAndPos=$(ssh -i "$KEY_PATH" -oUserKnownHostsFile=/dev/null -oStrictHostKeyChecking=no "$USER"@"$MYSQL_HOST" "sudo mysql -uroot -e 'SHOW MASTER STATUS;' | awk 'FNR == 2'")
    SOURCE_LOG_FILE=$(echo "$masterLogFileAndPos" | awk '{print $1}')
    SOURCE_LOG_POS=$(echo "$masterLogFileAndPos" | awk '{print $2}')
    echo "  Master log file: ${SOURCE_LOG_FILE}, position: ${SOURCE_LOG_POS}"
    $(ssh_cmd "$MYSQL_HOST") "sudo mysql -uroot -e 'UNLOCK TABLES;'"

    echo "[3/7] Setting up MySQL Slave..."
    $(ssh_cmd "$MYSQL_SLAVE_HOST") "$(prepare)"
    $(ssh_cmd "$MYSQL_SLAVE_HOST") "$(install_mysql ${MYSQL_SLAVE_HOST} ${MYSQL_SLAVE_PORT} ${MYSQL_USENAME} ${MYSQL_PASSWORD})"
    $(ssh_cmd "$MYSQL_SLAVE_HOST") "$(setup_mysql_slave ${MYSQL_HOST} ${MYSQL_SLAVE_USERNAME} ${MYSQL_SLAVE_PASSWORD} ${SOURCE_LOG_FILE} ${SOURCE_LOG_POS})"

    echo "[4/7] Populating database on master..."
    $(ssh_cmd "$MYSQL_HOST") "$(populateDB)"

    echo "[5/7] Setting up Backend servers (replication-aware)..."
    for BACKEND_HOST in "${BACKEND_HOSTS[@]}"; do
        echo "  - Setting up backend on ${BACKEND_HOST}..."
        $(ssh_cmd "$BACKEND_HOST") "$(prepare)"
        $(ssh_cmd "$BACKEND_HOST") "$(install_backend_replication ${BACKEND_PORT} ${MYSQL_HOST} ${MYSQL_MASTER_PORT} ${MYSQL_USENAME} ${MYSQL_PASSWORD} ${MYSQL_SLAVE_HOST} ${MYSQL_SLAVE_PORT})"
    done

    echo "[6/7] Setting up Nginx load balancer..."
    $(ssh_cmd "$NGINX_HOST") "$(prepare)"
    $(ssh_cmd "$NGINX_HOST") "$(install_nginx ${BACKEND_PORT} ${BACKEND_HOSTS[@]})"

    echo "[7/7] Setting up Frontend..."
    $(ssh_cmd "$FRONTEND_HOST") "$(prepare)"
    $(ssh_cmd "$FRONTEND_HOST") "$(install_frontend ${FRONTEND_PORT} ${NGINX_HOST} ${BACKEND_PORT})"

    echo ""
    echo "=== Running tests ==="
    testMySql "${MYSQL_HOST}"
    testMySql "${MYSQL_SLAVE_HOST}"
    for BACKEND_HOST in "${BACKEND_HOSTS[@]}"; do
        testBackend "${BACKEND_HOST}" "${BACKEND_PORT}"
    done
    testFrontend "${FRONTEND_HOST}" "${FRONTEND_PORT}"
fi
echo ""
echo "=== Deployment completed ==="
