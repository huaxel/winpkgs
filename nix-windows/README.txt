Nix for Windows, built from the Nix master branch by huaxel/winpkgs.

This is not a release of the Nix project, which does not support Windows
natively yet. It is here to evaluate winpkgs configurations without WSL: it
evaluates, and builds next to nothing. Report trouble with it to
https://github.com/huaxel/winpkgs, not to the Nix project.

Commit:  https://github.com/NixOS/nix/commit/@REV@
Made by: nix build github:NixOS/nix/@REV@#nix-cli-x86_64-w64-mingw32

Nix is free software under the LGPL 2.1 or later (COPYING). The libraries beside
it have licences of their own, the GPL among them; the source of all of it,
with the patches it is built with, is in the -sources archive of the same release.
