/**
 * 给支持服务端工具（Server Tools）的模型追加联网搜索声明。
 *
 * 这些工具在模型服务端执行，客户端不需要回传 tool result；pi 会把最终的
 * text/thinking 收进会话，服务端工具块本身不会进入 pi 的历史。
 *
 * 注意：
 * - 判断必须放在 before_provider_request 里，每次请求按当前 ctx.model 判断，
 *   这样会话中途 /model 切模型也会用对应 provider/api 的声明。
 * - 不要在同一个模型下按 prompt 条件性添加/删除声明：tools 数组是请求前缀
 *   的一部分，变化会让 prompt cache 整体失效。
 * - 各服务的声明格式不同：
 *   - Anthropic Messages API（minimax-cn）：{ type, name }
 *   - OpenAI Chat Completions（deepseek）：{ type }
 */

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

type ToolDeclaration = Record<string, unknown>;

interface ProviderRule {
  api: string;
  /** 该 provider 下所有模型统一追加的服务端工具声明 */
  tools: ToolDeclaration[];
  /**
   * 追加服务端工具前是否去掉客户端 function tool 上的 `strict` 字段。
   * DeepSeek Chat Completions 会拒绝 `strict` 与 deepseek_web_search 同时出现。
   */
  stripStrict?: boolean;
  /**
   * 某些服务对“服务端工具 + 客户端工具”的组合有条件限制，返回 false 时
   * 本轮不追加服务端工具（也不改动 payload）。
   */
  canInject?: (request: Record<string, unknown>) => boolean;
}

const RULES: Record<string, ProviderRule> = {
  "minimax-cn": {
    api: "anthropic-messages",
    tools: [{ type: "web_search_20250305", name: "web_search" }],
  },
  ark: {
    api: "openai-responses",
    // 方舟本地代理上实测：通用 web_search 声明对 doubao / DeepSeek / GPT 模型都可用；
    // `sources: ["doubao"]`（豆包搜索 Custom 版）部分模型会报 400。
    tools: [{ type: "web_search" }],
  },
  deepseek: {
    api: "openai-completions",
    stripStrict: true,
    tools: [{ type: "deepseek_web_search" }],
    canInject: (request) => {
      const tools = Array.isArray(request.tools) ? request.tools : [];
      const hasClientTools = tools.some(
        (tool) =>
          tool &&
          typeof tool === "object" &&
          !Array.isArray(tool) &&
          (tool as Record<string, unknown>).type === "function",
      );
      if (!hasClientTools) return true;
      // DeepSeek Chat Completions 要求带客户端 function tools 时开启 thinking。
      const thinking = request.thinking;
      return (
        !!thinking &&
        typeof thinking === "object" &&
        !Array.isArray(thinking) &&
        (thinking as Record<string, unknown>).type === "enabled"
      );
    },
  },
};

function isSameServerTool(existing: unknown, declaration: ToolDeclaration): boolean {
  if (!existing || typeof existing !== "object") return false;
  const tool = existing as Record<string, unknown>;
  if (tool.type !== declaration.type) return false;
  if (declaration.name !== undefined && tool.name !== declaration.name) return false;
  return true;
}

export default function (pi: ExtensionAPI) {
  pi.on("before_provider_request", (event, ctx) => {
    const model = ctx.model;
    if (!model) return;

    const rule = RULES[model.provider];
    if (!rule || rule.api !== model.api) return;

    const extra = rule.tools;
    if (extra.length === 0) return;

    const payload = event.payload;
    if (!payload || typeof payload !== "object" || Array.isArray(payload)) return;

    const request = payload as Record<string, unknown>;
    if (rule.canInject && !rule.canInject(request)) return;
    const rawTools = Array.isArray(request.tools) ? request.tools : [];
    let toolsChanged = false;
    const existingTools = rawTools.map((tool) => {
      if (!rule.stripStrict || !tool || typeof tool !== "object" || Array.isArray(tool)) return tool;
      let record = tool as Record<string, unknown>;
      let changed = false;
      if ("strict" in record) {
        const { strict: _strict, ...rest } = record;
        record = rest;
        changed = true;
      }
      const fn = record.function;
      if (fn && typeof fn === "object" && !Array.isArray(fn) && "strict" in fn) {
        const { strict: _strict, ...rest } = fn as Record<string, unknown>;
        record = { ...record, function: rest };
        changed = true;
      }
      if (changed) toolsChanged = true;
      return changed ? record : tool;
    });
    const missing = extra.filter(
      (declaration) => !existingTools.some((tool) => isSameServerTool(tool, declaration)),
    );
    if (missing.length === 0 && !toolsChanged) return;

    return {
      ...request,
      tools: [...existingTools, ...missing],
    };
  });
}
