let
  f = builtins.getFlake "github:huaxel/winpkgs/${builtins.getEnv "WINPKGS_REV"}";
  v1 = builtins.getEnv "V" == "1";
  lib = f.inputs.nixpkgs.lib;
  home = f.lib.homeConfiguration {
    modules = [
      {
        winpkgs.name = "${builtins.getEnv "WHO"}@ci";
        winpkgs.cli.enable = false;
        winpkgs.powershell.ensure = false;
        winpkgs.groups = lib.optional v1 "Remote Desktop Users";
        windows.explorer.showFileExtensions = v1;
        home.sessionVariables.WINPKGS_E2E = if v1 then "one" else "two";
        home.file."e2e/text.txt".text = if v1 then "café one\n" else "café two\n";
        windows.files = lib.optionalAttrs v1 { "%USERPROFILE%/e2e-tree".source = "${f}/example/tree"; };
      }
    ];
  };
  system = f.lib.windowsSystem {
    modules = [
      {
        winpkgs.name = "ci";
        winpkgs.homes = [ home ];
        windows.registry."HKLM\\SOFTWARE\\winpkgs-e2e".Version = if v1 then 1 else 2;
      }
    ];
  };
in
{
  home = home.config.system.build.manifest;
  system = system.config.system.build.manifest;
}
