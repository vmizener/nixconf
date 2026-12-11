# Local package definition for Headscale Console static web assets (`pkg:headscale-console`).
{
  fetchzip,
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "headscale-console";
  version = "0.7.3";

  src = fetchzip {
    url = "https://github.com/rickli-cloud/headscale-console/releases/download/${finalAttrs.version}/headscale-console-${finalAttrs.version}.zip";
    hash = "sha256-I68LogMUYxzVS0ejLnmPSn+Xpf06vz9h/H/tilIl2WE=";
  };

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/share/headscale-console"
    cp -r . "$out/share/headscale-console/"
    rm -f "$out/share/headscale-console/frontend.go"
    runHook postInstall
  '';

  passthru.nixUpdateArgs = [
    "--version-regex"
    "^([0-9]+\\.[0-9]+\\.[0-9]+)$"
  ];

  meta = {
    description = "Browser-based SSH, VNC, and RDP client powered by a WebAssembly Tailscale client";
    homepage = "https://github.com/rickli-cloud/headscale-console";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
})
