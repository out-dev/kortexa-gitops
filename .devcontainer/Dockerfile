FROM mcr.microsoft.com/devcontainers/base:ubuntu26.04
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        dnsutils \
        python3 \
        python3-venv \
    && localedef -i en_US -f UTF-8 en_US.UTF-8 \
    && rm -rf /var/lib/apt/lists/*
RUN useradd --create-home --shell /bin/bash kortexa \
    && install -d -o kortexa -g kortexa -m 0700 \
      /home/kortexa/.ssh /home/kortexa/.azure /home/kortexa/.kube /home/kortexa/.codex
ENV LANG=en_US.UTF-8
# Install the pinned Kubernetes client for operator access.
COPY install-tools.sh /tmp/install-tools.sh
RUN bash /tmp/install-tools.sh kubectl && rm /tmp/install-tools.sh
USER kortexa
