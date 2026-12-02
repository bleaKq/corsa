FROM node:24-bookworm-slim
WORKDIR /app/server
COPY server/package.json server/package-lock.json ./
# better-sqlite3 may need compiling when no prebuilt binary matches this Node; build tools are removed after.
RUN apt-get update && apt-get install -y --no-install-recommends python3 make g++ \
 && npm ci --omit=dev \
 && apt-get purge -y python3 make g++ && apt-get autoremove -y && rm -rf /var/lib/apt/lists/*
COPY server/ ./
COPY web/ ../web/
RUN mkdir -p db tiles && chown -R node:node /app
USER node
ENV PORT=4000
EXPOSE 4000
# First start builds the GTFS DB into the mounted volume.
CMD ["sh", "-c", "[ -f db/gtfs.db ] || node import-gtfs.mjs; exec node index.mjs"]
