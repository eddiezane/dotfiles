# Kubernetes + container-registry tooling.
{ pkgs, ... }:

{
  home.packages = with pkgs; [
    kubectl
    kubectx
    kubernetes-helm
    kind
    k3d
    k9s

    # OCI registry tools
    go-containerregistry
    oras
    skopeo
  ];
}
