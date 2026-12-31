#!/bin/sh
# Downloads the published Kedvio CLI that goes inside a release, checks it, and prints its path.
# For a new CLI, change both lines; the checksum is in the release's .sha256 file.
set -eu
version=0.5.8
sha256=e6270dd099cfb7154031060ecdc1d11f3c3824d61008339f066549ad03f4915f

folder=${1:?Usage: sh scripts/fetch-cli.sh <folder>}
name=kedvio-aarch64-apple-darwin.tar.gz
mkdir -p "$folder"
# gh can also read the repository while it is private.
curl --fail --silent --location --output "$folder/$name" "https://github.com/chitrank2050/kedvio/releases/download/v$version/$name" ||
    gh release download "v$version" --repo chitrank2050/kedvio --pattern "$name" --dir "$folder" --clobber >&2
printf '%s  %s\n' "$sha256" "$folder/$name" | shasum -a 256 --check >&2
tar -xzf "$folder/$name" -C "$folder" kedvio
printf '%s\n' "$folder/kedvio"
