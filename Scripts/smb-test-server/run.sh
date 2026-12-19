#!/bin/sh
# Starts or stops the Samba servers that Tests/SMBServerTests.swift talks to:
#   Scripts/smb-test-server/run.sh start | stop | restart <plain|signed|sealed>
# They listen on this machine only, ports 4450 (plain), 4451 (signed) and 4452 (sealed).
# Then run the tests with the servers' address, which a simulator reaches as the Mac does:
#   TEST_RUNNER_YORU_SMB_TEST_HOST=127.0.0.1 xcodebuild test ... -only-testing:YoruTests
set -eu
cd "$(dirname "$0")"
image=yoru-smb-test

stop() {
    for name in plain signed sealed; do
        docker rm -f "$image-$name" >/dev/null 2>&1 || true
    done
}

case "${1:-}" in
start)
    docker build -q -t "$image" . >/dev/null
    stop
    port=4450
    for name in plain signed sealed; do
        docker run -d --name "$image-$name" -e CONF="$name" -p "127.0.0.1:$port:445" "$image" >/dev/null
        port=$((port + 1))
    done
    echo "SMB test servers on 127.0.0.1:4450-4452"
    ;;
stop)
    stop
    ;;
restart)
    docker restart "$image-$2" >/dev/null
    ;;
*)
    echo "usage: $0 start | stop | restart <plain|signed|sealed>" >&2
    exit 1
    ;;
esac
