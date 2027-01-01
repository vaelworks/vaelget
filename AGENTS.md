# Repository Guide

- **Branches:** `dev` intentionally contains only `README.md` and `LICENSE.md`; the prior Rust implementation is archived at the `rust-archive` tag on `prototypes`. Active Blood development lands on `blood`.
- **Toolchain & Layout:** Blood `0.0.29` pinned in `workspace.blood` (`toolchain: "0.0.29"`). All packages live under `lib/`:
  - `lib/core` (`vaelget.core`)
  - `lib/config` (`vaelget.config`)
  - `lib/state` (`vaelget.state`)
  - `lib/env` (`vaelget.env`)
  - `lib/manifest` (`vaelget.manifest`)
  - `lib/vpkg` (`vaelget.vpkg`)
  - `lib/script` (`vaelget.script`, pure-Blood scripting runtime + `VshEvaluator` service + virtual `vaelget/sdk` & `vaelget/config` VaelShell modules)
  - `lib/script_vsh` (`vaelget.script_vsh`, in-process `vaelshell.engine` adapter providing `VshEvaluator.Embedded` for `vaelget.vget`)
  - `lib/registry` (`vaelget.registry`)
  - `lib/ospm` (`vaelget.ospm`)
  - `lib/installer` (`vaelget.installer`)
  - `lib/vget_app` (`vaelget.vget_app`, shared pure-Blood `vget` CLI implementation)
  - `lib/vget` (`vaelget.vget`, entry `vaelget.vget.main`, AWS-LC TLS via `tls.awslc` + embedded VaelShell via `vaelget.script_vsh`)
  - `lib/vget_pure` (`vaelget.vget_pure`, entry `vaelget.vget_pure.main`, pure-Blood TLS & zero-FFI `VshEvaluator.External` for static musl / windows-arm64)
  - `lib/vpm` (`vaelget.vpm`, entry `vaelget.vpm.main`)
- **External dependencies:** `neotales/blood` packages pinned at `v0.0.7` (`neotales.ospm`, `neotales.ospm.core`, `neotales.exec`, `neotales.args`), `vaelworks/vaelshell` (`pkg/engine`) pinned at git rev `0be51c4ccb13d2072c2ff11737ad485e4449e56f` (consumed only by `lib/script_vsh` and `lib/vget`), `vaelworks/vaelenv` pinned at git rev `625596b142b68982f9c4a4c71651de3173e6d776`, and Blood first-party packages (`bsqlite`, `crypto`, `http`, `http.tls`, `semver`, `tar`, `tls`, `tls.awslc`, `toml`, `xz`, `yaml`, `zip`) locked in `package.lock`.
- **Quality gates:** before merging, run `./eng/ci.sh` (or `./eng/ci.sh --build` to also compile `dist/vget` and `dist/vpm`). It executes:
  1. `blood check lib/core lib/config lib/state lib/env lib/manifest lib/vpkg lib/script lib/registry lib/ospm lib/installer lib/vget lib/vpm`
  2. `blood lint lib/core lib/config lib/state lib/env lib/manifest lib/vpkg lib/script lib/registry lib/ospm lib/installer lib/vget lib/vpm`
  3. `blood test lib/core lib/config lib/state lib/env lib/manifest lib/vpkg lib/script lib/registry lib/ospm lib/installer lib/vget lib/vpm`
- **Security invariants:** No FFI or unsafe code in `vaelget.*` libraries (`vaelget.vget` links audited AWS-LC via Blood's `tls.awslc` package at the binary entry point). Signature and trust verification fail closed. Filesystem operations preserve symlink safety and verify the exact bytes used (no TOCTOU gap). Project-tool installs and multi-version packages use the shared `~/.local/share/vael/` store; user-facing binaries and shims go in `~/.local/bin`. `--root` provides an isolated sandbox and must not modify the host.
- Keep docs and examples consistent with `lib/vget/src/` and `examples/`.
