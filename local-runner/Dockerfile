FROM ghcr.io/out-dev/kortexa-local-runner-base:latest

ARG DEBIAN_FRONTEND=noninteractive
ARG RUNNER_VERSION=2.338.2

RUN mkdir --parents /opt/actions-runner \
    && curl --fail --location --silent --show-error \
        "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz" \
        --output /tmp/actions-runner.tar.gz \
    && tar --extract --gzip --file /tmp/actions-runner.tar.gz --directory /opt/actions-runner \
    && rm /tmp/actions-runner.tar.gz \
    && /opt/actions-runner/bin/installdependencies.sh

COPY entrypoint.sh /entrypoint.sh

# Resolve standard OpenSSH paths inside the shared runner volume.
RUN chmod +x /entrypoint.sh \
    && if [ -d /root/.ssh ]; then rmdir /root/.ssh; fi \
    && ln -s /root/.kortexa/ssh /root/.ssh

ENV RUNNER_ALLOW_RUNASROOT=1 \
    RUNNER_URL=https://github.com/out-dev/kortexa-gitops \
    RUNNER_NAME=kortexa-gitops-runner \
    RUNNER_LABELS=kortexa-gitops-runner \
    RUNNER_WORKDIR=_work

WORKDIR /opt/actions-runner

ENTRYPOINT ["/entrypoint.sh"]
