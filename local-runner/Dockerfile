FROM ubuntu:26.04

ARG DEBIAN_FRONTEND=noninteractive
ARG RUNNER_VERSION=2.338.2
ARG HELM_VERSION=4.3.2
ARG KUBECTL_VERSION=1.36.7
ARG FLUX_VERSION=2.10.1

# Install the runner tools and configure the Azure CLI package repository.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        gpg \
        jq \
        lsb-release \
        openssh-client \
        python3 \
        unzip \
    && install -d -m 0755 /etc/apt/keyrings \
    && curl -fsSL https://packages.microsoft.com/keys/microsoft.asc \
        | gpg --dearmor -o /etc/apt/keyrings/microsoft.gpg \
    && chmod a+r /etc/apt/keyrings/microsoft.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/microsoft.gpg] https://packages.microsoft.com/repos/azure-cli/ $(lsb_release -cs) main" \
        > /etc/apt/sources.list.d/azure-cli.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends azure-cli openssl \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir --parents /opt/actions-runner \
    && curl --fail --location --silent --show-error \
        "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz" \
        --output /tmp/actions-runner.tar.gz \
    && tar --extract --gzip --file /tmp/actions-runner.tar.gz --directory /opt/actions-runner \
    && rm /tmp/actions-runner.tar.gz \
    && /opt/actions-runner/bin/installdependencies.sh

COPY entrypoint.sh /entrypoint.sh

# Install pinned, checksum-verified Kubernetes tools for the x64 runner.
COPY install-tools.sh /tmp/install-tools.sh
RUN bash /tmp/install-tools.sh && rm /tmp/install-tools.sh
RUN chmod +x /entrypoint.sh

ENV RUNNER_ALLOW_RUNASROOT=1 \
    KUBECONFIG=/root/.kube/config \
    RUNNER_URL=https://github.com/out-dev/kortexa-gitops \
    RUNNER_NAME=kortexa-gitops-runner \
    RUNNER_LABELS=kortexa-gitops-runner \
    RUNNER_WORKDIR=_work

WORKDIR /opt/actions-runner

ENTRYPOINT ["/entrypoint.sh"]
