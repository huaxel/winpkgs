# nixpkgs attribute -> Scoop app: what `home.packages = [ pkgs.git ]` installs
# where Scoop is the backend (`winpkgs.backend`), and what it installs under
# either backend for a package overlays/winget.nix does not have.
#
# An entry is the app's name in Scoop's `main` bucket, or `{ name; bucket; }`
# for another of its known buckets, which is then added by itself. Every
# attribute must exist in nixpkgs; the `scoop-backend` flake check says so.
# There is no pinned copy of the buckets to check the app names against, so
# look one up before adding it: https://scoop.sh.
let
  extras = name: {
    inherit name;
    bucket = "extras";
  };
in
{
  # shells and terminals
  alacritty = extras "alacritty";
  wezterm = extras "wezterm";
  starship = "starship";
  oh-my-posh = "oh-my-posh";
  powershell = "pwsh";
  nushell = "nu";

  # editors
  neovim = "neovim";
  helix = "helix";
  micro = "micro";
  # Not vscode: Scoop's is the portable build, which keeps its settings beside
  # itself and does not read the ones programs.vscode writes.
  obsidian = extras "obsidian";

  # command line
  git = "git";
  gh = "gh";
  lazygit = extras "lazygit";
  delta = "delta";
  difftastic = "difftastic";
  jujutsu = "jj";
  ripgrep = "ripgrep";
  fd = "fd";
  bat = "bat";
  eza = "eza";
  fzf = "fzf";
  zoxide = "zoxide";
  direnv = "direnv";
  atuin = "atuin";
  yazi = "yazi";
  jq = "jq";
  yq-go = "yq";
  glow = "glow";
  gum = "gum";
  curl = "curl";
  wget = "wget";
  xh = "xh";
  sd = "sd";
  dust = "dust";
  duf = "duf";
  procs = "procs";
  bottom = "bottom";
  btop = "btop";
  fastfetch = "fastfetch";
  hyperfine = "hyperfine";
  tokei = "tokei";
  watchexec = "watchexec";
  tealdeer = "tealdeer";
  _7zz = "7zip";
  ffmpeg = "ffmpeg";
  imagemagick = "imagemagick";
  pandoc = "pandoc";
  sops = "sops";
  age = extras "age";
  gnupg = "gpg";

  # languages and build
  nodejs = "nodejs";
  deno = "deno";
  bun = "bun";
  go = "go";
  rustup = "rustup";
  python3 = "python";
  uv = "uv";
  ruff = "ruff";
  jdk21 = {
    name = "microsoft21-jdk";
    bucket = "java";
  };
  cmake = "cmake";
  ninja = "ninja";
  just = "just";
  shellcheck = "shellcheck";
  shfmt = "shfmt";
  typst = "typst";
  hugo = "hugo";

  # infrastructure
  terraform = "terraform";
  kubectl = "kubectl";
  kubernetes-helm = "helm";
  k9s = "k9s";
  lazydocker = "lazydocker";

  # desktop
  firefox = extras "firefox";
  google-chrome = extras "googlechrome";
  thunderbird = extras "thunderbird";
  discord = extras "discord";
  spotify = extras "spotify";
  vlc = extras "vlc";
  obs-studio = extras "obs-studio";
  bitwarden-desktop = extras "bitwarden";
  keepassxc = extras "keepassxc";
}
