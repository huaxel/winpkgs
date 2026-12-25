let
  f = builtins.getFlake "github:NixOS/nixpkgs/${(builtins.fromJSON (builtins.readFile ../flake.lock)).nodes.nixpkgs.locked.rev}";
in
{
  version = f.lib.version;
  hello = f.legacyPackages.x86_64-linux.hello.drvPath;
}
