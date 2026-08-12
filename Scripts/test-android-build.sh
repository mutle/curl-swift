#!/bin/sh

set -eu

repository=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
android_sdk=${SWIFT_ANDROID_SDK_ID:-swift-6.3.3-RELEASE_android}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/curl-swift-android.XXXXXX")
build_log="$scratch/build.log"

cleanup() {
    rm -rf "$scratch"
}
trap cleanup EXIT HUP INT TERM

if ! swift build \
    --package-path "$repository" \
    --scratch-path "$scratch/build" \
    --swift-sdk "$android_sdk" \
    --target curl-swift \
    -v >"$build_log" 2>&1
then
    cat "$build_log"
    exit 1
fi

if grep -F "Sources/CCurl/module.modulemap" "$build_log" >/dev/null
then
    echo "Android build unexpectedly included CCurl" >&2
    exit 1
fi

if ! find "$scratch/build" -name curl_swift.swiftmodule -print -quit | grep -q .
then
    echo "Android build did not emit the curl_swift module" >&2
    exit 1
fi

echo "Android empty-module build passed with $android_sdk"
