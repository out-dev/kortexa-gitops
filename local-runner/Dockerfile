FROM ubuntu:26.04

ARG DEBIAN_FRONTEND=noninteractive
ARG RUNNER_VERSION=2.338.2

# Install the runner tools and configure the Terraform and Azure CLI package repositories.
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
    && curl -fsSL https://apt.releases.hashicorp.com/gpg \
        | gpg --dearmor -o /etc/apt/keyrings/hashicorp-archive-keyring.gpg \
    && chmod a+r /etc/apt/keyrings/hashicorp-archive-keyring.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(. /etc/os-release && echo \"$VERSION_CODENAME\") main" \
        > /etc/apt/sources.list.d/hashicorp.list \
    && curl -fsSL https://packages.microsoft.com/keys/microsoft.asc \
        | gpg --dearmor -o /etc/apt/keyrings/microsoft.gpg \
    && chmod a+r /etc/apt/keyrings/microsoft.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/microsoft.gpg] https://packages.microsoft.com/repos/azure-cli/ $(lsb_release -cs) main" \
        > /etc/apt/sources.list.d/azure-cli.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends azure-cli terraform \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir --parents /opt/actions-runner \
    && curl --fail --location --silent --show-error \
        "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz" \
        --output /tmp/actions-runner.tar.gz \
    && tar --extract --gzip --file /tmp/actions-runner.tar.gz --directory /opt/actions-runner \
    && rm /tmp/actions-runner.tar.gz \
    && /opt/actions-runner/bin/installdependencies.sh

COPY entrypoint.sh /entrypoint.sh

RUN chmod +x /entrypoint.sh

ENV RUNNER_ALLOW_RUNASROOT=1 \
    RUNNER_URL=https://github.com/out-dev/kortexa-gitops \
    RUNNER_NAME=kortexa-gitops-runner \
    RUNNER_LABELS=kortexa-gitops-runner \
    RUNNER_WORKDIR=_work

WORKDIR /opt/actions-runner

ENTRYPOINT ["/entrypoint.sh"]
