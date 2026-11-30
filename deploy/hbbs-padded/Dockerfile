# syntax=docker/dockerfile:1.7
# hbbs (RustDesk ID/rendezvous server) with short UDP replies padded.
# Build through build.sh (it prepares the pinned, patched source as the `src` build context).
FROM --platform=linux/amd64 rust:1.91-bookworm AS build
WORKDIR /src
COPY --from=src . .
RUN cargo build --release --locked --bin hbbs

FROM debian:bookworm-slim
COPY --from=build /src/target/release/hbbs /usr/bin/hbbs
# same layout as the official image: data (keys, db_v2.sqlite3) lives in /root
WORKDIR /root
ENV HOME=/root
