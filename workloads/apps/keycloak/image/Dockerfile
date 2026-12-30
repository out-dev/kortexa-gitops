# Keep the exact Keycloak 26.8.2 image deployed in both clusters.
FROM quay.io/keycloak/keycloak:26.8.2@sha256:b12c63c23040beff917078db3d32acfefae21383dc96362cd4b47dd7a9e3ec43

# Install the unpacked themes for the existing non-root Keycloak user.
COPY --chown=1000:0 themes/kortexa/ /opt/keycloak/themes/kortexa/

# Serve the same artwork under both the login and admin resource paths.
COPY --chown=1000:0 themes/kortexa/login/resources/img/wordmark.svg \
    themes/kortexa/login/resources/img/architecture.svg /opt/keycloak/themes/kortexa/admin/resources/img/

# Default to Kortexa sign-in and administration across realms, including master.
ENV KC_SPI_THEME__DEFAULT=kortexa
