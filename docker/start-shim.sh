#!/bin/sh
# Lets the NAS and Windows reach each other. Run it on the NAS.
# A macvlan network blocks this by design. The helper container restores the
# connection after every restart of the NAS.
set -eu
cd "$(dirname "$0")"
. ./hometunes.env

docker run -d --name hometunes-shim --restart unless-stopped \
  --network host --cap-add NET_ADMIN \
  -e NAS_INTERFACE="$NAS_INTERFACE" -e SHIM_IP="$SHIM_IP" \
  -e WINDOWS_IP="$WINDOWS_IP" -e CONTAINER_IP="$CONTAINER_IP" \
  --entrypoint sh dockurr/windows -c '
    while true; do
      ip link show ht-shim >/dev/null 2>&1 ||
        ip link add ht-shim link "$NAS_INTERFACE" type macvlan mode bridge
      ip addr replace "$SHIM_IP/32" dev ht-shim
      ip link set ht-shim up
      ip route replace "$WINDOWS_IP/32" dev ht-shim
      ip route replace "$CONTAINER_IP/32" dev ht-shim
      sleep 60
    done'
