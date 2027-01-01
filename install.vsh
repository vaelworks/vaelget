#!/usr/bin/env vsh
# Vaelget (vget + vpm) binary installer (VaelShell).
#
# Downloads the release archive over HTTPS/TLS 1.2+ (curl), verifies it
# against SHA256SUMS.txt (std/binary sha256) before extraction, validates
# the archive entry list, and places vget and vpm atomically into the
# install directory. Shell profiles are never modified; a PATH hint is
# printed instead when needed.
#
# Usage:
#   vsh --clean install.vsh -- --check
#   vsh --clean install.vsh -- --self-test
#   vsh --clean install.vsh
# Remote:
#   curl -fsSL https://vaelget.com/install.vsh | vsh -
#   curl -fsSL https://vaelget.com/install.vsh | vsh - -- -v v0.0.0-alpha.1
import std/fs
import std/paths
import std/binary
import std/regex

var version_v = ""
var install_dir_cli = ""
var release_base_v = "https://github.com/vaelworks/vaelget/releases/download"
var latest_url_v = ""
var target_v = ""
var libc_v = ""
var arch_v = ""
var quiet_v = false
var no_modify_v = false
var check_v = false
var selftest_v = false
var allow_insecure = false
var tmp_root = ""
var install_dir_v = ""
var ext_v = "tar.gz"
var exe_suffix = ""

defer { if (!is-empty($tmp_root)) { rm-all($tmp_root) } }

fn jp(a: string, b: string) string { join-path($a, $b) }
fn is-windows() bool { $host.OS == "windows" }

fn is-one-of(item: string, opts: list[string]) bool {
  for o in $opts {
    if ($o == $item) { return true }
  }
  return false
}

fn env-truthy(v: string) bool { is-one-of($v, ["1", "true", "yes"]) }

fn substr(s: string, start: long, count: long) string {
  var from = $start
  if ($from < 0) { from = 0 }
  if ($from > len($s)) { return "" }
  var n = $count
  if ($from + $n > len($s)) { n = len($s) - $from }
  var r = ""
  var i = $from
  let end = $from + $n
  while ($i < $end) {
    r += $s[$i]
    i += 1
  }
  $r
}

fn starts-with(s: string, p: string) bool {
  if (len($s) < len($p)) { return false }
  substr($s, 0, len($p)) == $p
}

fn ends-with(s: string, p: string) bool {
  if (len($s) < len($p)) { return false }
  substr($s, len($s) - len($p), len($p)) == $p
}

fn lower-hex(s: string) string { $s | lower }

fn die(msg: string, code: long) {
  eprintln "vaelget: error: $msg"
  exit $code
}

fn log(msg: string) {
  if (!$quiet_v) { eprintln "vaelget: $msg" }
}

fn valid-version(v: string) bool {
  if (is-empty($v) || len($v) > 80) { return false }
  regex-match("^v[0-9]+\\.[0-9]+\\.[0-9]+(-[A-Za-z0-9]+([.-][A-Za-z0-9]+)*)?$", $v)
}

fn url-ok(u: string, insecure: bool) bool {
  if (is-empty($u)) { return false }
  if (starts-with($u, "https://")) { return true }
  if ($insecure && starts-with($u, "http://")) { return true }
  false
}

fn normalize-entry(raw: string) string {
  var s = trim($raw)
  while (starts-with($s, "./")) { s = substr($s, 2, len($s)) }
  $s
}

fn is-safe-entry(name: string) bool {
  if (is-empty($name) || starts-with($name, "/") || starts-with($name, "\\")) { return false }
  let parts = $name | split "/"
  for p in $parts {
    if ($p == "..") { return false }
  }
  true
}

fn resolve-install-dir() string {
  if (!is-empty($install_dir_cli)) { return $install_dir_cli }
  if (!is-empty($env.VAELGET_INSTALL_DIR)) { return $env.VAELGET_INSTALL_DIR }
  if (!is-empty($env.XDG_BIN_HOME)) { return $env.XDG_BIN_HOME }
  if (is-windows()) {
    if (!is-empty($env.LOCALAPPDATA)) {
      return jp(jp($env.LOCALAPPDATA, "Programs"), "bin")
    }
    return jp(jp(jp($env.USERPROFILE, "AppData"), "Local"), "Programs\\bin")
  }
  jp(jp($env.HOME, ".local"), "bin")
}

fn detect-arch() string {
  var raw = $arch_v
  if (is-empty($raw) && !is-empty($env.ARCH)) { raw = $env.ARCH }
  if (is-empty($raw) && !is-empty($env.VAELGET_ARCH)) { raw = $env.VAELGET_ARCH }
  if (is-empty($raw)) { raw = $host.ARCH }
  let lo = $raw | lower
  if ($lo == "x86_64" || $lo == "amd64" || $lo == "x64") { return "amd64" }
  if ($lo == "aarch64" || $lo == "arm64") { return "arm64" }
  die("unsupported architecture: $raw", 1)
  ""
}

fn detect-linux-libc() string {
  var raw = $libc_v
  if (is-empty($raw) && !is-empty($env.VAELGET_LIBC)) { raw = $env.VAELGET_LIBC }
  if ($raw == "gnu" || $raw == "glibc") { return "glibc" }
  if ($raw == "musl") { return "musl" }
  if (!is-empty($raw)) { die("unsupported libc: $raw (expected glibc or musl)", 1) }
  let ldd_out = $(ldd --version 2>&1) | lower
  if (($ldd_out | index-of "musl") >= 0) { return "musl" }
  "glibc"
}

fn resolve-target() {
  if (!is-empty($target_v)) {
    if (starts-with($target_v, "windows-")) {
      ext_v = "zip"
      exe_suffix = ".exe"
    } else {
      ext_v = "tar.gz"
      exe_suffix = ""
    }
    return
  }
  let arch = detect-arch()
  if ($host.OS == "linux") {
    let flavor = detect-linux-libc()
    target_v = "linux-$arch-$flavor"
    ext_v = "tar.gz"
    exe_suffix = ""
  } else if ($host.OS == "macos" || $host.OS == "darwin") {
    target_v = "macos-$arch"
    ext_v = "tar.gz"
    exe_suffix = ""
  } else if (is-windows()) {
    target_v = "windows-$arch"
    ext_v = "zip"
    exe_suffix = ".exe"
  } else {
    die("unsupported OS: $host.OS", 1)
  }
}

fn download(url: string, dest: string, max_bytes: long) bool {
  if (!url-ok($url, $allow_insecure)) { return false }
  if ($allow_insecure && starts-with($url, "http://")) {
    try { curl -fsSL --max-filesize "$max_bytes" -o "$dest" "$url" } catch { return false }
  } else {
    try { curl -fsSL --proto "=https" --tlsv1.2 --max-filesize "$max_bytes" -o "$dest" "$url" } catch { return false }
  }
  let st = stat-file($dest)
  $st != null && $st.is_file && $st.size <= $max_bytes
}

fn sha256-of-file(p: string) string {
  lower-hex(sha256(read-bytes($p)))
}

fn usage() {
  println "Usage: install.vsh [options]"
  println ""
  println "Install vget and vpm from GitHub Releases into your bin directory."
  println "Verifies SHA256SUMS.txt before extracting. Never modifies shell profiles."
  println ""
  println "Options:"
  println "  -v, --version <tag>       Release tag (e.g. v0.0.0-alpha.1 or 0.0.0-alpha.1)"
  println "  -d, --install-dir <dir>   Direct bin directory"
  println "  --libc <glibc|musl>       Linux libc flavor (default: auto-detect)"
  println "  --target <slug>           Override target slug"
  println "  --arch <amd64|arm64>      Override CPU architecture"
  println "  --release-base <url>      Override release download base URL"
  println "  --latest-url <url>        Override latest.txt URL"
  println "  --check                   Print resolved download plan and exit"
  println "  --self-test               Run offline safety checks"
  println "  --no-modify-path          Do not print a PATH export hint"
  println "  -q, --quiet               Suppress progress output"
  println "  -h, --help                Show this help and exit"
}

fn run-self-test() {
  if (!valid-version("v0.0.0-alpha.1")) { die("self-test: valid-version rejected v0.0.0-alpha.1", 1) }
  if (valid-version("../evil")) { die("self-test: valid-version accepted traversal", 1) }
  if (is-safe-entry("../vget")) { die("self-test: is-safe-entry accepted traversal", 1) }
  if (is-safe-entry("/etc/passwd")) { die("self-test: is-safe-entry accepted absolute path", 1) }
  if (!is-safe-entry("vget")) { die("self-test: is-safe-entry rejected vget", 1) }
  if (url-ok("http://example.com/a", false)) { die("self-test: url-ok accepted plain http", 1) }
  if (!url-ok("https://vaelget.com/latest.txt", false)) { die("self-test: url-ok rejected https", 1) }
  println "vaelget: self-test passed"
}

if (!is-empty($env.VAELGET_VERSION)) { version_v = $env.VAELGET_VERSION }
if (!is-empty($env.VAELGET_RELEASE_BASE)) { release_base_v = $env.VAELGET_RELEASE_BASE }
if (!is-empty($env.VAELGET_LATEST_URL)) { latest_url_v = $env.VAELGET_LATEST_URL }
if (env-truthy($env.VAELGET_NO_MODIFY_PATH)) { no_modify_v = true }
if (env-truthy($env.VAELGET_ALLOW_INSECURE_HTTP)) { allow_insecure = true }

var i = 0
while ($i < len($args)) {
  let a = $args[$i]
  if ($a == "-h" || $a == "--help") {
    usage()
    exit 0
  } else if ($a == "-q" || $a == "--quiet") {
    quiet_v = true
  } else if ($a == "--check") {
    check_v = true
  } else if ($a == "--self-test") {
    selftest_v = true
  } else if ($a == "--no-modify-path") {
    no_modify_v = true
  } else if ($a == "-v" || $a == "--version" || $a == "-d" || $a == "--install-dir" || $a == "--release-base" || $a == "--latest-url" || $a == "--target" || $a == "--libc" || $a == "--arch") {
    if ($i + 1 >= len($args)) { die("$a requires a value", 2) }
    $i += 1
    let val = $args[$i]
    if ($a == "-v" || $a == "--version") { version_v = $val }
    else if ($a == "-d" || $a == "--install-dir") { install_dir_cli = $val }
    else if ($a == "--release-base") { release_base_v = $val }
    else if ($a == "--latest-url") { latest_url_v = $val }
    else if ($a == "--target") { target_v = $val }
    else if ($a == "--libc") { libc_v = $val }
    else if ($a == "--arch") { arch_v = $val }
  } else {
    die("unknown argument: $a", 2)
  }
  $i += 1
}

if ($selftest_v) {
  run-self-test()
  exit 0
}

if (!is-empty($version_v) && !starts-with($version_v, "v")) {
  version_v = "v$version_v"
}
if (!is-empty($version_v) && !valid-version($version_v)) {
  die("invalid version tag: $version_v", 1)
}

install_dir_v = resolve-install-dir()
resolve-target()

if ($check_v) {
  var base = $release_base_v
  while (ends-with($base, "/")) { base = substr($base, 0, len($base) - 1) }
  var dv = $version_v
  if (is-empty($dv)) { dv = "v0.0.0-alpha.1" }
  let ver_no_v = substr($dv, 1, len($dv))
  let asset = "vaelget-$ver_no_v-$target_v.$ext_v"
  println "version: $dv"
  println "target: $target_v"
  println "archive: $asset"
  println "install-dir: $install_dir_v"
  println "download: $base/$dv/$asset"
  println "sha256sums: $base/$dv/SHA256SUMS.txt"
  exit 0
}

if (!url-ok($release_base_v, $allow_insecure)) { die("unsafe release base", 1) }
if (!is-empty($latest_url_v) && !url-ok($latest_url_v, $allow_insecure)) { die("unsafe latest URL", 1) }
if ($install_dir_v == "/" || $install_dir_v == "\\") { die("refusing root install directory", 1) }
mkdir-all($install_dir_v)

tmp_root = mktemp(--dir, --prefix "vaelget-install-")

if (is-empty($version_v)) {
  var urls = ["https://vaelget.com/latest.txt", "https://raw.githubusercontent.com/vaelworks/vaelget/dev/latest.txt"]
  if (!is-empty($latest_url_v)) { urls = [$latest_url_v] }
  var got = false
  for u in $urls {
    if (!$got) {
      let dest = jp($tmp_root, "latest.txt")
      if (download($u, $dest, 128)) {
        let lines = read-lines($dest)
        if (len($lines) > 0) {
          let cand_v = trim($lines[0])
          if (valid-version($cand_v)) {
            version_v = $cand_v
            got = true
          }
        }
      }
    }
  }
}
if (is-empty($version_v) || !valid-version($version_v)) {
  die("invalid or unavailable release tag", 1)
}

var base_url = $release_base_v
while (ends-with($base_url, "/")) { base_url = substr($base_url, 0, len($base_url) - 1) }
let ver_no_v = substr($version_v, 1, len($version_v))
let asset = "vaelget-$ver_no_v-$target_v.$ext_v"
let sums_path = jp($tmp_root, "SHA256SUMS.txt")
let archive_path = jp($tmp_root, $asset)

log("downloading SHA256SUMS.txt and $asset ($version_v)...")
if (!download("$base_url/$version_v/SHA256SUMS.txt", $sums_path, 1048576)) {
  die("checksum download failed", 1)
}
if (!download("$base_url/$version_v/$asset", $archive_path, 104857600)) {
  die("archive download failed", 1)
}

var expected = ""
var match_count = 0
for line in read-lines($sums_path) {
  let t = trim($line)
  if (len($t) >= 66) {
    let hashpart = substr($t, 0, 64)
    if (len($hashpart) == 64 && regex-match("^[0-9a-fA-F]+$", $hashpart)) {
      var rest = trim(substr($t, 64, len($t)))
      if (starts-with($rest, "*")) { rest = trim(substr($rest, 1, len($rest))) }
      if ($rest == $asset) {
        match_count += 1
        expected = lower-hex($hashpart)
      }
    }
  }
}
if ($match_count != 1) { die("missing or duplicate checksum", 1) }
if (sha256-of-file($archive_path) != $expected) { die("SHA-256 mismatch", 1) }

let vget_bin = "vget$exe_suffix"
let vpm_bin = "vpm$exe_suffix"
var names_text = ""
if ($ext_v == "zip") {
  names_text = $(unzip -Z1 "$archive_path")
  if (is-empty(trim($names_text))) { names_text = $(tar -tf "$archive_path") }
} else {
  names_text = $(tar -tzf "$archive_path")
}
if (is-empty(trim($names_text))) { die("unsafe archive paths", 1) }

var seen: list[string] = []
var have_vget = false
var have_vpm = false
var have_license = false
var entry_count = 0
for raw_name in ($names_text | split "\n") {
  let name = normalize-entry($raw_name)
  if (!is-empty($name)) {
    entry_count += 1
    if ($entry_count > 16 || !is-safe-entry($name) || is-one-of($name, $seen)) {
      die("unsafe archive paths", 1)
    }
    seen += $name
    if ($name == $vget_bin) { have_vget = true }
    else if ($name == $vpm_bin) { have_vpm = true }
    else if ($name == "LICENSE.md") { have_license = true }
    else if ($name == "README.md") { have_vget = $have_vget }
    else { die("unexpected archive entry: $name", 1) }
  }
}
if (!$have_vget || !$have_vpm || !$have_license) {
  die("archive missing required files", 1)
}

let extract_dir = jp($tmp_root, "extract")
mkdir-all($extract_dir)
if ($ext_v == "zip") {
  unzip -q -o "$archive_path" -d "$extract_dir"
} else {
  tar -xzf "$archive_path" -C "$extract_dir"
}
if (!is-windows()) {
  let links = trim($(find "$extract_dir" -type l))
  if (!is-empty($links)) { die("symlink in payload", 1) }
}

for bin_name in [$vget_bin, $vpm_bin] {
  let payload = jp($extract_dir, $bin_name)
  let dest = jp($install_dir_v, $bin_name)
  let partial = jp($install_dir_v, ".$bin_name-new")
  if (stat-file($partial) != null) { rm-all($partial) }
  cp-all($payload, $partial)
  if (!is-windows()) { chmod 0755 "$partial" }
  mv-path($partial, $dest)
}

let dest_vget = jp($install_dir_v, $vget_bin)
let dest_vpm = jp($install_dir_v, $vpm_bin)
let vout = trim($(env "$dest_vget" --version))
let pout = trim($(env "$dest_vpm" --version))
if (($vout | index-of $ver_no_v) < 0 || ($pout | index-of $ver_no_v) < 0) {
  die("installed binaries failed --version", 1)
}
log("$vout and $pout installed in $install_dir_v")

if (!$quiet_v && !$no_modify_v) {
  var sep = ":"
  if (is-windows()) { sep = ";" }
  let path_parts = $env.PATH | split $sep
  if (!is-one-of($install_dir_v, $path_parts)) {
    if (is-windows()) {
      println "PATH unchanged. Add this directory to your PATH (User environment variables), or in this session:"
      println "  \$env:Path = \"$install_dir_v;\$env:Path\""
    } else {
      println "Shell profiles unchanged. Add to PATH:"
      println "  export PATH=\"$install_dir_v:\$PATH\""
    }
  }
}
exit 0
