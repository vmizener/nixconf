# Architecture

This repository defines a composable NixOS and Home-Manager framework built on
`flake-parts` and `import-tree`. It exports shared infrastructure, opt-in feature
modules, local packages, and VM runners for downstream deployment flakes via
`flake.lib.mkFlake`.

## Discovery and Layout

`flake.nix` imports `./modules` through `import-tree`. Every `.nix` file without a
`_`-prefixed path segment evaluates as a top-level `flake-parts` module; all
non-entrypoint Nix files reside under a `_`-prefixed file or directory.

| Path | Scope |
| --- | --- |
| `modules/*.nix` | Top-level flake wiring and development tooling |
| `modules/checks/` | Automated static and evaluation checks |
| `modules/common/` | Shared base modules, cross-feature brokers, and `common/site/` |
| `modules/features/` | Opt-in NixOS and Home-Manager features |

`flake.lib.mkFlake consumerInputs extraModule` merges `nixconf`'s `modules/` tree
(binding `inputs.nixconf`) with consumer host, user, and `site.*` modules.
Deployment-wide TOML and secrets inputs bind under `site.*` via `site.meta`; target host
(`nixosConfigurations.*`) and user (`nixosModules."users/*"` or `homeConfigurations.*`)
modules reside in the consumer flake.

## Module Contracts

Static checks (`checks."lint:modules"`) and runtime evaluation checks (`common`
assertions) enforce module boundaries across `modules/`:

### Namespaces and Exports

Paths below are relative to `modules/`:

| Path | Exported module | Option namespace |
| --- | --- | --- |
| `common/{default,assertions}.nix` | `"common"` | — |
| `common/options.nix` | `"common/options"` | `options.mod.meta.*` |
| `common/site/default.nix` | None (options only) | `options.site.meta.*` |
| `common/site/<name>` | Optional `"common/site/<name>"` | `options.site.<name>.*` |
| `common/<path>` | `"common/<path>"` | `options.mod."common/<path>"` |
| `features/<path>` | `"feat/<path>"` | `options.mod."feat/<path>"` |

| Rule | Contract |
| --- | --- |
| Flake top-level options | Declared only under `flake`, `perSystem`, and `site` |
| `options.site.*` scope | Single-level namespaces exclusive to `modules/common/site/` |
| Module exports | Restricted to `${moduleName}` and/or `"common/options"` |
| `"common/options"` | Requires paired `${moduleName}` and `options.mod.*` on target |
| Local packages | Exported under `perSystem.packages` with `"pkg:<name>"` prefix |

### Registration, Isolation, and Boundaries

| Concern | Contract |
| --- | --- |
| Registration | Modules add `moduleName` to `mod.meta.imported` |
| Presence lookup | Uses `config.mod.meta.has` (or `osConfig.mod.meta.has` on NixOS HM) |
| Unimported options | Defining `mod."feat/<name>".*` fails unless feature is imported |
| Cross-feature isolation | No sibling `mod."feat/*"` option declarations or references |
| Shared state | Coordinated through `mod."common/*"` brokers or `mod.meta.*` |
| Target boundaries | Home-Manager modules constrain platforms/hosts via `mod.meta.contracts` |
| Out-of-store links | Mutable links resolve via `config.mod.meta.link` (`nixconfPath`) |
| Secrets | Runtime secrets use `sops-nix`, never plaintext Nix store paths |

`mod.meta.has` throws on unknown module names. `lint:modules` inspects both option
definitions and source text for cross-feature `mod."feat/*"` references. `mod.meta.platform`
identifies the target platform (`"nixos"` or generic `"linux"`), and `mod.meta.host`
(Home-Manager) identifies host integration (`"nixos"` or standalone `"home"`). Home-Manager
`mod.meta.contracts` declares `{ platforms, hosts, pairedOn, conflictsOn }` (validated
statically for contradictions/missing OS peers and dynamically against
`mod.meta.platform`/`mod.meta.host` and `osConfig`).

## Multi-File Structure (`_` Archetypes)

Single-file modules use `<name>.nix`; multi-file modules use `<name>/default.nix` and
split Nix code vertically by role rather than horizontally by `_options`,
`_assertions`, or `_settings`:

| Path | Role | Contract |
| --- | --- | --- |
| `_parts/<aspect>.nix` | `default.nix` submodule | Vertical slice (`{...}:` / flake) |
| `_lib/<domain>.nix` | Pure helper library | Strictly `{lib}:` returning an attrset |
| `_builders/<name>.nix` | Derivation/unit builder | Flat `{...}:` of explicit inputs |
| `_pkgs/<package>.nix` | Package recipe | `callPackage` fn exposed as `pkg:<name>` |
| `_catalog.nix` | Static lookup data | Plain attrset imported by parent module |

Non-Nix companion assets (`*.sh`, templates, configs) reside alongside `default.nix`
outside `_`-prefixed directories.

`let-in` blocks bind only multi-consumer values without pass-through `inherit` wrappers;
single-consumer helpers reside inline on the consuming attribute. `pipe-operators` (`|>`)
and `alejandra` formatting (`treefmt`) apply repo-wide.
