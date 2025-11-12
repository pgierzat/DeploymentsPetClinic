#!/usr/bin/env bash
set -euo pipefail
az login
az vm list-sizes --location francecentral --output table
