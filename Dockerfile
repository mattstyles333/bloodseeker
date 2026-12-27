# Built from the repository root. x86-64 only.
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

# Blood 0.0.24, verified against the official release SHA256SUMS.txt.
ARG BLOOD_VERSION=0.0.24
ARG BLOOD_SHA256=e17a873659d8efbc8b772a50fdfda5d4caa34918f03d69b7bbc519028aceda94
RUN curl -fsSL -o /tmp/blood.tar.gz \
        "https://github.com/anomalyco/blood/releases/download/v${BLOOD_VERSION}/blood-${BLOOD_VERSION}-linux-x86_64.tar.gz" \
    && echo "${BLOOD_SHA256}  /tmp/blood.tar.gz" | sha256sum -c - \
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
    && blood build seeker_cli.main -o /out/bloodseeker \
    && blood build seeker_tear.main -o /out/bloodseeker-tear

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
USER bloodseeker
WORKDIR /var/lib/bloodseeker
VOLUME ["/var/lib/bloodseeker"]
EXPOSE 9200 9300
ENTRYPOINT ["/usr/local/bin/bloodseeker", "server"]
CMD ["--config", "/etc/bloodseeker/bloodseeker.yml"]
