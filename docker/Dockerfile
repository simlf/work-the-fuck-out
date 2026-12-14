# Build environment for the Connect IQ watch app.
# Compiles only; the device files come from the host's SDK Manager (login required).
FROM eclipse-temurin:21-jdk-noble

ARG SDK_ZIP=connectiq-sdk-lin-9.3.0-2026-10-20-95888f262.zip

RUN apt-get update \
 && apt-get install -y --no-install-recommends curl unzip openssl make python3 \
 && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL -o /tmp/sdk.zip "https://developer.garmin.com/downloads/connect-iq/sdks/${SDK_ZIP}" \
 && mkdir -p /opt/connectiq \
 && unzip -q /tmp/sdk.zip -d /opt/connectiq \
 && rm /tmp/sdk.zip

ENV PATH="/opt/connectiq/bin:${PATH}"
WORKDIR /work
