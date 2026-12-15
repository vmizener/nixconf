# AGENTS.md

NixOS & Home-Manager configuration built with `flake-parts` + `import-tree`. See
`ARCHITECTURE.md` for module discovery, `lint:modules` contracts, and `_` archetype
structure.

## Repo-Specific Guardrails

- **Live checkout symlinks & secrets**: Use `config.mod.meta.link ./file` (resolving
  against `mod.meta.nixconfPath`, defaulting to `~/.local/share/nixconf` and exported as
  `NIXCONF_FLAKE`; `mod.meta.flakePath` tracks the current host's deployment flake for
  `NH_FLAKE`, defaulting to `/etc/nixos` or `~/.config/home-manager`), never hardcoded
  checkout paths. Never put decrypted secrets in `/nix/store`; use `sops.secrets` /
  `sops.templates` (`.sops.yaml` age keys: `&host_<host>` for NixOS, `&<user>_<host>` for
  HM).
- **Follow enforced module conventions**: Adhere strictly to every rule in
  `ARCHITECTURE.md`—in particular: only `common/options` declares `options.mod.meta.*`; no
  cross-feature `mod."feat/*"` references; `_lib/*.nix` must take strictly `{lib}:`;
  `_builders/*.nix` use flat `{...}:` arguments; split along vertical `_parts/*` concerns
  and keep `let-in` blocks small.
- **Nix syntax**: `pipe-operators` (`|>`) is enabled repo-wide; formatted with `alejandra`.

## Verification & Git Workflow

- **Untracked files**: Nix flakes ignore untracked files—run `git add -N <path>` before
  evaluating new files.
- **Verify**: Run `nix fmt` and `nix flake check --no-build` (or `just check`) after edits.
- **Commits**: Keep changes small and atomic. Do *not* `git add` (beyond `-N`) or `git
  commit`; suggest a one-line lowercase imperative commit message matching `git log` style.

## Downstream Consumers

`nixconf` exports shared modules, local packages, and VM runners via `flake.lib.mkFlake`
for downstream deployment flakes (which supply host, user, `site.*`, and secrets
configurations). When validating changes against a downstream consumer flake (such as the
local deployment flake at `$NH_FLAKE` / `mod.meta.flakePath`, defaulting to `/etc/nixos`
or `~/.config/home-manager`), test evaluation with:

```sh
nix flake check --no-build --all-systems <consumer-flake> --override-input nixconf ~/.local/share/nixconf
```
