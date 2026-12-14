#!/bin/sh
# Signing key, generated once with openssl (Garmin's documented recipe) and never committed.
# Back it up and never regenerate it: a different key = a different app for the watch (data lost).
set -e
KEY=.keys/developer_key.der
if [ -f "$KEY" ]; then echo "signing key: present ($KEY)"; exit 0; fi
mkdir -p .keys
openssl genrsa -out .keys/developer_key.pem 4096
openssl pkcs8 -topk8 -inform PEM -outform DER -in .keys/developer_key.pem -out "$KEY" -nocrypt
rm .keys/developer_key.pem
echo "signing key: created $KEY. Back it up."
