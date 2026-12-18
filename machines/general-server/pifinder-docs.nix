# The HTML docs of one PiFinder commit, built in the Nix build sandbox.
#
# pifinder-prs.py calls this file with nix-build for each open testable PR of
# brickbots/PiFinder. conf.py and the Sphinx extensions come from the PR, so
# Sphinx runs only here: no network, no server files, user nixbld.
#
# Arguments (strings, from nix-build --argstr):
#   src        a directory with the docs/ tree of the commit
#   python     a Python with Sphinx, sphinx-rtd-theme, sphinxcontrib-mermaid
#   bash       the bash package
#   coreutils  the coreutils package
#
# The packages come from the NixOS system as store paths. builtins.storePath
# gives them to the build as inputs, so the evaluation does not need nixpkgs
# and uses little memory.
{ src, python, bash, coreutils }:

let
  # Caddy serves the docs with a CSP sandbox, so the pages have no origin and
  # window.localStorage throws. The search of Sphinx reads it. This script
  # puts a storage in memory in its place. It is the first script of each page.
  storage = builtins.toFile "pifinder-docs-storage.js" ''
    (function () {
      function memory() {
        var m = new Map();
        return {
          getItem: function (k) { return m.has(String(k)) ? m.get(String(k)) : null; },
          setItem: function (k, v) { m.set(String(k), String(v)); },
          removeItem: function (k) { m.delete(String(k)); },
          clear: function () { m.clear(); },
          key: function (i) { return Array.from(m.keys())[i] || null; },
          get length() { return m.size; },
        };
      }
      ["localStorage", "sessionStorage"].forEach(function (name) {
        try { window[name].getItem("x"); } catch (e) {
          Object.defineProperty(window, name, { configurable: true, value: memory() });
        }
      });
    })();
  '';
  # Adds the storage script after <head> of each HTML page.
  inject = builtins.toFile "pifinder-docs-inject.py" ''
    import os
    import re
    import sys

    out = sys.argv[1]
    for folder, _, names in os.walk(out):
        for name in names:
            if not name.endswith(".html"):
                continue
            path = os.path.join(folder, name)
            rel = os.path.relpath(os.path.join(out, "_static", "pifinder-docs-storage.js"), folder)
            with open(path, encoding="utf-8", errors="surrogateescape") as f:
                text = f.read()
            tag = '<script src="' + rel.replace(os.sep, "/") + '"></script>'
            text = re.sub(r"(<head[^>]*>)", lambda m: m.group(1) + tag, text, count=1, flags=re.I)
            with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
                f.write(text)
  '';
in
derivation {
  name = "pifinder-docs";
  system = builtins.currentSystem;
  builder = "${builtins.storePath bash}/bin/bash";
  src = builtins.path { path = src; name = "pifinder-docs-src"; };
  PATH = "${builtins.storePath coreutils}/bin:${builtins.storePath python}/bin";
  args = [ "-euc" ''
    export HOME="$TMPDIR"
    cp -r "$src/docs" "$TMPDIR/docs"
    chmod -R u+w "$TMPDIR/docs"
    cd "$TMPDIR/docs"
    sphinx-build -b html -j 1 -q -d "$TMPDIR/doctrees" source "$out"
    rm -f "$out/.buildinfo"
    mkdir -p "$out/_static"
    cp ${storage} "$out/_static/pifinder-docs-storage.js"
    python3 ${inject} "$out"
  '' ];
}
