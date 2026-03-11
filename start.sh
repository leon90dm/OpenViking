#!/bin/bash
export OPENVIKING_CONFIG_FILE=$(pwd)/ov.conf
export OPENVIKING_CLI_CONFIG_FILE=$(pwd)/ovcli.conf
source .venv/bin/activate

if [ ! -f "ov.conf" ]; then
    echo "Error: ov.conf not found. Please create it first."
    exit 1
fi

echo "Using config file: $OPENVIKING_CONFIG_FILE"
echo "Starting OpenViking Server..."
openviking-server
