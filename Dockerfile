# syntax=docker/dockerfile:1

# Go Version
ARG GO_VERSION="1.26.12"
ARG GO_IMAGE_DIGEST="sha256:a04f08a0419e7c990de54ba771f8c313132fba42950480fe601c5396b212811e"
# WASMVM Version
ARG WASMVM_VERSION="v2.2.11"
ARG WASMVM_SHA256="fddb681e52fcc409b2bd51af1f4e9692506d0617ce6095f37a8fc66f1b5cf3b6"

FROM golang:${GO_VERSION}-alpine3.24@${GO_IMAGE_DIGEST} AS builder

WORKDIR /src

RUN apk add --no-cache binutils-gold build-base ca-certificates curl file git linux-headers

COPY go.mod go.sum ./
RUN --mount=type=cache,target=/root/.cache/go-build \
    --mount=type=cache,target=/go/pkg/mod \
    test "$(go env GOVERSION)" = "go1.26.12" \
    && go mod download

ARG TARGETARCH
ARG WASMVM_VERSION
ARG WASMVM_SHA256

RUN --mount=type=cache,target=/go/pkg/mod \
    test "${TARGETARCH}" = "amd64" \
    && test "$(go list -mod=readonly -m -f '{{.Version}}' github.com/CosmWasm/wasmd)" = "v0.54.12" \
    && test "$(go list -mod=readonly -m -f '{{.Version}}' github.com/CosmWasm/wasmvm/v2)" = "${WASMVM_VERSION}" \
    && test "$(go list -mod=readonly -m -f '{{.Version}}' github.com/cometbft/cometbft)" = "v0.38.27" \
    && curl --fail --location --retry 3 --silent --show-error \
      "https://github.com/CosmWasm/wasmvm/releases/download/${WASMVM_VERSION}/libwasmvm_muslc.x86_64.a" \
      -o /lib/libwasmvm_muslc.x86_64.a \
    && echo "${WASMVM_SHA256}  /lib/libwasmvm_muslc.x86_64.a" | sha256sum -c -

COPY . .

ARG VERSION
ARG COMMIT

RUN --mount=type=cache,target=/root/.cache/go-build \
    --mount=type=cache,target=/go/pkg/mod \
    test -n "${VERSION}" \
    && test -n "${COMMIT}" \
    && CGO_ENABLED=1 GOOS=linux GOARCH=amd64 GOWORK=off go build \
    -mod=readonly \
    -tags "netgo,muslc" \
    -ldflags "-X github.com/cosmos/cosmos-sdk/version.Name=FirmaChain \
    -X github.com/cosmos/cosmos-sdk/version.AppName=firmachaind \
    -X github.com/cosmos/cosmos-sdk/version.Version=${VERSION} \
    -X github.com/cosmos/cosmos-sdk/version.Commit=${COMMIT} \
    -X github.com/cosmos/cosmos-sdk/version.BuildTags=netgo,muslc \
    -w -s -linkmode=external -extldflags '-Wl,-z,muldefs -static'" \
    -trimpath \
    -o /out/firmachaind \
    ./cmd/firmachaind \
    && file /out/firmachaind | grep -Eq "ELF 64-bit.*x86-64.*statically linked"

FROM scratch AS binary

COPY --from=builder /out/firmachaind /firmachaind

FROM alpine:3.20 AS runner

RUN apk add --no-cache ca-certificates curl jq \
    && addgroup -S -g 10001 firmachain \
    && adduser -S -D -H -u 10001 -G firmachain firmachain \
    && install -d -o firmachain -g firmachain /var/lib/firmachain

COPY --from=builder /out/firmachaind /usr/local/bin/firmachaind

ENV HOME="/var/lib/firmachain"

WORKDIR /var/lib/firmachain
USER 10001:10001

# REST, gRPC, CometBFT P2P, CometBFT RPC ports
EXPOSE 1317 9090 26656 26657

ENTRYPOINT ["/usr/local/bin/firmachaind"]
CMD ["start", "--home", "/var/lib/firmachain"]
