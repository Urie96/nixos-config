# ark-proxy 的 /v1/models 响应 → pi 的 models.json。
#
# 两边的字段名不一样，映射查 https://pi.dev/docs/latest/models-configuration ：
#   display_name                    → name（缺了退回 .name / id）
#   context_window                  → contextWindow
#   max_output_tokens               → maxTokens
#   modalities.input_modalities     → input（pi 只认 text / image，video、audio 丢掉）
#   features.thinking / effort /
#   ep-* 的 template、overrides     → reasoning
#
# 只留会聊天的模型：只声明了 images/generations 的（doubao-seedream 这类）跳过。
# 调用方通过 --arg baseUrl 传 ark-proxy 的 /v1 地址。

def chat_model:
  (.api_supported == null)
  or (.api_supported["chat/completions"] == true)
  or (.api_supported["responses"] == true);

def input_modalities:
  [(.modalities.input_modalities // ["text"])[]
   | select(. == "text" or . == "image")]
  | if index("text") then . else ["text"] + . end;

{
  providers: {
    ark: {
      api: "openai-responses",
      apiKey: "$ARK_API_KEY",
      baseUrl: $baseUrl,
      models: [
        .data[]
        | select(chat_model)
        | {
            id,
            name: (.display_name // .name // .id),
            contextWindow: (.token_limits.context_window // .context_window // 128000),
            maxTokens: (.token_limits.max_output_token_length // .max_output_tokens // 16384),
            input: input_modalities,
            reasoning: (
              (((.features.thinking.types // []) | index("enabled")) != null)
              or (.effort != null)
              or (.template != null)
              or (.overrides != null)
            )
          }
      ]
    }
  }
}
