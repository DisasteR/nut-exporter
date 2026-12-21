# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow
[Semantic Versioning](https://semver.org/). Before 1.0.0, a minor version may change metric
names or configuration.

## [0.4.1] - 2026-12-21

### Security

- Build with Go 1.27.5 (`go.mod`, the build image and `scripts/compare/scrapecheck`), which fixes
  GO-2026-7052 (`net/http`, CPU use when a reverse proxy forwards many trailers) and GO-2026-7038
  (`encoding/json`, memory use when decoding). `govulncheck` reports both as reachable: the first
  through the HTTP server, the second through the JSON encoder of `/inventory` and the comparison
  bench tools. The exporter serves plain HTTP (no HTTP/2 negotiated), uses no reverse proxy and
  decodes no JSON. Released images up to v0.4.0 are built with Go 1.27.4.

## [0.4.0] - 2026-12-02

### Added

- `nut_exporter_build_info` has a `revision` label: the commit set at build time, else the one the
  Go toolchain records (12 characters, `-dirty` for a modified tree). A binary built without a
  version reports `devel-<revision>` instead of `dev` when the commit is known.

### Changed

- A scraper that offers text format 1.0.0 (Prometheus 3 does) now gets `text/plain;
  version=1.0.0` instead of `0.0.4`, with the same series and values (`prometheus/common` 0.74.0;
  checked on 725 UPSes with the Prometheus 3.16 parser).
- Releases run `.github/workflows/release.yml`: the image is built and smoke-tested (amd64, and
  arm64 under emulation) in a registry inside the job, then only that digest is copied to
  ghcr.io and tagged; the GitHub release carries the binaries (linux/amd64, linux/arm64),
  the licence files and `SHA256SUMS`. A published version is never replaced.
- No more `sha-<commit>` image tag: two versions on one commit would compete for it. The
  release notes give the image digest.
- The image is the static binary alone on `scratch` (was distroless) and runs as `nobody`
  (65534, was `nonroot` 65532): a configuration file readable only by UID or GID 65532 must be
  made readable by 65534. Labels `org.opencontainers.image.*` (title, description, source,
  licenses, version, revision) are set in the image itself.

## [0.3.0] - 2026-11-25

### Changed

- `nut_variable_type_info` no longer exports the `NUMBER` token, which upsd gives to every
  variable not flagged as a string: one series less per variable. `RW`, `ENUM`, `RANGE` and
  `STRING:<len>` stay; the raw `GET TYPE` answer stays in `/inventory`.

## [0.2.0] - 2026-11-09

### Changed

- `-nut.server` labels its server `default`, or the new `-nut.name`, instead of the address: a
  new address, or a move to a configuration file with the same `name`, keeps the series. Rename
  the `server` label in queries that used the address.

## [0.1.0] - 2026-11-09

First release.

### Added

- Collection of every variable of every UPS of one or more upsd servers in one scrape, read-only
  (no `SET`, `INSTCMD` or `LOGIN`, no NUT credentials), with per-server and per-UPS failure
  isolation, connection and command timeouts, and response size limits.
- Metrics named after the NUT catalogue (`docs/nut-names.txt` at NUT `1c4ab78`, 357 families) with
  the unit NUT states: `nut_battery_charge_percent`, `nut_input_voltage_volts{phase}`,
  `nut_outlet_current_amperes{outlet}`...; other numeric variables in `nut_variable_value`.
- Text variables in `nut_variable_info{variable,value}`, value verbatim; dates also as
  `nut_variable_timestamp_seconds`; hardware identity in `nut_device_info`; `ups.status` flags
  in `nut_ups_status{flag}`.
- Logins, client sessions, instant commands, writable variables and their type, enum and range
  (metadata refreshed in the background).
- Health and guard metrics: `nut_server_up`, `nut_ups_up`, `nut_query_success`,
  `nut_query_error_info`, `nut_suppressed`, `nut_server_suppressed`.
- `/inventory`: JSON snapshot of every raw value, query state and export decision.
- Guards against cardinality: label length, value churn, UPSes per server, series per UPS.
- Configuration: `-nut.server` or a YAML file (filters, classification overrides, guards,
  timeouts); listens on `:9199`.
- Container image `ghcr.io/disaster/nut-exporter` (linux/amd64, linux/arm64), distroless,
  non-root, with SBOM, build provenance and the licence files of every compiled-in module.

### Known limitations

- Filters and classification overrides apply to every server and UPS (per-UPS series can be
  dropped with Prometheus `metric_relabel_configs`).
- Values pass through unchanged: a driver reporting a wrong unit is not corrected.
- Validated against the NUT device dump library (725 dumps) and upsd 2.7.4; not yet run in
  production.

[0.4.1]: https://github.com/DisasteR/nut-exporter/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/DisasteR/nut-exporter/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/DisasteR/nut-exporter/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/DisasteR/nut-exporter/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/DisasteR/nut-exporter/releases/tag/v0.1.0
