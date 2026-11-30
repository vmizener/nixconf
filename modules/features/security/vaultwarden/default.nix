/*
  feat/security/vaultwarden

Configures a self-hosted Vaultwarden password manager server behind Caddy on
NixOS (with automatic Split-DNS/proxy registration, local online SQLite
backups, optional SOPS-backed `/admin` token, and `nftables` egress sandboxing)
and Bitwarden desktop/CLI (`rbw`) clients in Home-Manager.

Exposes:

- flake.nixosModules."common/options" (options.mod."feat/security/vaultwarden")
- flake.nixosModules."feat/security/vaultwarden"
- flake.homeModules."common/options" (options.mod."feat/security/vaultwarden")
- flake.homeModules."feat/security/vaultwarden"
*/
{...}: {
  imports = [
    ./_parts/client.nix
    ./_parts/server.nix
  ];
}
