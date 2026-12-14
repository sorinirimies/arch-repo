#!/usr/bin/env nu
# arch-repo · test_arch_repo.nu — versions, retention, PKGINFO, projects.toml

use std/assert
use ../arch_repo.nu *

def "test arch: versions compare as numbers" [] {
    assert ((version-key "1.10.0") > (version-key "1.9.9"))
    assert equal (plain-version "v1.2.3-rc1") "1.2.3_rc1"
}

def "test arch: package file names parse" [] {
    let p = parse-pkg "tokenburn-0.4.6-1-x86_64.pkg.tar.zst"
    assert equal $p.name tokenburn
    assert equal $p.version "0.4.6"
    assert equal (parse-pkg "my-tool-1.0.0-1-x86_64.pkg.tar.zst").name "my-tool"
}

def "test arch: prune keeps the newest versions of each package" [] {
    let files = [
        "a-1.9.0-1-x86_64.pkg.tar.zst" "a-1.10.0-1-x86_64.pkg.tar.zst" "a-1.8.0-1-x86_64.pkg.tar.zst" "a-1.7.0-1-x86_64.pkg.tar.zst"
        "b-2.0.0-1-x86_64.pkg.tar.zst" "x.db.tar.zst"
    ]
    assert equal (stale $files 3) ["a-1.7.0-1-x86_64.pkg.tar.zst"]
    assert equal (stale $files 1 | sort) ["a-1.7.0-1-x86_64.pkg.tar.zst" "a-1.8.0-1-x86_64.pkg.tar.zst" "a-1.9.0-1-x86_64.pkg.tar.zst"]
}

def "test arch: pkginfo carries what pacman needs" [] {
    let cfg = {repo: {packager: "Me <me@x.y>"}}
    let p = {name: demo, repo: "me/demo", desc: "A demo", license: ["MIT"], gui: false}
    let i = pkginfo $cfg $p "1.2.3" 1000 1700000000
    for want in ["pkgname = demo" "pkgver = 1.2.3-1" "arch = x86_64" "license = MIT" "depend = glibc" "size = 1000"] {
        assert ($i | str contains $want) $"missing ($want)"
    }
    assert (not ($i | str contains "libxkbcommon")) "a CLI project does not need the GUI libraries"
}

def "test arch: every project in projects.toml is complete" [] {
    for p in (load-config).project {
        for k in [name repo desc license] { assert ($p | get -o $k | is-not-empty) $"($p.name) lacks ($k)" }
    }
}

def main [] { use runner.nu *; run-tests }
