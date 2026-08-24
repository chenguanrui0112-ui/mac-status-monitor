#!/bin/sh

set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source_root=$(CDPATH= cd -- "$script_dir/.." && pwd)
probe_tmp_root=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/edison-probe-check.XXXXXX")

cleanup() {
    /bin/rm -r -- "$probe_tmp_root"
}
trap cleanup EXIT HUP INT TERM

cd "$source_root"

/usr/bin/swiftc -parse-as-library \
    Scripts/airpods-probe.swift \
    Sources/EdisonApp/Models.swift \
    Sources/EdisonApp/ProcessRunner.swift \
    Sources/EdisonApp/AirPodsParsing.swift \
    Sources/EdisonApp/AirPodsProvider.swift \
    -o "$probe_tmp_root/airpods-probe"

/usr/bin/swiftc -parse-as-library \
    Scripts/quota-probe.swift \
    Sources/EdisonApp/Models.swift \
    Sources/EdisonApp/AppVersion.swift \
    Sources/EdisonApp/CodexQuotaProvider.swift \
    -o "$probe_tmp_root/quota-probe"

echo "Diagnostic probes compile successfully."
