let
  f = builtins.getFlake "github:huaxel/winpkgs/${builtins.getEnv "WINPKGS_REV"}";
in
(f.lib.windowsSystem { modules = [ "${f}/example/configuration.nix" ]; }).config.system.build.manifest
