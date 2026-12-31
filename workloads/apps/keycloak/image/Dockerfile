# Keep the exact Keycloak 26.8.4 image deployed in both clusters.
FROM quay.io/keycloak/keycloak:26.8.4@sha256:d6fa62cdbf02f731d58ecc23d26dc90d3696a7bd839d6452189ad19b454bb165

# Install the unpacked themes for the existing non-root Keycloak user.
COPY --chown=1000:0 themes/kortexa/ /opt/keycloak/themes/kortexa/

# Serve the same artwork under both the login and admin resource paths.
COPY --chown=1000:0 themes/kortexa/login/resources/img/wordmark.svg \
    themes/kortexa/login/resources/img/architecture.svg /opt/keycloak/themes/kortexa/admin/resources/img/

# Default to Kortexa sign-in and administration across realms, including master.
ENV KC_SPI_THEME__DEFAULT=kortexa
