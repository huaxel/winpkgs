# VS Code and its relatives, and Helix: home-manager's modules, with what does
# not survive the way to Windows said or replaced.
#
# VS Code's settings, keybindings, tasks and snippets are JSON files under
# `%APPDATA%\Code\User` and need nothing. Its extensions are Nix store paths.
# A second profile, or `mutableExtensionsDir = false`, makes home-manager own
# the extensions directory outright, which mirrored on Windows would delete
# every extension installed there; and a profile is registered by an activation
# script, which is not run. So these are refused.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  # Module to the directory in the profile it keeps extensions in.
  family = {
    vscode = ".vscode";
    vscodium = ".vscode-oss";
    cursor = ".cursor";
    windsurf = ".windsurf";
    kiro = ".kiro";
    antigravity = ".antigravity";
  };
  enabled = lib.filter (n: config.programs ? ${n} && config.programs.${n}.enable) (
    lib.attrNames family
  );

  helix = config.programs.helix;
  generated = import ../common/generated.nix { inherit lib pkgs; };
  helixSettings = generated.textOf ((pkgs.formats.toml { }).generate "helix" helix.settings);
in
{
  assertions = lib.concatMap (
    n:
    let
      cfg = config.programs.${n};
      extensions = lib.concatMap (p: p.extensions) (lib.attrValues cfg.profiles);
    in
    [
      {
        assertion = extensions == [ ];
        message = ''
          programs.${n}: extensions are Nix store paths with no Windows equivalent: ${
            lib.concatMapStringsSep ", " (e: e.vscodeExtUniqueId or e.name or "<unnamed>") extensions
          }.
          Install them in the editor, by Settings Sync or with `--install-extension <id>`.'';
      }
      {
        assertion = removeAttrs cfg.profiles [ "default" ] == { };
        message = "programs.${n}.profiles: only `default` can be set on Windows; another profile needs home-manager's activation script, and would have the extensions directory emptied";
      }
      {
        assertion = cfg.mutableExtensionsDir;
        message = "programs.${n}.mutableExtensionsDir = false would delete the extensions installed on the machine";
      }
    ]
  ) enabled;

  # The list of the extensions home-manager installed: none.
  home.file = lib.listToAttrs (
    map (
      n:
      lib.nameValuePair "${family.${n}}/extensions/.extensions-immutable.json" {
        enable = lib.mkForce false;
      }
    ) enabled
  );

  # home-manager joins `settings` and `extraConfig` in a build. Joined here it
  # needs none (see ../common/generated.nix).
  xdg.configFile."helix/config.toml" =
    lib.mkIf
      (helix.enable && helixSettings != null && (helix.settings != { } || helix.extraConfig != ""))
      {
        source = lib.mkForce (
          pkgs.writeText "helix-config.toml" (
            helixSettings
            + lib.optionalString (helix.extraConfig != "") (
              lib.optionalString (helix.settings != { }) "\n" + helix.extraConfig
            )
          )
        );
      };
}
