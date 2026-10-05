# syntax=docker/dockerfile:1
FROM node:24-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev

FROM node:24-alpine AS runtime
WORKDIR /app
ENV NODE_ENV=production PORT=3000
ARG APP_VERSION=dev
ENV APP_VERSION=$APP_VERSION
# Tracabilite : la version ET le commit exact sont lisibles sur l image
# (docker image inspect / docker service inspect), pas seulement dans le tag.
ARG VCS_REF=inconnu
LABEL org.opencontainers.image.title="nebula-worker-medias" \
      org.opencontainers.image.version="$APP_VERSION" \
      org.opencontainers.image.revision="$VCS_REF"
COPY --from=deps /app/node_modules ./node_modules
COPY src ./src
# Le volume de traces est monte sur /data. S il n existe pas dans l image,
# Docker le cree en root et le worker (utilisateur node) ne peut pas y
# ecrire : EACCES, puis message rejete et perdu. Cree ici, le volume
# herite de ce proprietaire a sa premiere utilisation.
RUN mkdir -p /data && chown node:node /data
USER node
EXPOSE 3000
HEALTHCHECK --interval=10s --timeout=3s --start-period=40s --retries=3 \
  CMD ["node","-e","require('node:http').get('http://127.0.0.1:'+(process.env.PORT||3000)+'/health',r=>process.exit(r.statusCode===200?0:1)).on('error',()=>process.exit(1))"]
CMD ["node","src/index.js"]
