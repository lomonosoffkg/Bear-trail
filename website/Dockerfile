FROM node:22-bookworm-slim
WORKDIR /app
COPY --chown=node:node index.html server.mjs ./
COPY --chown=node:node vendor/leaflet ./vendor/leaflet
USER node
ENV PORT=8080
EXPOSE 8080
CMD ["node", "server.mjs"]
