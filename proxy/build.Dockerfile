FROM rust:1.88-slim-bookworm AS build
WORKDIR /src
COPY Cargo.toml Cargo.lock build.rs ./
COPY res ./res
COPY src ./src
RUN cargo build --release --locked

FROM scratch
COPY --from=build /src/target/release/lazymc /lazymc
