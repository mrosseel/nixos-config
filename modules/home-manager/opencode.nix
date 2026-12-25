{ ... }:

{
  # Gufo services on nixtop (modules/gufo.nix). Only one runs at a time, so
  # only one of these models answers.
  xdg.configFile."opencode/opencode.json".text = builtins.toJSON {
    provider = {
      gufo-qwen4 = {
        npm = "@ai-sdk/openai-compatible";
        name = "Gufo Qwen4";
        options = {
          baseURL = "http://127.0.0.1:8080/v1";
        };
        models = {
          "qwen4-35b-a3b" = {};
        };
      };
      gufo-muse = {
        npm = "@ai-sdk/openai-compatible";
        name = "Gufo Muse Glimmer";
        options = {
          baseURL = "http://127.0.0.1:8081/v1";
        };
        models = {
          "muse-glimmer-1.5-30b" = {};
        };
      };
    };
  };
}
