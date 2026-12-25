# Programs told where their settings are, because Scoop tells them otherwise:
# its manifests for these set the variable to a directory of Scoop's own, and
# what home-manager writes would not be read. True under winget as well, where
# it is the default. modules/common/scoop.nix keeps Scoop from setting a
# variable the configuration does.
{ lib, config, ... }:
let
  inherit (config) programs xdg;
in
{
  home.sessionVariables = lib.mkMerge [
    (lib.mkIf programs.bat.enable { BAT_CONFIG_DIR = lib.mkDefault "${xdg.configHome}/bat"; })
    (lib.mkIf programs.k9s.enable { K9S_CONFIG_DIR = lib.mkDefault "${xdg.configHome}/k9s"; })
    (lib.mkIf programs.tealdeer.enable {
      TEALDEER_CONFIG_DIR = lib.mkDefault "${xdg.configHome}/tealdeer";
    })
  ];
}
