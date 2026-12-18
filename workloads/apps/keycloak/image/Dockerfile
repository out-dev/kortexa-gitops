# Keep the exact Keycloak 26.8.2 image deployed in both clusters.
FROM quay.io/keycloak/keycloak:26.8.2@sha256:b12c63c23040beff917078db3d32acfefae21383dc96362cd4b47dd7a9e3ec43

# Install the unpacked login theme for the existing non-root Keycloak user.
COPY --chown=1000:0 themes/kortexa/ /opt/keycloak/themes/kortexa/
