#!/bin/sh
# Run from the repository root on Linux amd64. Outputs go in the supplied directory.
set -eu
[ "$(go version)" = "go version go1.27.5 linux/amd64" ] || { echo "Use Go 1.27.5 linux/amd64"; exit 1; }
mkdir -p "$1"
out=$(cd "$1" && pwd)
tags=$(cat build/ac-lr.tags)
export GOOS=linux GOARCH=mips GOMIPS=softfloat CGO_ENABLED=0
go mod download -json tailscale.com@v1.106.6 > "$out/module.json"
grep -Fq '"Sum": "h1:B74p2QKw74hoeP8ZMTW33+xxdfD81ZA6IQrC5pWStM4="' "$out/module.json"
cd "$(go env GOMODCACHE)/tailscale.com@v1.106.6"
go build -trimpath -tags "$tags" \
    -ldflags="-s -w -X tailscale.com/version.longStamp=1.106.6-lr-router -X tailscale.com/version.shortStamp=1.106.6" \
    -o "$out/tailscaled" ./cmd/tailscaled
cat LICENSE licenses/tailscale.md > "$out/NOTICES.txt"
cd "$out"
echo 'd762bb25e6146e4d6bd548c94f399020fb8c9bc630b59f38f661e0c32ca4abc7  tailscaled' | sha256sum -c -
gzip -n -1c tailscaled > tailscale-1.106.6-ac-lr-router.gz
echo 'ad9ec535c726604d07fce7142d0d01e7c29fd4c361852aa5d15d943d10973d64  tailscale-1.106.6-ac-lr-router.gz' | sha256sum -c -
