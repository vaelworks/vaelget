#!/usr/bin/env bash
# Unified Linux cross-compiler for Blood v0.0.29 binaries (`vget` and `vpm`),
# including per-source C11 FFI shims and pinned static Ffi.archives (e.g. `tls.awslc`).
#
# Supports all 8 release targets from a single Linux (x86_64) build host:
#   linux-amd64-glibc  -> x86_64-unknown-linux-gnu    (zig cc -target x86_64-linux-gnu.2.28 -pie -s)
#   linux-arm64-glibc  -> aarch64-unknown-linux-gnu   (zig cc -target aarch64-linux-gnu.2.28 -pie -s)
#   linux-amd64-musl   -> x86_64-unknown-linux-musl   (zig cc -target x86_64-linux-musl -static -s)
#   linux-arm64-musl   -> aarch64-unknown-linux-musl  (zig cc -target aarch64-linux-musl -static -s)
#   macos-amd64        -> x86_64-apple-darwin         (llvm-link + zig cc -target x86_64-macos.14.0)
#   macos-arm64        -> aarch64-apple-darwin        (llvm-link + zig cc -target aarch64-macos.14.0)
#   windows-amd64      -> x86_64-pc-windows-msvc      (lld-link + xwin)
#   windows-arm64      -> aarch64-pc-windows-msvc     (lld-link + xwin)
#
# Usage:
#   ./eng/build-target.sh <slug> <entry> <output-path>
set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "usage: $0 <slug> <entry> <output-path>" >&2
  exit 2
fi

SLUG="$1"
ENTRY="$2"
OUT="$3"
GLIBC_FLOOR="${GLIBC_FLOOR:-2.28}"
MACOS_MIN_VERSION="${MACOS_MIN_VERSION:-14.0}"

export BLOOD_CPU=generic

ARCHIVE_TARGET=""
case "$SLUG" in
  linux-amd64|linux-amd64-gnu|linux-amd64-glibc)
    TRIPLE="x86_64-unknown-linux-gnu"
    OS_KIND="linux"
    ZIG_TARGET="x86_64-linux-gnu.${GLIBC_FLOOR}"
    ARCHIVE_TARGET="linux-x64"
    EXPECT_FILE="ELF 64-bit LSB pie executable, x86-64"
    ;;
  linux-arm64|linux-arm64-gnu|linux-arm64-glibc)
    TRIPLE="aarch64-unknown-linux-gnu"
    OS_KIND="linux"
    ZIG_TARGET="aarch64-linux-gnu.${GLIBC_FLOOR}"
    ARCHIVE_TARGET="linux-arm64"
    EXPECT_FILE="ELF 64-bit LSB pie executable, ARM aarch64"
    ;;
  linux-amd64-musl)
    TRIPLE="x86_64-unknown-linux-musl"
    OS_KIND="linux-musl"
    ZIG_TARGET="x86_64-linux-musl"
    EXPECT_FILE="ELF 64-bit LSB executable, x86-64"
    ;;
  linux-arm64-musl)
    TRIPLE="aarch64-unknown-linux-musl"
    OS_KIND="linux-musl"
    ZIG_TARGET="aarch64-linux-musl"
    EXPECT_FILE="ELF 64-bit LSB executable, ARM aarch64"
    ;;
  darwin-amd64|macos-amd64)
    TRIPLE="x86_64-apple-darwin"
    OS_KIND="macos"
    CLANG_MACOS_TARGET="x86_64-apple-macosx${MACOS_MIN_VERSION}"
    ZIG_TARGET="x86_64-macos.${MACOS_MIN_VERSION}"
    ARCHIVE_TARGET="macos-x64"
    EXPECT_FILE="Mach-O 64-bit x86_64 executable"
    ;;
  darwin-arm64|macos-arm64)
    TRIPLE="aarch64-apple-darwin"
    OS_KIND="macos"
    CLANG_MACOS_TARGET="arm64-apple-macosx${MACOS_MIN_VERSION}"
    ZIG_TARGET="aarch64-macos.${MACOS_MIN_VERSION}"
    ARCHIVE_TARGET="macos-arm64"
    EXPECT_FILE="Mach-O 64-bit arm64 executable"
    ;;
  windows-amd64)
    TRIPLE="x86_64-pc-windows-msvc"
    OS_KIND="windows"
    XWIN_ARCH="x86_64"
    ARCHIVE_TARGET="windows-x64"
    EXPECT_MACHINE="0x8664"
    ;;
  windows-arm64)
    TRIPLE="aarch64-pc-windows-msvc"
    OS_KIND="windows"
    XWIN_ARCH="aarch64"
    EXPECT_MACHINE="0xAA64"
    ;;
  *)
    echo "ERROR: unsupported target slug '$SLUG'" >&2
    exit 2
    ;;
esac

if [ "$OS_KIND" = "windows" ]; then
  if [ -z "${XWIN_DIR:-}" ] || [ ! -d "$XWIN_DIR/crt/lib/$XWIN_ARCH" ]; then
    echo "ERROR: XWIN_DIR must point to a splatted xwin sysroot containing crt/lib/$XWIN_ARCH" >&2
    exit 1
  fi
fi

REPO_ROOT="$(cd -- "$(dirname -- "$0")/.." >/dev/null 2>&1 && pwd)"

# macOS cross-compile from Linux: zig ships no Security/CoreFoundation
# headers or stubs, so use eng/darwin-sdk unless a real SDK is provided.
DARWIN_INC_FLAGS=()
DARWIN_LINK_FLAGS=()
if [ "$OS_KIND" = "macos" ]; then
  if [ -n "${MACOS_SDK_DIR:-}" ]; then
    DARWIN_INC_FLAGS+=("-isystem" "$MACOS_SDK_DIR/usr/include")
    DARWIN_LINK_FLAGS+=("-F$MACOS_SDK_DIR/System/Library/Frameworks" -framework Security -framework CoreFoundation)
  else
    DARWIN_INC_FLAGS+=("-I$REPO_ROOT/eng/darwin-sdk/include")
    DARWIN_LINK_FLAGS+=("-L$REPO_ROOT/eng/darwin-sdk/lib" -lSecurity -lCoreFoundation)
  fi
fi

TMPDIR_WORK="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_WORK"' EXIT
mkdir -p "$(dirname "$OUT")" "$TMPDIR_WORK/obj"

echo "==> [$SLUG] emitting IR for $ENTRY ($TRIPLE, BLOOD_CPU=$BLOOD_CPU)"
blood build "$ENTRY" --emit ir --target "$TRIPLE" -o "$TMPDIR_WORK/ir"

MANIFEST="$TMPDIR_WORK/ir/MANIFEST.txt"
if [ ! -f "$MANIFEST" ]; then
  echo "ERROR: missing $MANIFEST after blood build --emit ir" >&2
  exit 1
fi

CFLAGS_RAW="$(sed -n 's/^cflags: //p' "$MANIFEST" | head -n 1)"
read -r -a MANIFEST_CFLAGS <<< "$CFLAGS_RAW"

NATIVE_INCS=()
while IFS= read -r inc_line; do
  [ -n "$inc_line" ] && NATIVE_INCS+=("$inc_line")
done <<< "$(sed -n 's/^native-inc: //p' "$MANIFEST" || true)"
NATIVE_LIBS=()
while IFS= read -r lib_line; do
  [ -n "$lib_line" ] && NATIVE_LIBS+=("$lib_line")
done <<< "$(sed -n 's/^native-lib: //p' "$MANIFEST" || true)"

INC_FLAGS=()
for inc in "${NATIVE_INCS[@]:-}"; do
  [ -n "$inc" ] && INC_FLAGS+=("-I$inc")
done

# Collect optional C11 FFI sources (each with its own preceding `native-cflags:`)
# and pinned static Ffi.archives (e.g. `tls.awslc`).
NATIVE_OBJS=()
NATIVE_ARCHIVE_FILES=()
if grep -q '^native-src:' "$MANIFEST"; then
  if [ -z "$ARCHIVE_TARGET" ]; then
    echo "ERROR: MANIFEST.txt contains native-src FFI entries, but target '$SLUG' has no published Ffi.archives" >&2
    exit 1
  fi

  BLOOD_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/blood/v1"
  if [ ! -f package.lock ]; then
    echo "ERROR: package.lock not found; required to locate cached Ffi.archives for '$ARCHIVE_TARGET'" >&2
    exit 1
  fi
  mapfile -t FFI_ARCHIVE_SHAS < <(
    awk '
      /LockedDep[[:space:]]*\{/ { hash=""; allow=0 }
      /hash:[[:space:]]*"blake3:/ {
        line=$0
        sub(/.*hash:[[:space:]]*"blake3:/, "", line)
        sub(/".*/, "", line)
        hash=line
      }
      /allow_ffi:[[:space:]]*true/ { allow=1 }
      /^[[:space:]]*\}/ {
        if (allow && hash != "") print hash
        hash=""; allow=0
      }
    ' package.lock | while IFS= read -r pkg_hash; do
      pkg_manifest="$BLOOD_CACHE/pkgs/$pkg_hash/package.blood"
      if [ -f "$pkg_manifest" ]; then
        awk -v tgt="$ARCHIVE_TARGET" '
          /Archive[[:space:]]*\{/ { in_arch=1; matched=0 }
          in_arch && $0 ~ ("target:[[:space:]]*\"" tgt "\"") { matched=1 }
          in_arch && matched && /sha256:[[:space:]]*"/ {
            line=$0
            sub(/.*sha256:[[:space:]]*"/, "", line)
            sub(/".*/, "", line)
            print line
            in_arch=0; matched=0
          }
          in_arch && /\}/ { in_arch=0; matched=0 }
        ' "$pkg_manifest"
      fi
    done | sort -u
  )
  for sha in "${FFI_ARCHIVE_SHAS[@]}"; do
    lib_dir="$BLOOD_CACHE/pkgs/native/$sha/lib"
    if [ ! -d "$lib_dir" ]; then
      echo "ERROR: expected unpacked Ffi.archives directory not found: $lib_dir" >&2
      exit 1
    fi
    if [ "$OS_KIND" = "windows" ]; then
      for lib_file in "$lib_dir"/*.lib; do
        [ -f "$lib_file" ] && NATIVE_ARCHIVE_FILES+=("$lib_file")
      done
    else
      for lib_file in "$lib_dir"/lib*.a; do
        [ -f "$lib_file" ] && NATIVE_ARCHIVE_FILES+=("$lib_file")
      done
    fi
  done

  native_ext="o"
  [ "$OS_KIND" = "windows" ] && native_ext="obj"
  cur_native_flags=""
  idx=0
  while IFS= read -r line; do
    case "$line" in
      "native-cflags: "*|"native-cflag: "*)
        cur_native_flags="${line#*: }"
        ;;
      "native-src: "*)
        rest="${line#native-src: }"
        src_rel="${rest%% *}"
        src_path="$TMPDIR_WORK/ir/$src_rel"
        if [ ! -f "$src_path" ]; then
          echo "ERROR: MANIFEST.txt lists native source '$src_rel' but $src_path does not exist" >&2
          exit 1
        fi
        obj="$TMPDIR_WORK/obj/native_${idx}.${native_ext}"
        idx=$((idx + 1))
        read -r -a NATIVE_FLAGS <<< "$cur_native_flags"
        fixed_flags=()
        for f in "${NATIVE_FLAGS[@]:-}"; do
          case "$f" in
            -I*)
              rel_inc="${f#-I}"
              if [ -n "$rel_inc" ] && [ "${rel_inc#/}" = "$rel_inc" ] && [ -d "$TMPDIR_WORK/ir/$rel_inc" ]; then
                fixed_flags+=("-I$TMPDIR_WORK/ir/$rel_inc")
              else
                fixed_flags+=("$f")
              fi
              ;;
            *) fixed_flags+=("$f") ;;
          esac
        done
        NATIVE_FLAGS=("${fixed_flags[@]:-}")
        if [ "$OS_KIND" = "windows" ]; then
          clang -c "${NATIVE_FLAGS[@]}" "${INC_FLAGS[@]}" \
            -imsvc "$XWIN_DIR/crt/include" \
            -imsvc "$XWIN_DIR/sdk/include/ucrt" \
            -imsvc "$XWIN_DIR/sdk/include/um" \
            -imsvc "$XWIN_DIR/sdk/include/shared" \
            -I"$(dirname "$src_path")" \
            "$src_path" -o "$obj"
        else
          zig_flags=()
          for f in "${NATIVE_FLAGS[@]}"; do
            case "$f" in
              --target=*|-march=*|-mcpu=*) ;;
              "") ;;
              *) zig_flags+=("$f") ;;
            esac
          done
          if [ "$OS_KIND" = "linux" ]; then
            zig_flags+=("-fPIC")
          fi
          zig cc -target "$ZIG_TARGET" -c "${zig_flags[@]}" "${INC_FLAGS[@]}" "${DARWIN_INC_FLAGS[@]}" \
            -I"$(dirname "$src_path")" "$src_path" -o "$obj"
        fi
        NATIVE_OBJS+=("$obj")
        ;;
    esac
  done < "$MANIFEST"
  echo "==> [$SLUG] FFI enabled: ${#NATIVE_OBJS[@]} C shim(s), ${#NATIVE_ARCHIVE_FILES[@]} static archive(s)"
fi

JOBS="$(nproc 2>/dev/null || echo 4)"

if [ "$OS_KIND" = "macos" ]; then
  FIRST_SHARD="$(ls "$TMPDIR_WORK/ir"/0000-*.ll | head -n 1)"
  OTHER_SHARDS=()
  for f in "$TMPDIR_WORK/ir"/*.ll; do
    if [ "$f" != "$FIRST_SHARD" ]; then
      OTHER_SHARDS+=("$f")
    fi
  done
  llvm-link "$FIRST_SHARD" "${OTHER_SHARDS[@]}" -o "$TMPDIR_WORK/merged.bc"
  MACOS_CFLAGS=()
  for f in "${MANIFEST_CFLAGS[@]}"; do
    case "$f" in
      --target=*) MACOS_CFLAGS+=("--target=${CLANG_MACOS_TARGET}") ;;
      *) MACOS_CFLAGS+=("$f") ;;
    esac
  done
  clang -c "${MACOS_CFLAGS[@]}" "$TMPDIR_WORK/merged.bc" -o "$TMPDIR_WORK/obj/merged.o"
  zig cc -target "$ZIG_TARGET" "$TMPDIR_WORK/obj/merged.o" "${NATIVE_OBJS[@]}" "${NATIVE_LIBS[@]}" "${NATIVE_ARCHIVE_FILES[@]}" -o "$OUT" "${DARWIN_LINK_FLAGS[@]}"
  file "$OUT" | tee "$TMPDIR_WORK/file.txt"
  grep -qi "$EXPECT_FILE" "$TMPDIR_WORK/file.txt"
elif [ "$OS_KIND" = "linux" ]; then
  export TMPDIR_WORK
  printf '%s\0' "$TMPDIR_WORK/ir"/*.ll | xargs -0 -I{} -P "$JOBS" \
    bash -c 'src="$1"; shift; base="$(basename "$src" .ll)"; clang -c -fPIC "$@" "$src" -o "$TMPDIR_WORK/obj/$base.o"' _ {} "${MANIFEST_CFLAGS[@]}"
  if [ "${#NATIVE_ARCHIVE_FILES[@]}" -gt 0 ]; then
    zig cc -target "$ZIG_TARGET" -fPIC -pie -s -Wl,--gc-sections "$TMPDIR_WORK/obj"/*.o "${NATIVE_LIBS[@]}" -Wl,--start-group "${NATIVE_ARCHIVE_FILES[@]}" -Wl,--end-group -o "$OUT" -lpthread -ldl -lm
  else
    zig cc -target "$ZIG_TARGET" -fPIC -pie -s -Wl,--gc-sections "$TMPDIR_WORK/obj"/*.o "${NATIVE_LIBS[@]}" -o "$OUT" -lpthread -ldl -lm
  fi
  file "$OUT" | tee "$TMPDIR_WORK/file.txt"
  grep -qi "$EXPECT_FILE" "$TMPDIR_WORK/file.txt"
elif [ "$OS_KIND" = "linux-musl" ]; then
  export TMPDIR_WORK
  printf '%s\0' "$TMPDIR_WORK/ir"/*.ll | xargs -0 -I{} -P "$JOBS" \
    bash -c 'src="$1"; shift; base="$(basename "$src" .ll)"; clang -c "$@" "$src" -o "$TMPDIR_WORK/obj/$base.o"' _ {} "${MANIFEST_CFLAGS[@]}"
  zig cc -target "$ZIG_TARGET" -static -s -Wl,--gc-sections "$TMPDIR_WORK/obj"/*.o -o "$OUT"
  file "$OUT" | tee "$TMPDIR_WORK/file.txt"
  grep -qi "$EXPECT_FILE" "$TMPDIR_WORK/file.txt"
  grep -qi "statically linked" "$TMPDIR_WORK/file.txt"
  if readelf -d "$OUT" 2>/dev/null | grep -q 'NEEDED'; then
    echo "ERROR: $OUT has DT_NEEDED entries; musl target must be fully static" >&2
    exit 1
  fi
elif [ "$OS_KIND" = "windows" ]; then
  export TMPDIR_WORK
  printf '%s\0' "$TMPDIR_WORK/ir"/*.ll | xargs -0 -I{} -P "$JOBS" \
    bash -c 'src="$1"; shift; base="$(basename "$src" .ll)"; clang -c "$@" "$src" -o "$TMPDIR_WORK/obj/$base.obj"' _ {} "${MANIFEST_CFLAGS[@]}"
  printf '"%s"\n' "$TMPDIR_WORK/obj"/*.obj > "$TMPDIR_WORK/objects.rsp"
  if [ "${#NATIVE_ARCHIVE_FILES[@]}" -gt 0 ]; then
    printf '"%s"\n' "${NATIVE_ARCHIVE_FILES[@]}" >> "$TMPDIR_WORK/objects.rsp"
  fi
  lld-link \
    "/OUT:$OUT" \
    /Brepro \
    /NODEFAULTLIB:libcmt \
    /STACK:8388608 \
    /OPT:REF \
    /OPT:SAFEICF \
    /DEBUG:NONE \
    "/LIBPATH:$XWIN_DIR/crt/lib/$XWIN_ARCH" \
    "/LIBPATH:$XWIN_DIR/sdk/lib/um/$XWIN_ARCH" \
    "/LIBPATH:$XWIN_DIR/sdk/lib/ucrt/$XWIN_ARCH" \
    "@$TMPDIR_WORK/objects.rsp" \
    "${NATIVE_LIBS[@]}" \
    kernel32.lib \
    synchronization.lib \
    bcrypt.lib \
    ws2_32.lib \
    advapi32.lib \
    user32.lib \
    netapi32.lib \
    legacy_stdio_definitions.lib \
    msvcrt.lib \
    ucrt.lib \
    vcruntime.lib
  file "$OUT"
  llvm-readobj --file-headers "$OUT" | tee "$TMPDIR_WORK/pe.txt" | grep -q "$EXPECT_MACHINE"
fi

echo "==> [$SLUG] OK -> $OUT"
