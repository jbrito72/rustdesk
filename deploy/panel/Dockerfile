# syntax=docker/dockerfile:1.7
#
# Hardened build of lantongxue/rustdesk-api-server-pro (community admin panel/API
# for RustDesk), pinned to the exact commit that was code-reviewed.
#
#   docker buildx build --platform linux/amd64 -t rd-panel:<ref7> --load deploy/panel
#
# What differs from upstream's image:
#   - source pinned to a commit (no :latest), base images pinned to a minor tag
#   - Go modules bumped to fixed versions (gomod/): govulncheck on the binary is clean
#   - patches/ applied: backend (404 handler no longer dumps headers/tokens to the log),
#     frontend (English default language, untranslated login messages)
#   - frontend installed with --frozen-lockfile
#   - non-root user, no tzdata dependency (-tags timetzdata), no shell scripts baked in
ARG PANEL_REF=749b84fac1eb22e1278f3453dd9c02f2eac896a4

FROM scratch AS src
ARG PANEL_REF
ADD https://github.com/lantongxue/rustdesk-api-server-pro.git#${PANEL_REF} /

FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS gobuild
ARG TARGETOS
ARG TARGETARCH
RUN apk add --no-cache patch
COPY --from=src / /src
COPY patches/backend /patches
COPY gomod /gomod
WORKDIR /src
RUN for p in /patches/*.patch; do echo "applying $p"; patch -p1 < "$p"; done
WORKDIR /src/backend
RUN cp /gomod/go.mod /gomod/go.sum . \
 && CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags="-s -w" -tags timetzdata -o /out/panel .

FROM --platform=$BUILDPLATFORM node:20-alpine AS webbuild
RUN npm install -g pnpm@9 && apk add --no-cache patch
COPY --from=src /soybean-admin /frontend
COPY patches/frontend /patches
WORKDIR /frontend
# patches are relative to the repo root (a/soybean-admin/...), hence -p2 from inside /frontend
RUN for p in /patches/*.patch; do echo "applying $p"; patch -p2 < "$p"; done
RUN rm -rf node_modules && pnpm install --frozen-lockfile && pnpm build

FROM alpine:3.22
RUN addgroup -g 10001 app \
 && adduser -D -H -u 10001 -G app app \
 && mkdir -p /app/data \
 && chown app:app /app/data
COPY --from=gobuild /out/panel /app/panel
COPY --from=webbuild /frontend/dist /app/dist
# server.yaml and server.db live in the mounted /app/data (the binary reads ./server.yaml)
WORKDIR /app/data
USER 10001:10001
EXPOSE 8080
ENTRYPOINT ["/app/panel"]
CMD ["start"]
