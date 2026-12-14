#!/bin/bash

# This script will build and deploy a new docker image

set -exuo pipefail
IFS=$'\n\t'

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" >/dev/null && pwd )"
cd "$DIR"/.. || exit 1

CONTAINER="$PROJECT_NAME"
PORT="$INTERNAL_PORT"
NETWORK="$CONTAINER"_net
DEPLOY_BRANCH="${1:-}"
set +x  # Do not print contents of .env
source .env
set -x

if [ -n "$DEPLOY_BRANCH" ]; then
    # Update repository
    git fetch -tp
    git checkout "$DEPLOY_BRANCH"
    git pull
fi
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
VERSION="$(git describe --always)"
COMMIT="$(git rev-parse HEAD)"

# Build container and network
docker build \
    --pull \
    --tag "$CONTAINER:$BRANCH" \
    --build-arg GIT_VERSION="$VERSION" \
    --build-arg GIT_COMMIT="$COMMIT" \
    --build-arg GIT_BRANCH="$BRANCH" \
    .
docker network inspect "$NETWORK" &>/dev/null ||
    docker network create --driver bridge "$NETWORK"

# gunicorn trusts X-Forwarded-* only from this address, which is where the
# host's nginx traffic enters the container's network.
GATEWAY="$(docker network inspect "$NETWORK" \
    --format '{{range .IPAM.Config}}{{.Gateway}}{{end}}')"

# Start container
docker stop "$CONTAINER" || true
docker container rm "$CONTAINER" || true
mkdir -p static/mount
docker run \
    --detach \
    --restart=always \
    --publish="127.0.0.1:$PORT:5000" \
    --network="$NETWORK" \
    --env FORWARDED_ALLOW_IPS="$GATEWAY" \
    --mount type=bind,source="$(pwd)"/static/mount,target=/var/www/app/static/mount \
    --mount type=bind,source="$(pwd)"/logs,target=/var/www/app/logs \
    --mount type=bind,source="$(pwd)"/.env,target=/var/www/app/.env,readonly \
    --name="$CONTAINER" "$CONTAINER:$BRANCH"

if [ "$ENV" = "production" ]; then
    if [ "$BRANCH" = "master" ]; then
        # Cleanup docker
        docker system prune --force --filter "until=168h" || true
        docker volume prune --force || true
    fi

    # Update nginx
    sudo cp "$HOME/$PROJECT_NAME/config/nginx/app" "/etc/nginx/sites-enabled/$PROJECT_NAME-app"
    docker exec nginx /etc/init.d/nginx reload
fi
