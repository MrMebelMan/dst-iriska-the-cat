# NixOS only: PyPI wheels (pillow) need zlib/libstdc++ on the loader path.
{ pkgs ? import <nixpkgs> { } }:
pkgs.mkShell {
  packages = [ pkgs.uv pkgs.ruff ];
  LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath [ pkgs.zlib pkgs.stdenv.cc.cc.lib ];
}
