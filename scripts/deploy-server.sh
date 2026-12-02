#!/bin/sh
# Ships server/ and web/ to the VPS and rebuilds the container. Run from the repo root.
set -e
tar czf - --exclude=node_modules --exclude=server/db --exclude=server/tiles --exclude=.claude \
  Dockerfile .dockerignore compose.yaml server web |
  ssh root@169.58.110.90 'tar xzf - -C /opt/corsa && cd /opt/corsa && docker compose up -d --build'
