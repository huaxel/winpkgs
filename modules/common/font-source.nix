# Where a font package's files come from, for a closure put together without a
# build: the archive its `src` names, which evaluation fetches and checks against
# the hash nixpkgs has for it, and which of the files in there are installed.
#
# That is read off the package: nixpkgs' installFonts hook takes every font
# there is, and an install phase that only copies names what it copies. Going
# into a directory first, or removing one, is followed. A package that does
# anything else -- patches, several sources, a script -- gives null, and has to
# be built.
{ lib }:
package:
let
  attempt = f: d: if package ? ${f} && package.${f} != null then package.${f} else d;
  # One source, however it is given.
  srcs = attempt "srcs" [ ];
  src = if lib.length srcs == 1 then lib.head srcs else attempt "src" { };
  untouched =
    lib.all (f: attempt f "" == "") [
      "prePatch"
      "preBuild"
      "buildPhase"
      "postInstall"
      "preFixup"
      "postFixup"
      "unpackPhase"
      "postUnpack"
    ]
    && attempt "patches" [ ] == [ ];

  # Steps some take first: into a directory, or without one.
  path = "([A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*)/?";
  one = pattern: text: builtins.match "[ \n]*${pattern}[ \n]*" text;
  sourceRoot = attempt "sourceRoot" ".";
  inSource = lib.removePrefix "${src.name or ""}/" sourceRoot;
  preInstall = attempt "preInstall" "";
  postPatch = attempt "postPatch" "";
  entered = one "cd ${path}" preInstall;
  removed = one "rm (-rf )?${path}( -rf)?" postPatch;
  directories =
    lib.optional (inSource != sourceRoot) inSource ++ lib.optional (entered != null) (lib.head entered);
  understood =
    (
      inSource != sourceRoot && one path inSource != null
      || lib.elem sourceRoot [
        "."
        ""
      ]
    )
    && (preInstall == "" || entered != null)
    && (postPatch == "" || removed != null)
    && !lib.any (lib.hasInfix "..") (directories ++ [ postPatch ]);

  hasHook = lib.any (i: lib.isDerivation i && lib.getName i == "install-fonts-hook") (
    attempt "nativeBuildInputs" [ ]
  );

  # The files an install phase copies, as patterns, or null where a line of it
  # is not understood.
  installPhase = attempt "installPhase" null;
  lines = map (l: lib.filter (w: w != "") (lib.splitString " " l)) (
    lib.splitString "\n" (lib.replaceStrings [ "\\\n" ] [ " " ] installPhase)
  );
  sourcesOf =
    words:
    let
      command = lib.head words;
      operands = lib.filter (w: !lib.hasPrefix "-" w && !lib.hasPrefix "$out/" w) (lib.tail words);
    in
    if words == [ ] || command == "runHook" then
      [ ]
    else if command == "mkdir" && operands == [ ] then
      [ ]
    else if
      lib.elem command [
        "install"
        "cp"
      ]
      && lib.all (w: builtins.match "[A-Za-z0-9._/*-]+" w != null) operands
    then
      operands
    else
      null;
  copied = map sourcesOf lines;

  files =
    if !untouched || !understood then
      null
    # Every font, wherever it is.
    else if installPhase == null then
      if hasHook then [ ] else null
    else if lib.hasPrefix "nerd-fonts-" (package.pname or "") then
      [ ]
    else if lib.elem null copied || lib.concatLists copied == [ ] then
      null
    else
      lib.concatLists copied;

  selection = {
    inherit files;
    directory = lib.concatStringsSep "/" directories;
    without =
      if removed == null then
        null
      else
        lib.concatStringsSep "/" (
          lib.optional (inSource != sourceRoot) inSource ++ [ (lib.elemAt removed 1) ]
        );
  };
  fetched = {
    url = lib.head src.urls;
    sha256 = src.outputHash;
  };
  mode = src.outputHashMode or null;
in
if files == null || (src.urls or [ ]) == [ ] || !lib.hasPrefix "https://" (lib.head src.urls) then
  null
else if mode == "recursive" then
  selection
  // {
    source = "${builtins.fetchTarball fetched}";
  }
else if mode == "flat" && lib.hasInfix ".tar" (lib.head src.urls) then
  selection
  // {
    archive = "${builtins.fetchurl fetched}";
  }
else
  null
