# DiscordPhoeNix

**Discord Phoenix** (Discord's unofficial "development channel" client) as a proper Nix
package: the official build is downloaded from Discord's servers **at build time**,
patched, and installed into the Nix store — no runtime downloaders, no web tools.

The patching engine is [Vendicated/DiscordPhoenixPatcher](https://github.com/Vendicated/DiscordPhoenixPatcher),
used as a flake input. Its `scripts/patchDesktop.ts` runs inside the derivation with
Node's native TypeScript type stripping (offline `--input` mode), so:

- the account-access gate is patched out, and
- the **Experiments panel in Settings is enabled** (upstream default; pass
  `experiments = false` via an override to skip it).

The Astro web app from the upstream repo is never built or needed.

## Credits

- Patch logic and manifest handling: **[Vendicated/DiscordPhoenixPatcher](https://github.com/Vendicated/DiscordPhoenixPatcher)** (Vendicated and contributors) — included as a flake input and credited in every derivation.
- Packaging approach (wrapping, library set, desktop integration) is modeled on nixpkgs' own `discord` package.
- The Phoenix builds themselves are Discord's proprietary software (unfree license).

## Usage

```sh
# Run the latest pinned build (linux-x64 default on x86_64-linux, etc.)
nix run github:c10udburst-discord/DiscordPhoeNix

# Or build a specific target
nix build github:c10udburst-discord/DiscordPhoeNix#linux-arm64
```

### NixOS / nix-darwin / home-manager

```nix
# flake.nix
inputs.discord-phoenix.url = "github:c10udburst-discord/DiscordPhoeNix";
```

```nix
# configuration.nix / home.nix
environment.systemPackages = [ inputs.discord-phoenix.packages.${system}.default ];
# or via the overlay:
nixpkgs.overlays = [ inputs.discord-phoenix.overlays.default ];
# then: environment.systemPackages = [ pkgs.discord-phoenix ];
```

Because the package carries an `unfree` license (the binaries are Discord's), your
config needs to permit it, e.g.:

```nix
nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "discord-phoenix" ];
```

### Available packages

Every system builds every target (patching is pure file assembly, so a macOS bundle
can be built on Linux and vice versa):

| attribute               | target                  |
| ----------------------- | ----------------------- |
| `default`               | your host's target      |
| `discord-phoenix`       | alias for `default`     |
| `linux-x64`             | Discord Phoenix, Linux x64   |
| `linux-arm64`           | Discord Phoenix, Linux arm64 |
| `osx-x64`               | Discord Phoenix, macOS x64   |
| `osx-arm64`             | Discord Phoenix, macOS arm64 |

macOS note: patching invalidates Discord's code signature. When built *on* a Mac the
derivation ad-hoc re-signs the app automatically; if you copy a bundle elsewhere you
may need `xattr -cr` / `codesign --force --deep -s - <app>` yourself.

## Updating

Phoenix releases roughly weekly. Two things move:

1. **The pinned Discord build** — `versions.json` (url/version/sha256 per target).
   Re-pin with:

   ```sh
   nix run .#update        # rewrites ./versions.json in the repo
   nix run .#update -- /path/to/versions.json
   ```

2. **The patcher and nixpkgs** — standard flake inputs:

   ```sh
   nix flake update
   ```

A GitHub Actions workflow does both on a schedule, rebuilds every target to verify
the patcher still works against the new release, and pushes straight to `main`
(`.github/workflows/update.yml`). You can also trigger it manually from the Actions
tab.

## How it works

```
fetchurl (full.distro from Discord's Phoenix CDN, sha256-pinned)
  └─ node patchDesktop.ts --input full.distro --sha256 …   (upstream patcher, offline)
       ├─ removes the account-access gate
       ├─ enables the Experiments settings panel
       └─ extracts the patched app tree
  └─ install + autoPatchelf + wrapProgram (LD_LIBRARY_PATH for the
     dlopen()'ed wayland/pulse/pipewire/gstreamer libs, Wayland flags,
     desktop item with icon and WM_CLASS)
```

Data/config lives in the usual XDG locations (`~/.config/discord-phoenix`,
`~/.local/state/discord-phoenix`). The Phoenix client is an integrated build whose
self-updater is disabled, so the Nix store copy stays authoritative.