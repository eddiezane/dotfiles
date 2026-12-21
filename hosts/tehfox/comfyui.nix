{ config, lib, pkgs, ... }:

let
  comfy = config.services.comfyui;
  connectorUser = "rapidraw-ai-connector";
  connectorPort = 5000;
  inputDir = "/var/lib/comfyui-input";
  cacheDir = "${inputDir}/rapidraw";

  connector = pkgs.fetchFromGitHub {
    owner = "CyberTimon";
    repo = "RapidRAW-AI-Connector";
    rev = "947989eaa8d9fa48994880d29c9ed791945cd430";
    hash = "sha256-04gqoHyJY5KY3jQT+IscUsREWSJQDEfBbODBAdJMW78=";
  };

  connectorPython = pkgs.python3.withPackages (ps: with ps; [
    aiofiles
    aiohttp
    fastapi
    numpy
    pillow
    pydantic-settings
    python-multipart
    uvicorn
    websockets
  ]);

  cropAndStitch = pkgs.fetchFromGitHub {
    owner = "lquesada";
    repo = "ComfyUI-Inpaint-CropAndStitch";
    rev = "6005efc02f7745649118edd89cdd084c2b9bd3ae";
    hash = "sha256-eIelXR6dsKorS+s1dhKmN6YV3zyCE9ZZjHoaCjaxMw0=";
  };
in
{
  services.comfyui = {
    enable = true;
    package = pkgs.comfyui.override {
      # Use CUDA wheels for the RTX 3080 without changing PyTorch on the host.
      python3 = pkgs.python3.override {
        packageOverrides = _: prev: {
          torch = prev.torch-bin;
          torchvision = prev.torchvision-bin;
        };
      };
    };
    listen = [ "0.0.0.0" ];
    port = 8188;
    extraArgs = [ "--input-directory=${inputDir}" ];
    # Filenames must match the connector's default inpainting workflow.
    models = [
      {
        name = "XL_RealVisXL_V5.0_Lightning.safetensors";
        url = "https://huggingface.co/SG161222/RealVisXL_V5.0_Lightning/resolve/f4454158cedaab9f0688c199561d6c92525f3a85/RealVisXL_V5.0_Lightning_fp16.safetensors";
        hash = "sha256-+ryt2TMNzE+XAgY0KNQLnU0HFo2KzvyBm40dnbRms+w=";
        installPaths = "checkpoints";
      }
      {
        name = "diffusion_pytorch_model_promax.safetensors";
        url = "https://huggingface.co/xinsir/controlnet-union-sdxl-1.0/resolve/801a4a3fa3d4c936f4feea95b98607bc6726f80c/diffusion_pytorch_model_promax.safetensors";
        hash = "sha256-n64uUMtDG/y+BYIrWewiKN9UXvJ/cR3qiUnp9O2ffNw=";
        installPaths = "controlnet";
      }
      {
        name = "sdxl_vae.safetensors";
        url = "https://huggingface.co/stabilityai/sdxl-vae/resolve/6f5909a7e596173e25d4e97b07fd19cdf9611c76/sdxl_vae.safetensors";
        hash = "sha256-Y67suQ/3vBwRU5WWLT6ANXE4W2GTg3e8cImzboHpLi4=";
        installPaths = "vae";
      }
    ];
  };

  # The connector passes local paths to LoadImage. Keep its files inside
  # ComfyUI's configured input directory so normal path validation accepts them.
  systemd.tmpfiles.settings."10-comfyui-input" = {
    "${inputDir}".d = {
      user = "comfyui";
      group = "comfyui";
      mode = "0750";
    };
    "${cacheDir}".d = {
      user = connectorUser;
      group = "comfyui";
      mode = "0750";
    };
  };
  systemd.services.comfyui = {
    serviceConfig.ReadWritePaths = [ inputDir ];
    preStart = lib.mkAfter ''
      ln -sfnT ${cropAndStitch} ${comfy.dataDir}/custom_nodes/ComfyUI-Inpaint-CropAndStitch
    '';
  };

  users.users.${connectorUser} = {
    isSystemUser = true;
    group = "comfyui";
  };

  systemd.services.${connectorUser} = {
    description = "RapidRAW AI Connector";
    wantedBy = [ "multi-user.target" ];
    wants = [ "comfyui.service" ];
    after = [ "comfyui.service" ];
    environment = {
      HOST = "0.0.0.0";
      PORT = toString connectorPort;
      COMFY_HOST = "127.0.0.1";
      COMFY_PORT = toString comfy.port;
      CACHE_DIR = cacheDir;
      WORKFLOW_FILE = "${connector}/workflow.json";
    };
    serviceConfig = {
      ExecStart = "${lib.getExe connectorPython} ${connector}/main.py";
      User = connectorUser;
      Group = "comfyui";
      Restart = "on-failure";
      RestartSec = "5s";
      UMask = "0027";
      NoNewPrivileges = true;
      PrivateDevices = true;
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
      ReadWritePaths = [ cacheDir ];
    };
  };

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ connectorPort comfy.port ];
}
