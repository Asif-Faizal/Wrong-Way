# Run tools/build.sh server first: it puts the browser version into web/.
FROM golang:1.27-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /wrong-way-server .

FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/
COPY --from=build /wrong-way-server /wrong-way-server
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/wrong-way-server"]
