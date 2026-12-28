{
  description = "Homelab development environment";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { nixpkgs, ... }:
    {
      devShells = nixpkgs.lib.genAttrs [ "aarch64-darwin" "aarch64-linux" "x86_64-linux" ] (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShellNoCC {
            packages = with pkgs; [
              bashInteractive
              coreutils
              gnumake
              jq
              yq-go

              ansible
              ansible-lint
              opentofu

              age
              sops

              cmctl
              fluxcd
              k9s
              kubectl
              kubectl-cnpg
              kubernetes-helm
              kustomize

              gitleaks
              kube-linter
              kubeconform
              lefthook
              shellcheck
              trivy
              yamllint
            ];

            shellHook = ''
              export KUBECONFIG="$(git rev-parse --show-toplevel)/kubeconfig"
              export SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt"
              lefthook install >/dev/null
            '';
          };
        }
      );
    };
}
