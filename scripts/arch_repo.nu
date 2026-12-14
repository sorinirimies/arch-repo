#!/usr/bin/env nu
# ──────────────────────────────────────────────────────────────────────────────
# arch-repo — build pacman packages from GitHub releases and index them
# ──────────────────────────────────────────────────────────────────────────────
# Usage:
#   nu scripts/arch_repo.nu build <name> [--out pkgs] [--tag vX.Y.Z]   # one package
#   nu scripts/arch_repo.nu prune [--dir pkgs] [--keep 3]            # drop the oldest versions
#   nu scripts/arch_repo.nu index [--dir pkgs] [--key <gpg id>]       # repo-add (Arch only)
#   nu scripts/arch_repo.nu publish --repo <owner/repo> [--dir pkgs]  # upload, delete stale assets
#   nu scripts/arch_repo.nu list                                      # the projects
# ──────────────────────────────────────────────────────────────────────────────

const CONFIG = (path self | path dirname | path join ".." "projects.toml" | path expand)
const GUI_DEPENDS = [gcc-libs glibc zlib libxkbcommon wayland libx11 vulkan-icd-loader fontconfig]
const CLI_DEPENDS = [gcc-libs glibc zlib]

export def load-config []: nothing -> record { open $CONFIG }

export def find-project [cfg: record, name: string]: nothing -> record {
    let hit = $cfg.project | where name == $name
    if ($hit | is-empty) { error make {msg: $"no project named ($name) in projects.toml"} }
    $hit | first
}

# `v1.2.3` → `1.2.3`; pacman versions cannot contain `-`.
export def plain-version [tag: string]: nothing -> string {
    $tag | str replace --regex '^v' '' | str replace --all '-' '_'
}

export def pkg-file [name: string, version: string, arch: string = "x86_64"]: nothing -> string {
    $"($name)-($version)-1-($arch).pkg.tar.zst"
}

export def depends [p: record]: nothing -> list<string> {
    if ($p.gui? | default false) { $GUI_DEPENDS } else { $CLI_DEPENDS }
}

# The .PKGINFO that pacman reads (and repo-add copies into the database).
export def pkginfo [cfg: record, p: record, version: string, size: int, builddate: int]: nothing -> string {
    let lines = [
        $"pkgname = ($p.name)"
        $"pkgbase = ($p.name)"
        $"pkgver = ($version)-1"
        $"pkgdesc = ($p.desc)"
        $"url = https://github.com/($p.repo)"
        $"builddate = ($builddate)"
        $"packager = ($cfg.repo.packager)"
        $"size = ($size)"
        "arch = x86_64"
    ]
    let lic = $p.license | each {|l| $"license = ($l)" }
    let dep = depends $p | each {|d| $"depend = ($d)" }
    ($lines ++ $lic ++ $dep | str join "\n") + "\n"
}

# Unpack the data of a .deb (an ar archive) into `dest`.
def unpack-deb [deb: string, dest: string] {
    let tmp = mktemp --directory
    let deb = $deb | path expand
    do { cd $tmp; ^ar x $deb }
    let data = glob $"($tmp)/data.tar.*" | first
    mkdir $dest
    ^tar -xf $data -C $dest --no-same-owner
    rm --recursive --force $tmp
}

def "main list" [] {
    load-config | get project | select name repo
}

def "main build" [name: string, --out: string = "pkgs", --tag: string] {
    let cfg = load-config
    let p = find-project $cfg $name
    let tag = if $tag != null { $tag } else { ^gh release view --repo $p.repo --json tagName --jq .tagName | str trim }
    let version = plain-version $tag
    let target = $out | path expand | path join (pkg-file $p.name $version)
    if ($target | path exists) {
        print $"✔ (pkg-file $p.name $version) is already built"
        return
    }
    let work = mktemp --directory
    ^gh release download $tag --repo $p.repo --pattern '*_amd64.deb' --dir $work
    let debs = glob $"($work)/*_amd64.deb"
    if ($debs | is-empty) { error make {msg: $"($p.repo) ($tag) has no x86_64 .deb files"} }
    let root = $"($work)/root"
    mkdir $root
    for d in $debs { unpack-deb $d $root }
    rm --recursive --force $"($root)/usr/share/doc"
    let lic = $"($root)/usr/share/licenses/($p.name)"
    mkdir $lic
    http get $"https://raw.githubusercontent.com/($p.repo)/($tag)/LICENSE" | save --force $"($lic)/LICENSE"
    let size = du $root | get physical | first | into int
    pkginfo $cfg $p $version $size (date now | format date "%s" | into int) | save --force $"($root)/.PKGINFO"
    mkdir $out
    let file = pkg-file $p.name $version
    let top = ls --all $root | get name | each {|f| $f | path basename } | where $it != ".PKGINFO"
    do { cd $root; ^tar --zstd --owner=0 --group=0 -cf $target .PKGINFO ...$top }
    rm --recursive --force $work
    print $"📦 ($file)"
}

# A string that sorts in version order: numeric parts zero-padded, `1.10` > `1.9`.
export def version-key [v: string]: nothing -> string {
    $v | split row --regex '[._]' | each {|x|
        let n = $x | parse --regex '^(?<n>\d+)' | get n | first | default "0"
        $n | fill --alignment right --character '0' --width 10
    } | str join "."
}

# `name-1.2.3-1-x86_64.pkg.tar.zst` → {name, version, file}
export def parse-pkg [file: string]: nothing -> record {
    let m = $file | path basename | parse --regex '^(?<name>.+)-(?<version>[^-]+)-\d+-(?<arch>[^-]+)\.pkg\.tar\.zst$'
    if ($m | is-empty) { error make {msg: $"not a package file: ($file)"} }
    $m | first | insert file ($file | path basename)
}

# The files to delete so that only the newest `keep` versions of each package stay.
export def stale [files: list<string>, keep: int]: nothing -> list<string> {
    $files | where ($it | str ends-with ".pkg.tar.zst") | each {|f| parse-pkg $f }
    | group-by name | values
    | each {|g| $g | insert key {|r| version-key $r.version } | sort-by key | reverse | skip $keep | get file }
    | flatten
}

def "main prune" [--dir: string = "pkgs", --keep: int] {
    let keep = if $keep != null { $keep } else { (load-config).repo.keep? | default 3 }
    let drop = stale (ls $dir | get name | each {|f| $f | path basename }) $keep
    for f in $drop {
        rm --force $"($dir)/($f)" $"($dir)/($f).sig"
        print $"🗑  ($f)"
    }
}

def "main publish" [--repo: string, --dir: string = "pkgs", --tag: string = "x86_64"] {
    let have = ^gh release view $tag --repo $repo --json tagName | complete
    if $have.exit_code != 0 {
        ^gh release create $tag --repo $repo --title "pacman repository (x86_64)" --notes "Packages and database of the pacman repo. Updated by CI."
    }
    let files = ls $dir | where type == file | get name
    ^gh release upload $tag ...$files --repo $repo --clobber
    let keep = $files | each {|f| $f | path basename }
    let remote = ^gh release view $tag --repo $repo --json assets --jq '.assets[].name' | lines
    for a in ($remote | where $it not-in $keep) {
        ^gh release delete-asset $tag $a --repo $repo --yes
        print $"🗑  ($a)"
    }
}

def "main index" [--dir: string = "pkgs", --key: string, --name: string] {
    let cfg = load-config
    let repo = if $name != null { $name } else { $cfg.repo.name }
    let pkgs = glob $"($dir)/*.pkg.tar.zst"
    if ($pkgs | is-empty) { error make {msg: $"no packages in ($dir)"} }
    # a fresh database every run: only the packages left after prune are listed
    for old in (glob $"($dir)/($repo).db*" | append (glob $"($dir)/($repo).files*")) { rm --force $old }
    cd $dir
    let sign = if $key != null {
        for f in $pkgs { ^gpg --batch --yes --local-user $key --detach-sign --output $"($f).sig" $f }
        ["--sign" "--key" $key]
    } else { [] }
    ^repo-add ...$sign $"($repo).db.tar.zst" ...($pkgs | each {|f| $f | path basename })
    # repo-add makes `<repo>.db` a symlink; pacman fetches that name, and a release
    # asset must be a real file, so replace the links with copies.
    for ext in [db files] {
        let link = $"($repo).($ext)"
        if ($link | path type) == "symlink" { ^cp --remove-destination --dereference $"($repo).($ext).tar.zst" $link }
    }
    print $"✅ ($repo).db.tar.zst"
}

def main [] {
    print "usage: nu scripts/arch_repo.nu build <name> | prune | index | publish | list"
}
