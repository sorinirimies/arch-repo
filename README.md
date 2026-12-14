# arch-repo

Pacman repository for [gitkraft](https://github.com/sorinirimies/gitkraft),
[cleansys](https://github.com/sorinirimies/cleansys),
[flashkraft](https://github.com/sorinirimies/flashkraft) and
[tokenburn](https://github.com/sorinirimies/tokenburn). x86_64, prebuilt from each
project's GitHub release. `yay`, `paru` and `pacman` find the packages by name.

## Use

Add the repository once (safe to run again). bash, zsh or any POSIX `sh`:

```sh
U=https://github.com/sorinirimies/arch-repo/releases/download/x86_64
grep -q '^\[sorinirimies\]' /etc/pacman.conf || printf '\n[sorinirimies]\nSigLevel = Optional TrustAll\nServer = %s\n' "$U" | sudo tee -a /etc/pacman.conf >/dev/null
```

Nushell:

```nu
let url = "https://github.com/sorinirimies/arch-repo/releases/download/x86_64"
if not (open --raw /etc/pacman.conf | str contains "[sorinirimies]") {
    $"\n[sorinirimies]\nSigLevel = Optional TrustAll\nServer = ($url)\n" | ^sudo tee -a /etc/pacman.conf | ignore
}
```

Or edit `/etc/pacman.conf` by hand and append exactly these three lines under a
`[sorinirimies]` header (the `Server` URL on one line):

```ini
[sorinirimies]
SigLevel = Optional TrustAll
Server = https://github.com/sorinirimies/arch-repo/releases/download/x86_64
```

Install:

```sh
yay -S gitkraft cleansys flashkraft tokenburn      # or: sudo pacman -Syu <package>
```

Troubleshooting: `pacman-conf --repo=sorinirimies SigLevel Server` must print
`PackageOptional`, `PackageTrustAll` and the URL. If the `SigLevel` line is split over two
lines (a copy-paste wrap), pacman ignores it, requires signatures and fails with a `.sig` 404.

Once the repo is signed (see below), trust the key and use `SigLevel = Required`:

```sh
sudo pacman-key --recv-keys <KEYID> && sudo pacman-key --lsign-key <KEYID>
```

## How it works

`.github/workflows/update.yml` runs daily (and on a push to `projects.toml` or
`scripts/`). For each project in `projects.toml` it downloads the latest release's
x86_64 `.deb` files, repacks them as one pacman package, keeps the newest 3 versions
of each package (`keep` in `projects.toml`), builds the database with `repo-add` and
uploads everything to the `x86_64` release, deleting assets that were pruned.

Add a project: add a `[[project]]` table. Needs a GitHub release with `*_amd64.deb`
files and a `LICENSE` file at the tag.

## Signing

Create a key, store the private part as the `ARCH_REPO_SIGNING_KEY` secret, and keep a
backup somewhere private:

```sh
gpg --quick-generate-key "arch-repo <sorinirimies@gmail.com>" ed25519 sign never
gpg --armor --export-secret-keys <KEYID> | gh secret set ARCH_REPO_SIGNING_KEY -R sorinirimies/arch-repo
gpg --armor --export <KEYID>   # publish this
```

Without the secret the repo is published unsigned.

## Develop

```sh
nu scripts/tests/test_arch_repo.nu
nu scripts/arch_repo.nu build tokenburn --out /tmp/pkgs && nu scripts/arch_repo.nu index --dir /tmp/pkgs
```
