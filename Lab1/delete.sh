#!/bin/bash

set -euxo pipefail

RESOURCE_GROUP="petclinic-rg"


# Login
az login

# Delete
az group delete --name $RESOURCE_GROUP -y

az group delete --name NetworkWatcherRG -y

# Logout
az logout
