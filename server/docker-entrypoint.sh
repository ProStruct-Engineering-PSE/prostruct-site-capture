#!/bin/sh
# Starts the server as the unprivileged "node" user. Some hosts (Render among them) mount a persistent disk owned by
# root; started as root, this first makes the data folder the node user's, then drops root for good.
set -eu
DATA="${DATA_DIR:-/data}"
if [ "$(id -u)" = "0" ]; then
  mkdir -p "$DATA"
  chown node:node "$DATA"
  exec setpriv --reuid=node --regid=node --init-groups "$@"
fi
exec "$@"
