# Build from the repo root: docker build -f server/Dockerfile .
# dart:stable (major tag, no digest) so security patches arrive on rebuild;
# the SDK must satisfy `sdk: ^3.12.0` in the workspace pubspecs.
FROM dart:stable AS build
WORKDIR /src
COPY pubspec.yaml pubspec.lock ./
COPY packages/roulette_engine/ packages/roulette_engine/
COPY packages/roulette_protocol/ packages/roulette_protocol/
COPY server/ server/
# The workspace also lists the Flutter app, which a plain Dart SDK cannot
# resolve. The server does not depend on it, so drop it from the workspace.
RUN sed -i '/^  - app$/d' pubspec.yaml \
 && dart pub get \
 && mkdir -p /app \
 && dart compile exe server/bin/server.dart -o /app/server

# /runtime/ holds the libc, certificates and passwd entries the AOT binary
# needs; nothing else (no shell, no source) reaches the final image.
FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /app/server /app/server
USER 65534:65534
EXPOSE 8080
ENTRYPOINT ["/app/server"]
