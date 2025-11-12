#!/bin/bash

# Simple script to run a configuration-specific setup script

if [ -z "$1" ]; then
  echo "Usage: $0 <config_number>"
  echo "Example: $0 3"
  exit 1
fi

CONFIG_NUM="$1"
SCRIPT_NAME="skrypt_config${CONFIG_NUM}.sh"

if [ ! -f "$SCRIPT_NAME" ]; then
  echo "Error: File '$SCRIPT_NAME' not found!"
  exit 2
fi

echo "=== Running configuration $CONFIG_NUM using $SCRIPT_NAME ==="
chmod +x "$SCRIPT_NAME"
./"$SCRIPT_NAME"

echo "=== Configuration $CONFIG_NUM complete ==="
