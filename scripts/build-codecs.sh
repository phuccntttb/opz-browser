#!/usr/bin/env bash
# Build the H.264 and AAC decoders shipped in the Linux package (opz/codecs/).
#
#   scripts/build-codecs.sh          build into the cache (nothing if up to date)
#   scripts/build-codecs.sh <dir>    the same, then copy them to <dir>
#
# Firefox has its own VP8/VP9/AV1 decoders but takes H.264 and AAC from the
# system's libavcodec (dom/media/platforms/ffmpeg/FFmpegRuntimeLinker.cpp).
# Ubuntu does not install that by default, and without it YouTube live streams
# (AAC sound) do not play. The launcher (packaging/opz) uses these files only
# when the system has no libavcodec of its own.
#
# This is FFmpeg with everything off except those two decoders, under the LGPL
# (no --enable-gpl, no --enable-nonfree). H.264 and AAC are covered by patents
# in some countries.
#
# Built with the clang, nasm and sysroot of the Firefox build (bootstrap.sh)
# when they are there, so the files run on the same old Linux versions as
# Firefox itself; package.sh checks that.
set -euo pipefail
. "$(dirname "$0")/../env.sh"
[ "$OPZ_TARGET" = linux ] || { echo "build-codecs: only for Linux (macOS and Windows have these decoders)" >&2; exit 1; }

# To update: check the new tarball against its .asc with FFmpeg's release key
# (FCF986EA15E6E293A5644F10B4322F04D67658D8), then change these. The libavcodec
# major version (62 for FFmpeg 8) must be in sLibs of FFmpegRuntimeLinker.cpp.
version=8.1.4
sha256=8155bdaf6640bfcec206d543a152832d1737a225eb64edf7d9e4f912f0f04bac
url="https://ffmpeg.org/releases/ffmpeg-$version.tar.xz"
libs=(libavcodec.so.62 libavutil.so.60)

die() { echo "build-codecs: $*" >&2; exit 1; }
dest="${1:-}"

# first <command or path>...: the first one that exists
first() { local t; for t in "$@"; do command -v "$t" 2>/dev/null && return 0; done; return 1; }
clang="$MOZBUILD_STATE_PATH/clang/bin"
sysroot="$MOZBUILD_STATE_PATH/sysroot-x86_64-linux-gnu"
nasm="$(first "$MOZBUILD_STATE_PATH/nasm/nasm" nasm)" || die "nasm not found (scripts/bootstrap.sh with OPZ_BUILD=full, or apt install nasm)"
make="$(first make gmake)" || die "make not found (apt install make)"
if [ -x "$clang/clang" ] && [ -d "$sysroot" ]; then
    cc="$clang/clang --target=x86_64-linux-gnu --sysroot=$sysroot"
    ldflags="-fuse-ld=lld"
    nm="$(first "$clang/llvm-nm" nm) -g"
    ar="$(first "$clang/llvm-ar" ar)"
    ranlib="$(first "$clang/llvm-ranlib" ranlib)"
    strip="$(first "$clang/llvm-strip" strip)"
else
    echo "build-codecs: no Mozilla clang + sysroot; using the system compiler" >&2
    cc="$(first gcc cc clang)" || die "no C compiler (OPZ_BUILD=full scripts/bootstrap.sh, or apt install gcc)"
    ldflags=
    nm="nm -g" ar=ar ranlib=ranlib strip=strip
fi

# One cache folder per script version and compiler.
key="$( { cat "$0"; echo "$cc"; $cc --version; } | sha256sum | cut -c1-16)"
cache="$FFB_ROOT/cache/codecs"
out="$cache/$version-$key"
if [ ! -f "$out/README.txt" ]; then
    start=$(date +%s)
    mkdir -p "$cache"
    tarball="$cache/ffmpeg-$version.tar.xz"
    if ! echo "$sha256  $tarball" | sha256sum -c --status 2>/dev/null; then
        echo "build-codecs: downloading $url"
        curl -fsSL --retry 5 --retry-all-errors -o "$tarball.part" "$url"
        echo "$sha256  $tarball.part" | sha256sum -c --status || die "$url: wrong sha256"
        mv "$tarball.part" "$tarball"
    fi
    work="$(mktemp -d "$TMPDIR/opz-codecs.XXXXXX")"
    trap 'rm -rf "$work"' EXIT
    tar -xJf "$tarball" -C "$work" --strip-components=1
    options=(
        --disable-everything --disable-autodetect --disable-programs --disable-doc
        --disable-network --disable-avdevice --disable-avfilter --disable-avformat
        --disable-swscale --disable-swresample --disable-debug
        --enable-shared --disable-static --enable-pic
        --enable-decoder=h264,aac --enable-parser=h264,aac
    )
    log="$work/build.log"
    (
        cd "$work"
        ./configure "${options[@]}" --cc="$cc" --nm="$nm" --ar="$ar" --ranlib="$ranlib" \
            --strip="$strip" --x86asmexe="$nasm" --extra-ldflags="$ldflags"
        "$make" -j"$(nproc)"
    ) > "$log" 2>&1 || { tail -30 "$log" "$work/ffbuild/config.log" >&2; die "building FFmpeg $version failed"; }
    grep -q '^License: LGPL' "$log" || die "FFmpeg is not configured as LGPL"

    rm -rf "$out.tmp"
    mkdir "$out.tmp"
    for l in "${libs[@]}"; do
        install -m 755 "$work/${l%%.*}/$l" "$out.tmp/$l"
        $strip --strip-unneeded "$out.tmp/$l"
    done
    install -m 644 "$work/COPYING.LGPLv2.1" "$out.tmp/COPYING.LGPLv2.1"
    cat > "$out.tmp/README.txt" <<EOF
H.264 and AAC decoders for Opz, from FFmpeg $version (https://ffmpeg.org),
unmodified, under the GNU LGPL 2.1 or later (COPYING.LGPLv2.1).

Opz uses them only when the system has no libavcodec. You can replace them
with your own build of the same FFmpeg version, or delete this folder.

Source:  $url
SHA-256: $sha256
Configured with:
$(printf '  %s\n' "${options[@]}")
EOF
    rm -rf "$out"
    mv "$out.tmp" "$out"
    echo "build-codecs: FFmpeg $version built in $(( $(date +%s) - start ))s"
fi

if [ -n "$dest" ]; then
    mkdir -p "$dest"
    cp "$out"/* "$dest/"
fi
ls -lh "${dest:-$out}"
