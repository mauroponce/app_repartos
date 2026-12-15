# syntax=docker/dockerfile:1
FROM ruby:3.4.13-slim-bookworm AS base
WORKDIR /rails
ENV BUNDLE_PATH=/usr/local/bundle
RUN apt-get update -qq && apt-get install --no-install-recommends -y libpq5 libvips curl ca-certificates && rm -rf /var/lib/apt/lists/*

FROM base AS application-dependencies
RUN apt-get update -qq && apt-get install --no-install-recommends -y build-essential git libpq-dev && rm -rf /var/lib/apt/lists/*
COPY Gemfile Gemfile.lock .ruby-version ./
RUN bundle install --jobs 4 && bundle exec bootsnap precompile --gemfile

FROM application-dependencies AS application
COPY . .
ENTRYPOINT ["/rails/bin/docker-entrypoint"]
EXPOSE 3000
CMD ["bin/rails", "server", "-b", "0.0.0.0"]

FROM node:24.19.0-bookworm-slim AS node
FROM application-dependencies AS ci
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx && apt-get update -qq && apt-get install --no-install-recommends -y python3 shellcheck && rm -rf /var/lib/apt/lists/*
COPY package.json package-lock.json ./
RUN npm ci && npx playwright install --with-deps chromium
COPY . .
ENTRYPOINT ["/rails/bin/docker-entrypoint"]
ENV RAILS_ENV=test CI=true
CMD ["bin/ci"]

# Keep the default docker compose build suitable for local bind mounts.
FROM application AS development
