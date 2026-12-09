{ buildGoModule }:

buildGoModule {
  pname = "ssh-agent-relay";
  version = "0.1.0";

  src = ./.;
  vendorHash = null;

  meta.mainProgram = "ssh-agent-relay";
}
