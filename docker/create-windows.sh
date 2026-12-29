#!/bin/sh
# Creates the network and the Windows container. Run it on the NAS.
set -eu
cd "$(dirname "$0")"
. ./hometunes.env
NET=hometunes-lan
NAME=hometunes-windows

docker network inspect "$NET" >/dev/null 2>&1 ||
  docker network create -d macvlan --subnet="$LAN_SUBNET" --gateway="$ROUTER_IP" -o parent="$NAS_INTERFACE" "$NET"

# e1000e: the default card (virtio-net) did not start on our NAS
docker create --name "$NAME" --hostname HomeTunes --privileged \
  --restart unless-stopped --stop-timeout 120 \
  --network "$NET" --ip "$CONTAINER_IP" \
  -v "$STORAGE_DIR:/storage" \
  -e VERSION="$WINDOWS_VERSION" -e DISK_SIZE="$DISK_SIZE" \
  -e RAM_SIZE="$RAM_SIZE" -e CPU_CORES="$CPU_CORES" \
  -e DHCP=Y -e ADAPTER=e1000e \
  dockurr/windows

# Two changes to the start script of the container:
# 1. open the network device for reading too, otherwise e1000e receives nothing
# 2. let multicast through, otherwise Bonjour finds no speakers
TMP=$(mktemp)
docker cp "$NAME:/run/network.sh" "$TMP"
sed -i -e 's/exec 30>>/exec 30<>/' \
  -e 's/^  local TAP_NR MAJOR MINOR$/  ip link set dev "$TAP" allmulticast on || :\n&/' "$TMP"
if ! grep -q 'exec 30<>' "$TMP" || ! grep -q 'allmulticast on' "$TMP"; then
  rm -f "$TMP"
  docker rm "$NAME" >/dev/null
  echo "The start script of dockur/windows has changed, the patch no longer fits." >&2
  exit 1
fi
chmod 755 "$TMP"
docker cp "$TMP" "$NAME:/run/network.sh"
rm -f "$TMP"

docker start "$NAME"
echo "Screen: http://$CONTAINER_IP:8006"
