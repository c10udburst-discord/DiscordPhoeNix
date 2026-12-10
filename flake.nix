{
  description = "Discord Phoenix as a Nix flake: build-time patched Discord packages";

  inputs = {
    # Plain (non-flake) nixpkgs so it can be imported with a custom
    # allowUnfreePredicate for the proprietary Phoenix binaries.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # Upstream patcher (Vendicated/DiscordPhoenixPatcher), used as the
    # patching engine inside the build. Only `scripts/patchDesktop.ts` and
    # `src/` are executed; the Astro web app is never built or needed.
    phoenix-patcher = {
      url = "github:Vendicated/DiscordPhoenixPatcher";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      phoenix-patcher,
    }:
    let
      # A flake=false input is a source set, not a flake, so take `lib`
      # straight from the nixpkgs source tree.
      lib = import "${nixpkgs.outPath}/lib";

      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      # Every Discord desktop target. Building a package is pure file
      # assembly (the patcher runs on the build host), so every system can
      # build every target. Linux is the primary use case.
      targets = [
        "linux-x64"
        "linux-arm64"
        "osx-x64"
        "osx-arm64"
      ];

      versions = lib.importJSON ./versions.json;

      hostTarget = {
        "x86_64-linux" = "linux-x64";
        "aarch64-linux" = "linux-arm64";
        "aarch64-darwin" = "osx-arm64";
      };

      forAllSystems = f: lib.genAttrs systems (system: f system);

      # The Phoenix binaries are Discord's proprietary software, so the
      # derivation carries an unfree license; allow just our own packages.
      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfreePredicate = pkg: lib.getName pkg == "discord-phoenix";
        };

      mkPackage =
        buildSystem: target:
        # NB: parentheses are required here; `pkgsFor buildSystem.callPackage`
        # would parse the selection onto the argument instead.
        (pkgsFor buildSystem).callPackage ./package.nix {
          inherit target versions;
          patcher = phoenix-patcher;
        };
    in
    {
      packages = forAllSystems (
        system:
        {
          default = mkPackage system hostTarget.${system};
          discord-phoenix = mkPackage system hostTarget.${system};
        }
        // lib.genAttrs targets (target: mkPackage system target)
      );

      apps = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
        in
        {
          default = {
            type = "app";
            program = "${mkPackage system hostTarget.${system}}/bin/discord-phoenix";
            meta.description = "Run Discord Phoenix (patched, built from source pin)";
          };
          # Re-pin versions.json with the latest Phoenix releases. Run from the
          # repository root: `nix run .#update` (or pass a path:
          # `nix run .#update -- versions.json`).
          update = {
            type = "app";
            program =
              "${pkgs.writeShellScript "discord-phoenix-update" ''
                exec ${pkgs.python3.interpreter} ${./update.py} "$@"
              ''}";
            meta.description = "Re-pin versions.json with the latest Discord Phoenix builds";
          };
        }
      );

      overlays.default =
        final: prev:
        let
          hostPlatform = final.stdenv.hostPlatform;
          target =
            if hostPlatform.isLinux then
              (if hostPlatform.isAarch64 then "linux-arm64" else "linux-x64")
            else
              "osx-arm64";
        in
        {
          discord-phoenix = prev.callPackage ./package.nix {
            inherit target versions;
            patcher = phoenix-patcher;
          };
        };

      formatter = forAllSystems (system: (pkgsFor system).nixfmt-tree);
    };
}