# Local package build definition for Glance Agent (`pkg:glance-agent`).
{
  buildGoModule,
  fetchFromGitHub,
  lib,
  versionCheckHook,
}:
buildGoModule (finalAttrs: {
  pname = "glance-agent";
  version = "0.1.0";

  src = fetchFromGitHub {
    owner = "glanceapp";
    repo = "agent";
    tag = "v${finalAttrs.version}";
    hash = "sha256-eNhOelHR3EB3RWWMe7fG6vklgADX7XFy6QMI4Lfr8oM=";
  };

  vendorHash = "sha256-vjcyZctfgnAhzFEF0c+GhtWQqa4gVvLLj0E3sCLS0RE=";

  ldflags = [
    "-s"
    "-w"
    "-X github.com/glanceapp/agent/internal/agent.buildVersion=v${finalAttrs.version}"
  ];

  postInstall = ''
    mv "$out/bin/agent" "$out/bin/glance-agent"
  '';

  nativeInstallCheckInputs = [versionCheckHook];
  doInstallCheck = true;

  meta = {
    description = "Lightweight system metrics HTTP API companion for Glance's server-stats widget";
    homepage = "https://github.com/glanceapp/agent";
    license = lib.licenses.agpl3Only;
    mainProgram = "glance-agent";
    platforms = lib.platforms.linux;
  };
})
