FROM node:26-slim AS node
WORKDIR /root
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Install dependencies from the manifests alone, so that the install is reused
# until they change.  The build args differ on every deploy, so they come after
# it for the same reason.
RUN npm install --global pnpm@12
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
RUN pnpm install --frozen-lockfile

# Build static files
ARG GIT_VERSION="master"
ENV GIT_VERSION=$GIT_VERSION
ARG GIT_COMMIT=""
ENV GIT_COMMIT=$GIT_COMMIT
ARG GIT_BRANCH="master"
ENV GIT_BRANCH=$GIT_BRANCH
COPY . /root
RUN pnpm run build:prod


FROM python:3.15-slim-trixie

LABEL maintainer="git@albertyw.com"
EXPOSE 5000
HEALTHCHECK --interval=5s --timeout=3s CMD ["bin/healthcheck.sh"]
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Set locale
ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8
ENV DEBIAN_FRONTEND=noninteractive

# Install dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl locales                                `: Basic-packages` \
    supervisor                                  `: Runnning python in daemon mode` \
    rsync                                       `: Updating static files in place` \
    && localedef -i en_US -c -f UTF-8 -A /usr/share/locale/locale.alias en_US.UTF-8 \
    && rm -rf /var/lib/apt/lists/*

# Set up directory structures
WORKDIR /var/www/app
# Copy only what the runtime needs.  This deliberately leaves the .env files
# out of the image: they hold server-side secrets, which anyone who can pull
# the image could otherwise read out of the layer.  bin/deploy.sh bind-mounts
# .env at run time instead.
# Dependencies install before the source is copied so that a code change does
# not reinstall them.  pyproject.toml declares no modules, so the install needs
# nothing else.
COPY pyproject.toml ./
RUN pip install --no-cache-dir -e .
COPY app ./app
COPY bin ./bin
COPY config ./config
COPY static/img ./static/img
COPY --from=node /root/static/gen ./static/gen

# syspath.git_root looks for a .git entry to locate the project root, and the
# repository itself is not shipped, so leave an empty marker behind.
# The application then runs unprivileged: supervisord starts as root so it can
# set up the bind-mounted directories, then drops to www-data for the gunicorn
# program (see config/supervisord.conf).  The code stays owned by root so that
# the application cannot modify itself.
RUN mkdir -p .git logs/gunicorn logs/supervisord static/mount

# Set startup script
CMD ["bin/start.sh"]
