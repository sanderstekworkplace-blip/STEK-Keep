#!/bin/sh
# Installs or updates Keep on Ubuntu 24.04 amd64.
#
# Latest release, from a terminal:
#   wget -qO- https://github.com/sanderstekworkplace-blip/STEK-Keep/raw/main/Install-Ubuntu.sh | sh
#
# A named release:
#   wget -qO- https://github.com/sanderstekworkplace-blip/STEK-Keep/raw/main/Install-Ubuntu.sh | sh -s -- 1.0.4
#
# It downloads the Debian package and its published SHA-256 checksum, checks one against
# the other and hands the package to apt, which asks for your password.
set -eu

# Everything runs from main, called on the last line, so a shell reading this text from a
# pipe has all of it before any command can consume the rest.
main() {
    releases=https://github.com/sanderstekworkplace-blip/STEK-Keep/releases
    arch=$(dpkg --print-architecture)
    if [ "$arch" != amd64 ]; then
        echo "Keep's Ubuntu package is built for amd64. This system is $arch." >&2
        exit 1
    fi
    if [ $# -gt 0 ]; then
        case $1 in
            *[!0-9.]* | '') echo 'Give the version as three numbers, such as 1.0.4.' >&2; exit 1 ;;
        esac
        from=$releases/download/v$1
    else
        from=$releases/latest/download
    fi

    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    # apt reads the package as its own unprivileged user.
    chmod 755 "$work"

    if ! wget -q -O "$work/receipt.json" "$from/release-receipt.json"; then
        echo "Could not read $from/release-receipt.json." >&2
        exit 1
    fi
    version=$(sed -n 's/.*"version": *"\([0-9]*\.[0-9]*\.[0-9]*\)".*/\1/p' "$work/receipt.json" | head -n 1)
    stage=$(sed -n 's/.*"stage": *"\(Alpha\|RC\)".*/\1/p' "$work/receipt.json" | head -n 1)
    if [ -z "$version" ] || [ -z "$stage" ]; then
        echo 'Invalid release identity.' >&2
        exit 1
    fi

    # Fetch the package and its checksum by tag. A release published between the
    # requests cannot mix two versions.
    from=$releases/download/v$version
    deb=Keep-$stage-$version-Ubuntu-amd64.deb
    echo "Downloading Keep $stage $version"
    if ! wget -q -O "$work/$deb" "$from/$deb" || ! wget -q -O "$work/$deb.sha256" "$from/$deb.sha256"; then
        echo "Release v$version has no Ubuntu package at $from/$deb." >&2
        exit 1
    fi
    if ! (cd "$work" && sha256sum --check --status "$deb.sha256"); then
        echo 'The package does not match its published checksum. Nothing was installed.' >&2
        exit 1
    fi

    # Keep's libraries come from Ubuntu's archive. Package lists that have not
    # been refreshed name versions the archive no longer holds, and the install
    # then stops on 404. A list that will not refresh is left to the install
    # step, which names what it could not fetch.
    if [ "$(id -u)" -eq 0 ]; then
        apt-get update -q </dev/null || true
        apt-get install -y "$work/$deb" </dev/null
    else
        sudo apt-get update -q </dev/null || true
        sudo apt-get install -y "$work/$deb" </dev/null
    fi
    echo "Keep $stage $version is installed. Open Keep from your app menu."
}

main "$@"
