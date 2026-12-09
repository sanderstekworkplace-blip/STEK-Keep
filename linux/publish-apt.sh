#!/bin/sh
# Builds Keep's signed apt repository from one Debian package.
#
#   linux/publish-apt.sh <output directory> <signing key fingerprint> <package.deb>
#
# The output directory becomes the content of the repository's gh-pages branch,
# which GitHub Pages serves. Install-Ubuntu.sh points apt at its apt/ folder.
# Needs dpkg-dev, apt-utils and gnupg, with the secret signing key in the
# current GnuPG home. The key itself is not in this repository.
#
# The repository holds the current release only. An older release installs
# from its GitHub release page: Install-Ubuntu.sh <version>.
set -eu

if [ $# -ne 3 ]; then
  echo 'Usage: publish-apt.sh <output directory> <signing key fingerprint> <package.deb>' >&2
  exit 1
fi
out=$1
key=$2
deb=$3

package=$(dpkg-deb -f "$deb" Package)
version=$(dpkg-deb -f "$deb" Version)
arch=$(dpkg-deb -f "$deb" Architecture)
if [ "$package" != sanderstek-keep ] || [ "$arch" != amd64 ]; then
  echo "Expected the sanderstek-keep amd64 package, not $package $arch." >&2
  exit 1
fi

rm -rf "$out"
pool=pool/main/s/sanderstek-keep
dist=dists/stable
install -d "$out/apt/$pool" "$out/apt/$dist/main/binary-amd64"
install -m644 "$deb" "$out/apt/$pool/${package}_${version}_${arch}.deb"

cd "$out/apt"
dpkg-scanpackages --multiversion pool > "$dist/main/binary-amd64/Packages"
gzip -9 -k -n "$dist/main/binary-amd64/Packages"
# Written outside dists first: apt-ftparchive would otherwise list the Release
# file it is writing.
apt-ftparchive \
  -o APT::FTPArchive::Release::Origin=SandersTek \
  -o APT::FTPArchive::Release::Label=Keep \
  -o APT::FTPArchive::Release::Suite=stable \
  -o APT::FTPArchive::Release::Codename=stable \
  -o APT::FTPArchive::Release::Architectures=amd64 \
  -o APT::FTPArchive::Release::Components=main \
  release "$dist" > Release.new
mv Release.new "$dist/Release"
gpg --batch --yes --local-user "$key" --clearsign --output "$dist/InRelease" "$dist/Release"
gpg --batch --yes --local-user "$key" --armor --detach-sign --output "$dist/Release.gpg" "$dist/Release"
gpg --batch --yes --export "$key" > sanderstek-keep.gpg
if ! gpgv --keyring ./sanderstek-keep.gpg "$dist/InRelease" > /dev/null 2>&1; then
  echo 'The signed package list does not verify against the exported key.' >&2
  exit 1
fi

cd ..
# GitHub Pages serves the files as they are.
: > .nojekyll
cat > index.html <<'PAGE'
<!doctype html>
<meta charset="utf-8">
<title>Keep</title>
<p>This address holds the Ubuntu software source for
<a href="https://github.com/sanderstekworkplace-blip/STEK-Keep">Keep</a>.
Install Keep from its page on GitHub.</p>
PAGE
echo "Repository for $package $version written to $out"
