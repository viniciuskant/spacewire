{ pkgs ? import <nixpkgs> {} }:

pkgs.mkShell {
  packages = with pkgs; [
    verilator
    zlib
    gcc
    gnumake
    iverilog
    gtkwave
    uv
  ];

  C_INCLUDE_PATH = "${pkgs.zlib}/include";
  LIBRARY_PATH = "${pkgs.zlib}/lib";

  shellHook = ''
    tclfmt() { uvx --from tclint tclfmt "$@"; }
    tclint() { uvx --from tclint tclint "$@"; }
  '';
}
