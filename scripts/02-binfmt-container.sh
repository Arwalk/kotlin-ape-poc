#!/usr/bin/env bash
# Register qemu-x86_64 binfmt (kernel-wide, F flag) and start the persistent
# amd64 build container `knc` used for all Kotlin/Native compilation.
#
# Note: `docker run --privileged tonistiigi/binfmt --install amd64` alone does
# NOT persist here (binfmt_misc is namespaced); we extract its static qemu and
# register the handler ourselves in the sandbox's namespace.
set -euo pipefail
source "$(dirname "$0")/env.sh"

if [ ! -e /proc/sys/fs/binfmt_misc/status ]; then
  sudo mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc
fi
if [ ! -e /proc/sys/fs/binfmt_misc/qemu-x86_64 ]; then
  docker pull -q tonistiigi/binfmt
  id=$(docker create tonistiigi/binfmt)
  docker cp -q "$id:/usr/bin/qemu-x86_64" /tmp/qemu-x86_64
  docker rm "$id" >/dev/null
  sudo mv /tmp/qemu-x86_64 /usr/local/bin/qemu-x86_64-static
  sudo chmod +x /usr/local/bin/qemu-x86_64-static
  echo ':qemu-x86_64:M::\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x3e\x00:\xff\xff\xff\xff\xff\xfe\xfe\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:/usr/local/bin/qemu-x86_64-static:PF' \
    | sudo tee /proc/sys/fs/binfmt_misc/register >/dev/null
fi

GATEWAY_IP=$(getent hosts gateway.docker.internal | awk '{print $1}')
docker pull -q --platform linux/amd64 eclipse-temurin:21-jdk-noble

docker rm -f "$KNC_CONTAINER" 2>/dev/null || true
docker run -d --name "$KNC_CONTAINER" --platform linux/amd64 --init \
  --add-host "gateway.docker.internal:$GATEWAY_IP" \
  -e HTTP_PROXY=http://gateway.docker.internal:3128 \
  -e HTTPS_PROXY=http://gateway.docker.internal:3128 \
  -e http_proxy=http://gateway.docker.internal:3128 \
  -e https_proxy=http://gateway.docker.internal:3128 \
  -e "NO_PROXY=localhost,127.0.0.1,::1,gateway.docker.internal" \
  -e "no_proxy=localhost,127.0.0.1,::1,gateway.docker.internal" \
  -e "JAVA_TOOL_OPTIONS=-Dhttp.proxyHost=gateway.docker.internal -Dhttp.proxyPort=3128 -Dhttps.proxyHost=gateway.docker.internal -Dhttps.proxyPort=3128 -Dhttp.nonProxyHosts=localhost|127.*|[::1]|gateway.docker.internal -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -Xmx3g" \
  -v "$WORKSPACE:/work" -v "$KN_DIST:/opt/kn" -v "$KONAN_DATA_DIR:/root/.konan" -v "$BUILD_DIR:/build" \
  eclipse-temurin:21-jdk-noble sleep infinity

# Trust the sandbox MITM proxy CA (system + JVM truststores).
printf '%s' "$PROXY_CA_CERT_B64" | base64 -d > /tmp/proxy-ca.crt
docker cp /tmp/proxy-ca.crt "$KNC_CONTAINER:/usr/local/share/ca-certificates/proxy-ca.crt"
docker exec "$KNC_CONTAINER" bash -c \
  "update-ca-certificates && keytool -importcert -cacerts -storepass changeit -noprompt -alias sandboxproxy -file /usr/local/share/ca-certificates/proxy-ca.crt"
rm /tmp/proxy-ca.crt

docker exec "$KNC_CONTAINER" java -version
echo "container '$KNC_CONTAINER' ready (x86_64 under qemu)."
