# Copyright 2026 EPAM Systems, Inc. ("EPAM")
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# ==============================================================================
# Multi-stage Dockerfile for MCP Connect Service (Python with Multi-Runtime Support)
# ==============================================================================
#
# This Dockerfile provides a comprehensive runtime environment for MCP Connect:
# - Python 3.12+ (primary runtime for MCP Connect service)
# - Node.js LTS (for Node.js-based MCP servers)
# - Java 11/17/21 (for Java-based MCP servers)
# - Go-based GitHub MCP Server
# - All official MCP servers (stdio, HTTP, SSE transports)
#
# Build: docker build --platform linux/amd64 -t mcp-connect:latest .
# Run:
#   docker run -d -p 3000:3000 --name mcp-connect \
#       -e ACCESS_TOKEN=your-token \
#       mcp-connect:latest
#
# ==============================================================================

# ==============================================================================
# Stage 1: Build GitHub MCP Server (Go)
# ==============================================================================
# Security (EPMCDME-13515): bump to alpine3.24 base to pick up Go 1.25.12, fixing CVE-2026-39822 in stdlib
# Go 1.27: github-mcp-server latest-release go.mod requires go >= 1.27.3 (GOTOOLCHAIN=local, no auto-download)
FROM dhi.io/golang:1.27-alpine3.24-dev AS github-mcp-build
ARG VERSION="dev"
ARG TARGETARCH

WORKDIR /build

# Install git for cloning
RUN --mount=type=cache,target=/var/cache/apk \
    apk add --no-cache git~=2.54

# Clone and build GitHub MCP Server from specific tag
RUN git clone --branch latest-release --depth 1 https://github.com/github/github-mcp-server.git .

# Security (EPMCDME-15803): pin golang.org/x/net to fix CVE-2026-78669 (GO-2026-6611); installed v0.59.0
# Security (EPMCDME-17027): bump golang.org/x/net to v0.62.0 to fix CVE-2026-78661 (GO-2026-6860); installed v0.60.0
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 go get golang.org/x/net@v0.62.0 && CGO_ENABLED=0 go mod tidy

# Build with architecture support and optimizations
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOARCH=${TARGETARCH} go build \
    -ldflags="-s -w -X main.version=${VERSION} -X main.commit=$(git rev-parse HEAD) -X main.date=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    -o /bin/github-mcp-server ./cmd/github-mcp-server

# ==============================================================================
# Stage 2: Base Image - Multi-Runtime Foundation
# ==============================================================================
FROM python:3.12-slim AS base
ARG TARGETARCH

# hadolint ignore=DL3002
USER root

# Install comprehensive system dependencies
# Security (EPMCDME-14396): pin libssl3t64/openssl/openssl-provider-legacy >=3.5.7-1~deb13u2
# to fix CVE-2026-14456; bumped to deb13u3 because apt-get upgrade already installs it and an
# older exact pin fails with "Packages were downgraded"
# Security (EPMCDME-17025, EPMCDME-17026): pin zlib1g/libminizip1t64 >=1:1.3.dfsg+really1.3.1-1+deb13u1
# to fix CVE-2026-76844, CVE-2026-85091
# Security (EPMCDME-17776, EPMCDME-17777, EPMCDME-17778, EPMCDME-17779): pin libgssapi-krb5-2/libk5crypto3/
# libkrb5-3/libkrb5support0 to 1.21.3-5+deb13u2 (14 krb5 CVEs); openssl pins bumped to 3.5.10-1~deb13u1
# because the previous 3.5.7-1~deb13u3 pin is older than the current archive and fails with "Packages were downgraded"
# Security (EPMCDME-17928): pin libzstd1 to 1.5.7+dfsg-1+deb13u1
# Security (EPMCDME-18409): pin ffmpeg and libav* to 7:7.1.6-0+deb13u1; openssl pins bumped to 3.5.10-1~deb13u1 (3.5.9 now fails with "Packages were downgraded")
# hadolint ignore=DL3008
RUN apt-get update && apt-get upgrade -y && \
    apt-get install -y --no-install-recommends \
        libssl3t64=3.5.10-1~deb13u1 \
        openssl=3.5.10-1~deb13u1 \
        openssl-provider-legacy=3.5.10-1~deb13u1 \
        zlib1g=1:1.3.dfsg+really1.3.1-1+deb13u1 \
        libminizip1t64=1:1.3.dfsg+really1.3.1-1+deb13u1 \
        libgssapi-krb5-2=1.21.3-5+deb13u2 \
        libk5crypto3=1.21.3-5+deb13u2 \
        libkrb5-3=1.21.3-5+deb13u2 \
        libkrb5support0=1.21.3-5+deb13u2 \
        libzstd1=1.5.7+dfsg-1+deb13u1 \
        # Core utilities
        wget \
        curl \
        jq \
        git \
        build-essential \
        nano \
        mc \
        ca-certificates \
        gnupg \
        # GitHub CLI
        gh \
        # Media processing (for MCP servers)
        ffmpeg=7:7.1.6-0+deb13u1 \
        libavcodec61=7:7.1.6-0+deb13u1 \
        libavdevice61=7:7.1.6-0+deb13u1 \
        libavfilter10=7:7.1.6-0+deb13u1 \
        libavformat61=7:7.1.6-0+deb13u1 \
        libavutil59=7:7.1.6-0+deb13u1 \
        exiftool \
        # Fonts for internationalization (browser-based MCP servers)
        fonts-ipafont-gothic \
        fonts-wqy-zenhei \
        fonts-thai-tlwg \
        fonts-kacst-one \
        fonts-freefont-ttf \
        # Browser dependencies (Chromium)
        libxss1 \
        libgtk2.0-0 \
        libnss3 \
        libatk-bridge2.0-0 \
        libdrm2 \
        libxkbcommon0 \
        libgbm1 \
        libasound2 \
        chromium && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

# Install Node.js LTS (for Node.js-based MCP servers)
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# hadolint ignore=DL3008
RUN curl -fsSL https://deb.nodesource.com/setup_lts.x | bash - && \
    apt-get install -y --no-install-recommends nodejs && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

# Update npm to latest stable version
RUN npm install -g npm@latest

# Security: upgrade brace-expansion inside npm's own bundled node_modules
# to 5.0.9 (CVE-2026-14257 — npm 12.x bundles brace-expansion@5.0.7 internally)
# npm install --prefix fails for npm's own tree; use pack+extract instead
# Security (EPMCDME-13890): pin >=5.0.9 to fix CVE-2026-69152 (GHSA-rgw5-rvv9-x895 bypasses the prior 5.0.8 cap)
# Security (EPMCDME-15932): bump brace-expansion to 5.0.11 to fix CVE-2026-102276, CVE-2026-102278 (bundled 5.0.9)
# Security (EPMCDME-15933): pack undici@6.28.1 into npm's bundled tree to fix CVE-2026-19534 (bundled 6.28.0)
# Security (EPMCDME-16378): bump packed undici to 6.29.1 to fix CVE-2026-109869 (bundled 6.28.1)
RUN mkdir -p /tmp/be-fix && \
    npm pack brace-expansion@5.0.11 undici@6.29.1 --pack-destination /tmp/be-fix 2>/dev/null && \
    tar -xzf /tmp/be-fix/brace-expansion-5.0.11.tgz --strip-components=1 \
        -C /usr/lib/node_modules/npm/node_modules/brace-expansion/ && \
    tar -xzf /tmp/be-fix/undici-6.29.1.tgz --strip-components=1 \
        -C /usr/lib/node_modules/npm/node_modules/undici/ && \
    rm -rf /tmp/be-fix

# Install Maven
ENV MAVEN_VERSION=3.10.2
ENV MAVEN_HOME=/opt/apache-maven-${MAVEN_VERSION}

RUN curl -Lso "/tmp/apache-maven-${MAVEN_VERSION}-bin.tar.gz" \
    "https://dlcdn.apache.org/maven/maven-3/${MAVEN_VERSION}/binaries/apache-maven-${MAVEN_VERSION}-bin.tar.gz" && \
    tar xzf "/tmp/apache-maven-${MAVEN_VERSION}-bin.tar.gz" -C /opt && \
    rm "/tmp/apache-maven-${MAVEN_VERSION}-bin.tar.gz"

ENV PATH=${MAVEN_HOME}/bin:${PATH}

# Install JDKs (11, 17, 21) with multi-architecture support
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
RUN ARCH=${TARGETARCH:-$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/')} && \
    case ${ARCH} in \
        amd64)  JDK_ARCH="x64"     ;; \
        arm64)  JDK_ARCH="aarch64" ;; \
        *)      printf "Unsupported arch %s\n" "${ARCH}" && exit 1 ;; \
    esac && \
    mkdir -p /usr/lib/jvm && \
    \
    # JDK 11
    curl -Ls "https://github.com/adoptium/temurin11-binaries/releases/download/jdk-11.0.28%2B6/OpenJDK11U-jdk_${JDK_ARCH}_linux_hotspot_11.0.28_6.tar.gz" \
        -o /tmp/OpenJDK11U-jdk.tar.gz && \
    tar -xzf /tmp/OpenJDK11U-jdk.tar.gz -C /usr/lib/jvm && \
    mv /usr/lib/jvm/jdk-11.0.28+6 /usr/lib/jvm/jdk-11 && \
    rm /tmp/OpenJDK11U-jdk.tar.gz && \
    \
    # JDK 17
    curl -Ls "https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.16%2B8/OpenJDK17U-jdk_${JDK_ARCH}_linux_hotspot_17.0.16_8.tar.gz" \
        -o /tmp/OpenJDK17U-jdk.tar.gz && \
    tar -xzf /tmp/OpenJDK17U-jdk.tar.gz -C /usr/lib/jvm && \
    mv /usr/lib/jvm/jdk-17.0.16+8 /usr/lib/jvm/jdk-17 && \
    rm /tmp/OpenJDK17U-jdk.tar.gz && \
    \
    # JDK 21
    curl -Ls "https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.8%2B9/OpenJDK21U-jdk_${JDK_ARCH}_linux_hotspot_21.0.8_9.tar.gz" \
        -o /tmp/OpenJDK21U-jdk.tar.gz && \
    tar -xzf /tmp/OpenJDK21U-jdk.tar.gz -C /usr/lib/jvm && \
    mv /usr/lib/jvm/jdk-21.0.8+9 /usr/lib/jvm/jdk-21 && \
    rm /tmp/OpenJDK21U-jdk.tar.gz

# ==============================================================================
# Stage 3: MCP Servers Installation
# ==============================================================================
FROM base AS mcp-servers

# Install official MCP servers (Node.js-based)
WORKDIR /codemie
RUN git clone --depth 1 --recursive https://github.com/modelcontextprotocol/servers.git \
    && rm -rf servers/src/everything

WORKDIR /codemie/servers

# Security: pin brace-expansion >=5.0.9 to fix CVE-2026-14257 (ReDoS in brace-expansion 5.0.7)
# and fast-uri >=3.1.4 (CVE-2026-16221) tree-wide
# Security (EPMCDME-13890): pin >=5.0.9 to fix CVE-2026-69152 (GHSA-rgw5-rvv9-x895 bypasses the prior 5.0.8 cap)
RUN npm pkg set 'overrides.brace-expansion'='>=5.0.9' 'overrides.fast-uri'='>=3.1.4' && \
    rm -f package-lock.json

RUN --mount=type=cache,target=/root/.npm \
    npm install && npm run build && npm run link-all

# Install EPAM MCP servers (postgres, puppeteer)
WORKDIR /codemie
COPY mcp-servers ./mcp-servers

# Build postgres-typescript
WORKDIR /codemie/mcp-servers/postgres-typescript
RUN --mount=type=cache,target=/root/.npm \
    npm install && npm run build && npm link

# Build puppeteer-typescript
WORKDIR /codemie/mcp-servers/puppeteer-typescript
RUN --mount=type=cache,target=/root/.npm \
    npm install && npm run build && npm link

# Install fetch-mcp
RUN mkdir -p /codemie/additional-tools && \
    git clone --depth 1 https://github.com/zcaceres/fetch-mcp.git /codemie/additional-tools/fetch-mcp
WORKDIR /codemie/additional-tools/fetch-mcp
RUN npm pkg set 'overrides.picomatch'='>=4.0.4' && \
    rm -f package-lock.json
# Security (EPMCDME-18209, EPMCDME-18210): --omit=dev skips the bundled Go tsc (stdlib/x-text CVEs); not needed at runtime
RUN --mount=type=cache,target=/root/.npm \
    npm install --omit=dev

# Copy GitHub MCP Server binary from build stage
COPY --from=github-mcp-build /bin/github-mcp-server /codemie/additional-tools/github-mcp-server/github-mcp-server

# ==============================================================================
# Stage 4: Python Application Build
# ==============================================================================
FROM mcp-servers AS app-builder

ENV PYTHONDONTWRITEBYTECODE=1

# Install Poetry for Python dependency management and configure venv in project directory
RUN pip install --no-cache-dir poetry==2.2.0 && \
    poetry config virtualenvs.in-project true

# Copy Python application dependency manifests and package metadata
WORKDIR /codemie/codemie-mcp-connect
COPY pyproject.toml poetry.lock README.md ./
COPY scripts/ ./scripts/

# Install Python dependencies only (without the package itself for better caching)
RUN --mount=type=cache,target=/root/.cache/pypoetry \
    poetry install --without dev --no-root --no-interaction

# Copy application source code
COPY src/ ./src/

# Install the package itself now that source code is available
RUN --mount=type=cache,target=/root/.cache/pypoetry \
    poetry install --only-root --no-interaction \
    && rm -rf /codemie/codemie-mcp-connect/.venv/lib/python3.12/site-packages/pip \
              /codemie/codemie-mcp-connect/.venv/lib/python3.12/site-packages/pip-*.dist-info \
              /codemie/codemie-mcp-connect/.venv/bin/pip*

# ==============================================================================
# Stage 5: Runtime - Final Production Image
# ==============================================================================
FROM mcp-servers AS runtime

# Install uv (fast Python package manager) system-wide
# hadolint ignore=DL4006
RUN curl -LsSf https://astral.sh/uv/install.sh | sh && \
    if [ -f "/root/.local/bin/uv" ]; then \
        mv /root/.local/bin/uv /usr/local/bin/uv; \
        mv /root/.local/bin/uvx /usr/local/bin/uvx; \
    else \
        echo "Warning: uv not found at /root/.local/bin/uv after install"; \
    fi && \
    (rmdir --ignore-fail-on-non-empty /root/.local/bin 2>/dev/null || true) && \
    (rm -rf /root/.local/share/uv 2>/dev/null || true)

# hadolint ignore=DL3008
RUN echo "Removing vulnerable packages: linux-libc-dev" && \
    apt-get purge -y linux-libc-dev && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

# Create codemie user
RUN groupadd --gid 1001 codemie && \
    useradd --uid 1001 --gid 1001 --shell /bin/bash --create-home codemie

# Copy Python application with virtual environment from app-builder stage
WORKDIR /codemie/codemie-mcp-connect
COPY --from=app-builder /codemie/codemie-mcp-connect/.venv ./.venv
COPY --from=app-builder /codemie/codemie-mcp-connect/src ./src
COPY --from=app-builder /codemie/codemie-mcp-connect/scripts ./scripts

# Copy helper scripts and add to PATH (owned by root, executable by all)
# Using --chown=root:root ensures codemie user cannot modify/delete these scripts
COPY --chown=root:root --chmod=755 create_python_venv.sh /usr/local/bin/create_python_venv.sh
COPY --chown=root:root --chmod=755 run_in_python_venv.sh /usr/local/bin/run_in_python_venv.sh

# Copy uv constraint file to pin mcp SDK for uvx-run tools (e.g. mcp-server-fetch)
COPY --chown=root:root --chmod=644 uv-constraints.txt /etc/uv-constraints.txt

# Copy startup script that runs Uvicorn (owned by root)
COPY --chown=root:root --chmod=755 start.sh /usr/local/bin/start.sh

# Security (EPMCDME-17441): disable the Base64 intrinsic to mitigate CVE-2026-114938 (Java4Shell) in JDK 17/21
# A wrapper is used instead of JAVA_TOOL_OPTIONS because stdio MCP servers are spawned with a whitelisted
# environment (HOME, LOGNAME, PATH, SHELL, TERM, USER) and would not inherit it.
# The flag is passed without IgnoreUnrecognizedVMOptions so a wrong flag name fails the build.
# TODO: Remove once Temurin 17.0.21.1+ and 21.0.13.1+ are GA and the JDK pins are bumped
COPY --chown=root:root --chmod=755 java-wrapper.sh /tmp/java-wrapper.sh
RUN for jdk in /usr/lib/jvm/jdk-17 /usr/lib/jvm/jdk-21; do \
        "${jdk}/bin/java" -XX:-UseBASE64Intrinsics -version && \
        mv "${jdk}/bin/java" "${jdk}/bin/java.real" && \
        install -m 755 /tmp/java-wrapper.sh "${jdk}/bin/java"; \
    done && \
    rm /tmp/java-wrapper.sh

# Set permissions for codemie user (application code remains root-owned to prevent runtime modification)
RUN chmod -R o+rX /codemie /usr/lib/jvm "${MAVEN_HOME}"

# Switch to codemie user and set user workspace so MCP tools (Playwright screenshots, artifacts) execute in writable directory
USER codemie
WORKDIR /home/codemie

# Set PATH to include:
# - Python venv binaries
# - uv (system-wide)
# - Maven
# - Helper scripts (in /usr/local/bin)
ENV PATH=/codemie/codemie-mcp-connect/.venv/bin:/usr/local/bin:${MAVEN_HOME}/bin:${PATH}

# Pin mcp SDK for all uvx tool installs (mcp-server-fetch uses McpError removed in mcp>=2.0.0)
ENV UV_CONSTRAINT=/etc/uv-constraints.txt

# Prevent Python from writing .pyc bytecode files to disk at runtime
ENV PYTHONDONTWRITEBYTECODE=1

# Default port (can be overridden via PORT environment variable)
ENV PORT=3000

# Expose port (documentation only)
EXPOSE ${PORT}

# Configure health check using PORT variable
HEALTHCHECK --interval=30s --timeout=5s --retries=3 \
    CMD curl -f http://localhost:${PORT}/health || exit 1

# Run FastAPI application with Uvicorn via startup script
CMD ["start.sh"]
