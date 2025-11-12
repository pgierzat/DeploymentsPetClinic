#!/bin/bash
set -e
set -u
set -o pipefail

# Arguments passed from main-deploy.sh
BACKEND_HOST=$1
BACKEND_PORT=$2
FRONTEND_PORT=$3

ADMIN_USER=$(ls /home | head -n 1)
WORK_DIR="/home/${ADMIN_USER}"

log_info() {
    echo -e "\e[34m[FRONTEND-SCRIPT]\e[0m $1"
}

log_info "Starting frontend configuration (Nginx + Angular)..."
log_info "Parameters: BACKEND_HOST=${BACKEND_HOST}, BACKEND_PORT=${BACKEND_PORT}, FRONTEND_PORT=${FRONTEND_PORT}"

# Install dependencies (Git, Nginx)
sudo apt-get update
sudo apt-get install -y git nginx curl

log_info "Git and Nginx installed successfully."

# Install Node.js (LTS) and Angular CLI
log_info "Installing Node.js and Angular CLI..."
curl -fsSL https://deb.nodesource.com/setup_lts.x | sudo -E bash -
sudo apt-get install -y nodejs
sudo npm install -g @angular/cli

log_info "Node.js and Angular CLI installed successfully."

# Clone and build Angular application
cd /home/$ADMIN_USER
if [ -d "spring-petclinic-angular" ]; then
    rm -rf "spring-petclinic-angular" # Clean up old version
fi
git clone https://github.com/spring-petclinic/spring-petclinic-angular.git
cd spring-petclinic-angular

log_info "Frontend repository cloned successfully."

# Fix: Change hardcoded API URL to relative path
log_info "Modifying environment.prod.ts file..."
CONFIG_FILE="src/environments/environment.prod.ts"
# Change 'http://localhost:9966/petclinic/api/' to '/petclinic/api/'
sed -i "s|'http://localhost:9966/petclinic/api/'|'/petclinic/api/'|g" $CONFIG_FILE
log_info "API configuration file updated successfully."

log_info "Installing dependencies (npm install)..."
npm install

log_info "Building application (ng build)..."
ng build --configuration=production --base-href=/petclinic/

log_info "Angular application built successfully."

# Copy built files to Nginx server
sudo mkdir -p /var/www/petclinic
sudo cp -r dist/* /var/www/petclinic/

log_info "Files copied to /var/www/petclinic."

# Configure Nginx (Serving files AND reverse proxy to backend)
log_info "Configuring Nginx..."

sudo tee /etc/nginx/sites-available/petclinic.conf > /dev/null <<EOF
server {
    listen ${FRONTEND_PORT};
    server_name _;

    # Fix for redirect loops
    location /petclinic/ {
        alias /var/www/petclinic/;
        try_files \$uri \$uri/ /petclinic/index.html;
    }

    # Reverse Proxy for Backend API
    location /petclinic/api/ {
        proxy_pass http://${BACKEND_HOST}:${BACKEND_PORT}/petclinic/api/;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
EOF

# Activate new configuration
sudo rm -f /etc/nginx/sites-enabled/default
sudo ln -s /etc/nginx/sites-available/petclinic.conf /etc/nginx/sites-enabled/

# Test Nginx configuration and restart
sudo nginx -t
sudo systemctl restart nginx

log_info "Nginx configuration completed."
log_info "Frontend is running on port: $FRONTEND_PORT"
log_info "Backend proxy: ${BACKEND_HOST}:${BACKEND_PORT}"
log_info "Frontend configuration completed successfully."

