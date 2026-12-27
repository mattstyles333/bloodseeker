# Built from the repository root, for linux/amd64 and linux/arm64.
FROM ubuntu:24.04 AS toolchain

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        clang \
        curl \
        git \
        lld \
        python3 \
    && rm -rf /var/lib/apt/lists/*

# Blood 0.0.25, verified against the official release SHA256SUMS.txt.
ARG BLOOD_VERSION=0.0.25
ARG BLOOD_SHA256_AMD64=0c5e90877eda2a174500dbe02f37b35b0c5e771a7e60919b3eb42cb517fd7e84
ARG BLOOD_SHA256_ARM64=68a0dd09f4386ee8a39c4120857e015fc94afa1830ca98341bb7a0fb294b2249
# Set by BuildKit; the classic builder falls back to the image's architecture.
ARG TARGETARCH
RUN arch="${TARGETARCH:-$(dpkg --print-architecture)}" \
    && case "$arch" in \
        amd64) platform=linux-x86_64 sha="$BLOOD_SHA256_AMD64" ;; \
        arm64) platform=linux-arm64 sha="$BLOOD_SHA256_ARM64" ;; \
        *) echo "unsupported architecture: $arch" >&2; exit 1 ;; \
    esac \
    && curl -fsSL -o /tmp/blood.tar.gz \
        "https://github.com/anomalyco/blood/releases/download/v${BLOOD_VERSION}/blood-${BLOOD_VERSION}-${platform}.tar.gz" \
    && echo "$sha  /tmp/blood.tar.gz" | sha256sum --strict -c - \
    && mkdir -p /opt/blood \
    && tar -xzf /tmp/blood.tar.gz -C /opt/blood \
    && rm /tmp/blood.tar.gz

ENV PATH=/opt/blood:$PATH
ENV BLOOD_CC=clang

WORKDIR /src

FROM toolchain AS check
COPY . .
RUN blood pkg fetch && blood check . && blood lint .

FROM check AS build
RUN mkdir -p /out \
    && blood build --release --opt 3 --lto thin seeker_cli.main -o /out/bloodseeker \
    && blood build --release seeker_tear.main -o /out/bloodseeker-tear

FROM build AS prove
RUN /out/bloodseeker version \
    && /out/bloodseeker proof-suite /tmp/proof \
    && /out/bloodseeker-tear --self-check

FROM ubuntu:24.04 AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --system --uid 10001 --user-group --no-create-home bloodseeker \
    && mkdir -p /var/lib/bloodseeker /etc/bloodseeker \
    && chown bloodseeker:bloodseeker /var/lib/bloodseeker
# Copied from `prove` so a default `docker build` cannot skip the proofs.
COPY --from=prove /out/bloodseeker /usr/local/bin/bloodseeker
COPY config/bloodseeker.yml /etc/bloodseeker/bloodseeker.yml
# The sample binds loopback; inside a container it must listen on all interfaces.
RUN sed -i 's/^http\.host: .*/http.host: 0.0.0.0/' /etc/bloodseeker/bloodseeker.yml
# Cap glibc arenas: parallel bulk on many-core hosts otherwise keeps dozens of 64 MB ones.
ENV MALLOC_ARENA_MAX=4
USER bloodseeker
WORKDIR /var/lib/bloodseeker
VOLUME ["/var/lib/bloodseeker"]
EXPOSE 9200 9300
ENTRYPOINT ["/usr/local/bin/bloodseeker", "server"]
CMD ["--config", "/etc/bloodseeker/bloodseeker.yml"]
