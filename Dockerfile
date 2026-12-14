FROM golang:1.26.7-bookworm AS build
WORKDIR /build
COPY bridge/ /overlay/
RUN git init musicbot \
    && git -C musicbot fetch --depth=1 https://github.com/liuran001/MusicBot-Go.git 05df3b4755595b52a07d4e4b4a99af12dae51718 \
    && git -C musicbot checkout --detach FETCH_HEAD \
    && mkdir -p musicbot/cmd/coda-musicbot \
    && cp /overlay/command/* musicbot/cmd/coda-musicbot/ \
    && cp /overlay/kugou/coda_source.go musicbot/plugins/kugou/ \
    && go -C musicbot mod edit -require=github.com/lib/pq@v1.10.9 \
    && go -C musicbot mod download github.com/lib/pq \
    && CGO_ENABLED=0 go -C musicbot build -trimpath -o /out/coda-musicbot ./cmd/coda-musicbot

FROM debian:bookworm-slim
RUN apt-get update && apt-get install --no-install-recommends -y ca-certificates \
    && rm -rf /var/lib/apt/lists/*
COPY --from=build /out/coda-musicbot /usr/local/bin/coda-musicbot
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/coda-musicbot"]
