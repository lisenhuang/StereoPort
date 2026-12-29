#!/bin/sh
# Repackage an existing server certificate. This changes no trust settings.
set -eu
umask 077

usage() {
    printf '%s\n' 'Usage: Scripts/make-identity.sh certificate.pem key.pem output.p12 [chain.pem]' \
        'Use a server certificate for the Mac’s selected IP that your headset trusts.' \
        'The optional chain file contains issuer certificates in PEM format.' \
        'When prompted, choose an export password to use in StereoPort.' >&2
}

if [ "${1-}" = "--help" ]; then usage; exit 0; fi
if [ "$#" -lt 3 ] || [ "$#" -gt 4 ]; then usage; exit 2; fi

certificate=$1
key=$2
output=$3
chain=${4-}
case "$output" in
    -*) output=./$output ;;
    '') usage; exit 2 ;;
esac
if [ -e "$output" ] || [ -L "$output" ]; then
    printf 'Output already exists. Choose a new path for %s.\n' "$output" >&2
    exit 1
fi

# Keep partial exports private. Linking the completed file also prevents
# replacing a file created by another process while the password prompt is open.
temporary=$(mktemp "$output.tmp.XXXXXXXX")
trap 'unlink "$temporary"' EXIT
trap 'exit 1' HUP INT TERM
set -- pkcs12 -export -in "$certificate" -inkey "$key" -out "$temporary" -name StereoPort
if [ -n "$chain" ]; then set -- "$@" -certfile "$chain"; fi
openssl "$@"
ln "$temporary" "$output"
printf 'Created %s. Keep it private. It contains your server’s private key.\n' "$output"
