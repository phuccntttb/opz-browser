#!/usr/bin/env bash
# Download mach's toolchains (node, fix-stacks, ...) into $MOZBUILD_STATE_PATH.
#   scripts/bootstrap.sh                 for "Firefox for Desktop Artifact Mode"
#   OPZ_BUILD=full scripts/bootstrap.sh  also the compilers (clang, cbindgen,
#                                        macOS SDK, ...) and Rust
# --no-system-changes: mach must not run apt/sudo/brew (it would otherwise try
# to `sudo apt-get install watchman`). System packages are listed in docs/setup.md.
set -euo pipefail
. "$(dirname "$0")/../env.sh"
[ -d "$OPZ_ENGINE" ] || { echo "bootstrap: run scripts/fetch.sh first" >&2; exit 1; }

opz_guard_start
cd "$OPZ_ENGINE"
case "$OPZ_BUILD" in
    full) choice=browser ;;
    *)    choice=browser_artifact_mode ;;
esac
if ! ./mach --no-interactive bootstrap \
    --application-choice "$choice" \
    --no-system-changes "$@"; then
    # mach bootstrap finds its toolchains with a throwaway configure whose log
    # it keeps in memory, so when a configure check dies (say, a macOS SDK too
    # old) it exits 1 without saying why. Run that configure again, logging.
    echo "bootstrap: mach bootstrap failed; its configure log:" >&2
    args='"--with-ccache=sccache", "--enable-project=browser"'
    [ "$OPZ_BUILD" = full ] || args="$args, \"--enable-artifact-builds\""
    ./mach python - <<EOF >&2 || true
import logging, sys
from mozbuild import bootstrap as b
_raw = b._raw_sandbox
def raw(extra_args=[]):
    s = _raw(extra_args)
    log = logging.getLogger("moz.configure")
    log.setLevel(logging.INFO)
    log.addHandler(logging.StreamHandler(sys.stderr))
    return s
b._raw_sandbox = raw
b.bootstrap_all_toolchains_for([$args])
EOF
    exit 1
fi

# With --no-system-changes mach stops before installing Rust. Do that step
# here with mach's own pinned rustup-init (URL + sha256 from mozboot), into
# $CARGO_HOME/$RUSTUP_HOME on the build disk, and without --modify-path
# (rustup would otherwise edit ~/.profile / ~/.zshrc; env.sh sets PATH).
if [ "$OPZ_BUILD" = full ] && [ ! -x "$CARGO_HOME/bin/rustc" ]; then
    # Without our rustc, anything in $RUSTUP_HOME is a half install (an
    # interrupted run, or another rustup's shim run with our RUSTUP_HOME),
    # which rustup-init cannot install over.
    find "$RUSTUP_HOME" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
    ./mach python - <<'EOF'
import os, stat, subprocess, tempfile
from pathlib import Path
from mozboot import rust
from mozboot.util import http_download_and_save

platform = rust.platform()
url, checksum = rust.rustup_url(platform), rust.rustup_hash(platform)
fd, init = tempfile.mkstemp(prefix="rustup-init-")
os.close(fd)
init = Path(init)
try:
    print(f"bootstrap: downloading {url}")
    http_download_and_save(url, init, checksum)
    init.chmod(init.stat().st_mode | stat.S_IRWXU)
    subprocess.check_call([str(init), "-y", "--no-modify-path",
                           "--profile", "minimal",
                           "--default-toolchain", "stable",
                           "--default-host", platform,
                           "--component", "rustfmt"])
finally:
    init.unlink(missing_ok=True)
EOF
fi
# Cross build for Windows (OPZ_TARGET=win on Linux, see mozconfig.full): the
# Rust standard library for Windows, and the MSVC headers/libraries and the
# Windows SDK, downloaded from Microsoft by Firefox's own get_vs.py (needs
# msiextract: apt install msitools).
if [ "$OPZ_TARGET" = win ] && [ "$OPZ_OS" != win ]; then
    "$CARGO_HOME/bin/rustup" target add x86_64-pc-windows-msvc
    vs="$FFB_ROOT/toolchain/vs"
    if [ ! -d "$vs/VC" ]; then
        command -v msiextract >/dev/null || { echo "bootstrap: msiextract not found (apt install msitools)" >&2; exit 1; }
        rm -rf "$vs.tmp"
        ./mach python --virtualenv build taskcluster/scripts/misc/get_vs.py build/vs/vs2026.yaml "$vs.tmp"
        mv "$vs.tmp" "$vs"
    fi
    echo "bootstrap: Windows SDK and MSVC in $vs"
    # Mozilla's Python "mar" package: a cross build cannot run its own Windows
    # signmar, so scripts/release.sh signs the update with this. Installed
    # here, from files pinned by hash (scripts/mar-requirements.txt), and not
    # by release.sh: nothing is fetched while the signing key is on the
    # machine. The stamp makes a changed requirements file rebuild it.
    marpy="$FFB_ROOT/toolchain/mar-venv"
    reqs="$OPZ_ROOT/scripts/mar-requirements.txt"
    want="$(sha256sum < "$reqs" | cut -d' ' -f1)"
    if [ ! -x "$marpy/bin/mar" ] || [ "$(cat "$marpy/.opz-requirements.sha256" 2>/dev/null)" != "$want" ]; then
        rm -rf "$marpy"
        python3 -m venv "$marpy"
        "$marpy/bin/pip" -q install --require-hashes -r "$reqs"
        echo "$want" > "$marpy/.opz-requirements.sha256"
    fi
    echo "bootstrap: mar $("$marpy/bin/pip" show mar 2>/dev/null | sed -n 's/^Version: //p') in $marpy"
fi
[ "$OPZ_BUILD" != full ] || "$CARGO_HOME/bin/rustc" --version
opz_guard_check
