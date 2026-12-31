# Engineering Tooling & Quality Gates

All local development checks, cross-compilation builds, and CI gates live under `eng/` and `.github/workflows/`.

## Quality Gates (`./eng/ci.sh`)

`./eng/ci.sh` is the authoritative Blood `0.0.28` quality gate:

```sh
./eng/ci.sh            # check, lint, and test all packages under lib/
./eng/ci.sh --build    # also build dist/vget (AWS-LC TLS) and dist/vpm
./eng/ci.sh --frozen   # offline / locked mode (passes --frozen to blood)
```

Requires Blood `0.0.28` (pinned in `workspace.blood`) and Clang 16+. Run `blood pkg fetch` once to populate locked dependencies from `package.lock`.

## Cross-Compilation (`./eng/build-target.sh`)

Cross-compiles Blood `0.0.28` binaries for all 8 release targets from a single Linux `x86_64` host:

```sh
./eng/build-target.sh linux-amd64-glibc vaelget.vget.main dist/vget
./eng/build-target.sh linux-amd64-musl  vaelget.vget_pure.main dist/vget-musl
./eng/build-target.sh linux-amd64-glibc vaelget.vpm.main dist/vpm
```

- `linux-{amd64,arm64}-glibc`, `macos-{amd64,arm64}`, and `windows-amd64` use `vaelget.vget.main` (linking pinned AWS-LC `Ffi.archives` from `tls.awslc`).
- `linux-{amd64,arm64}-musl` and `windows-arm64` use `vaelget.vget_pure.main` (pure Blood `tls.Unaudited`, zero C FFI, fully static on musl).

## Disk Cleanup (`./eng/gc.sh`)

Reclaims disk space from local `dist/` outputs and prunes the Blood cache (`blood cache prune`):

```sh
./eng/gc.sh --dry-run
./eng/gc.sh -y
```
